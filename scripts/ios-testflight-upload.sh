#!/usr/bin/env bash
# OTRunner 아이폰·아이패드 IPA → TestFlight (맥미니에서 실행)
#
# - 서명 팀: ios/OTRunner/OTRunner/Config/Secrets.xcconfig 의 DEVELOPMENT_TEAM (깃허브 차단 파일)
# - App Store Connect API 열쇠: ~/.appstoreconnect/private_keys (이름 파일 *.txt + AuthKey_<id>.p8)
# - 빌드 번호를 올리려면: BUILD_NUMBER=2 scripts/ios-testflight-upload.sh
# - 결과 IPA 사본: EXE/아이폰/OTRunner-아이폰-<버전>-빌드<번호>.ipa (깃허브에 올리지 않음)
# 비밀 열쇠 값은 화면에 찍지 않습니다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

IOS_DIR="$ROOT/ios/OTRunner"
PROJ="$IOS_DIR/OTRunner.xcodeproj"
BUILD_DIR="$IOS_DIR/build"
ARCHIVE_PATH="$BUILD_DIR/OTRunner.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"

SECRETS_XCCONFIG="$IOS_DIR/OTRunner/Config/Secrets.xcconfig"
if ! grep -q '^DEVELOPMENT_TEAM' "$SECRETS_XCCONFIG" 2>/dev/null; then
  echo "Secrets.xcconfig 에 DEVELOPMENT_TEAM 이 없습니다." >&2
  exit 1
fi

# Supabase 접속 정보: 환경 변수 SUPABASE_URL·SUPABASE_ANON_KEY 가 있으면 Secrets.xcconfig 에 써 넣음 (값은 찍지 않음)
if [[ -n "${SUPABASE_URL:-}" && -n "${SUPABASE_ANON_KEY:-}" ]]; then
  "$ROOT/scripts/ios-set-supabase-secrets.sh" --from-env
elif ! "$ROOT/scripts/ios-set-supabase-secrets.sh" --check && [[ -f "$ROOT/.env.local" ]]; then
  # 웹 관제 앱과 같은 .env.local(VITE_SUPABASE_*)이 있으면 그 값을 씀
  "$ROOT/scripts/ios-set-supabase-secrets.sh" --from-file "$ROOT/.env.local" || true
fi
# TestFlight 빌드에 키가 빠지면 코스 목록이 비므로 막음 (일부러 빼려면 ALLOW_NO_DB=1)
if ! "$ROOT/scripts/ios-set-supabase-secrets.sh" --check; then
  if [[ "${ALLOW_NO_DB:-}" != "1" ]]; then
    echo "Secrets.xcconfig 에 SUPABASE_URL·SUPABASE_ANON_KEY 가 없습니다. scripts/ios-set-supabase-secrets.sh 로 먼저 넣으세요." >&2
    exit 1
  fi
fi

KEY_DIR="${HOME}/.appstoreconnect/private_keys"
META_FILE="$(find "$KEY_DIR" -maxdepth 1 -name '*.txt' -print -quit)"
if [[ -z "$META_FILE" ]]; then
  echo "App Store Connect 열쇠 폴더에 이름 파일이 없습니다." >&2
  exit 1
fi

eval "$(python3 - "$META_FILE" <<'PY'
import shlex, sys
from pathlib import Path
vals = {}
for line in Path(sys.argv[1]).read_text().splitlines():
    if "=" not in line or line.strip().startswith("#"):
        continue
    key, value = line.split("=", 1)
    vals[key.strip()] = value.strip().strip('"').strip("'")
missing = [n for n in ("ASC_KEY_ID", "ASC_ISSUER_ID") if not vals.get(n)]
if missing:
    sys.stderr.write("열쇠 이름 파일에 필요한 항목이 없습니다.\n")
    sys.exit(1)
print(f"ASC_KEY_ID={shlex.quote(vals['ASC_KEY_ID'])}")
print(f"ASC_ISSUER_ID={shlex.quote(vals['ASC_ISSUER_ID'])}")
PY
)"

KEY_PATH="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
if [[ ! -f "$KEY_PATH" ]]; then
  echo "App Store Connect 비공개 열쇠 파일이 없습니다." >&2
  exit 1
fi

redact_log() {
  python3 -c 'import sys,re
text=sys.stdin.read()
text=re.sub(r"AuthKey_[A-Za-z0-9]+\.p8","AuthKey_[redacted].p8",text)
text=re.sub(r"identifier:\s*[A-Za-z0-9]+","identifier: [redacted]",text)
text=re.sub(r"issuer:\s*[0-9a-fA-F-]{8,}","issuer: [redacted]",text)
for k in ("authenticationKeyID","authenticationKeyIssuerID","apiKey","apiIssuer"):
    text=re.sub(r"(%s\s+)\S+" % k,r"\1[redacted]",text)
text=re.sub(r"(ASC_(KEY|ISSUER)_ID=)\S+",r"\1[redacted]",text)
sys.stdout.write(text)'
}

# 서명 키체인이 잠겨 있으면 SIGNING_KEYCHAIN_PASS 를 넣고 실행 (맥미니 공용 서명 도우미)
SIGNING_UNLOCK="${HOME}/.appstoreconnect/signing/unlock.sh"
if [[ -x "$SIGNING_UNLOCK" && -n "${SIGNING_KEYCHAIN_PASS:-}" ]]; then
  "$SIGNING_UNLOCK" >/dev/null || echo "서명 키체인 잠금 해제 실패 — 그대로 진행" >&2
fi

BUILD_ARGS=()
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  BUILD_ARGS+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
fi

(cd "$IOS_DIR" && xcodegen generate >/dev/null)

mkdir -p "$BUILD_DIR"
cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>export</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
PLIST

echo "== iOS Archive =="
rm -rf "$ARCHIVE_PATH"
xcodebuild archive \
  -project "$PROJ" \
  -scheme OTRunner \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  "${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}" \
  2>&1 | redact_log | grep -E "error:|warning: .*OTRunner/OTRunner/|ARCHIVE (SUCCEEDED|FAILED)|Signing Identity|Provisioning Profile" || true
[[ -d "$ARCHIVE_PATH" ]] || { echo "Archive 실패" >&2; exit 1; }

echo "== App Store 배포용 Export =="
rm -rf "$EXPORT_DIR"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  -exportPath "$EXPORT_DIR" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  2>&1 | redact_log | grep -E "error|EXPORT (SUCCEEDED|FAILED)" || true

IPA="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' -print -quit)"
if [[ -z "$IPA" ]]; then
  echo "IPA 가 만들어지지 않았습니다." >&2
  exit 1
fi

PLIST="$ARCHIVE_PATH/Products/Applications/OTRunner.app/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$PLIST")"
# 만들어진 앱 안 Info.plist 에 Supabase 값이 들어갔는지 (값 대신 길이만 표시)
for k in SUPABASE_URL SUPABASE_ANON_KEY; do
  v="$(/usr/libexec/PlistBuddy -c "Print $k" "$PLIST" 2>/dev/null || true)"
  if [[ -n "$v" && "$v" != '$('* ]]; then
    echo "빌드 안 $k: 포함됨 (${#v}자)"
  elif [[ "${ALLOW_NO_DB:-}" != "1" ]]; then
    echo "빌드 안 $k 가 비어 있습니다 — 업로드 중단" >&2
    exit 1
  fi
done
unset v
mkdir -p "$ROOT/EXE/아이폰"
cp "$IPA" "$ROOT/EXE/아이폰/OTRunner-아이폰-${VERSION}-빌드${BUILD}.ipa"
echo "IPA: EXE/아이폰/OTRunner-아이폰-${VERSION}-빌드${BUILD}.ipa"

if [[ "${SKIP_UPLOAD:-0}" == "1" ]]; then
  echo "SKIP_UPLOAD=1 — 업로드 생략"
  exit 0
fi

echo "== TestFlight 업로드 =="
xcrun altool --upload-app \
  --type ios \
  --file "$IPA" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID" \
  2>&1 | redact_log
echo "업로드 요청 끝: 버전 ${VERSION} (빌드 ${BUILD})"
