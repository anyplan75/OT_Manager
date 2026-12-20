#!/usr/bin/env bash
# OT Manager 관제 앱 (iPad + Mac) → TestFlight (맥미니에서 실행)
#
# - 번들 ID: com.otmanager.control (OTRunner com.otmanager.runner 와 별도)
# - 서명 팀: ios/OTManager/OTManager/Config/Secrets.xcconfig 의 DEVELOPMENT_TEAM
# - App Store Connect API 열쇠: ~/.appstoreconnect/private_keys
# - 빌드 번호: BUILD_NUMBER=2 scripts/control-testflight-upload.sh
# - 결과: EXE/아이패드/ · EXE/맥/ (깃허브에 올리지 않음)
# 비밀 열쇠 값은 화면에 찍지 않습니다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

IOS_DIR="$ROOT/ios/OTManager"
PROJ="$IOS_DIR/OTManager.xcodeproj"
BUILD_DIR="$IOS_DIR/build"
ARCHIVE_IOS="$BUILD_DIR/OTManager-iOS.xcarchive"
ARCHIVE_MAC="$BUILD_DIR/OTManager-Mac.xcarchive"
EXPORT_IOS="$BUILD_DIR/export-ios"
EXPORT_MAC="$BUILD_DIR/export-mac"

SECRETS_XCCONFIG="$IOS_DIR/OTManager/Config/Secrets.xcconfig"
if ! grep -q '^DEVELOPMENT_TEAM' "$SECRETS_XCCONFIG" 2>/dev/null; then
  echo "Secrets.xcconfig 에 DEVELOPMENT_TEAM 이 없습니다." >&2
  exit 1
fi

# Supabase: OTRunner 와 동일 패턴 (환경 변수 → .env.local → Secrets)
OTR_SECRETS="$ROOT/ios/OTRunner/OTRunner/Config/Secrets.xcconfig"
if [[ -n "${SUPABASE_URL:-}" && -n "${SUPABASE_ANON_KEY:-}" ]]; then
  "$ROOT/scripts/control-set-supabase-secrets.sh" --from-env
elif [[ -f "$ROOT/.env.local" ]]; then
  "$ROOT/scripts/control-set-supabase-secrets.sh" --from-file "$ROOT/.env.local" || true
elif [[ -f "$OTR_SECRETS" ]]; then
  # OTRunner Secrets 에서 키만 복사 (팀 ID는 이미 있을 수 있음)
  "$ROOT/scripts/control-set-supabase-secrets.sh" --from-otrunner || true
fi

if ! "$ROOT/scripts/control-set-supabase-secrets.sh" --check; then
  if [[ "${ALLOW_NO_DB:-}" != "1" ]]; then
    echo "Secrets.xcconfig 에 SUPABASE_URL·SUPABASE_ANON_KEY 가 없습니다." >&2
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

SIGNING_UNLOCK="${HOME}/.appstoreconnect/signing/unlock.sh"
if [[ -x "$SIGNING_UNLOCK" && -n "${SIGNING_KEYCHAIN_PASS:-}" ]]; then
  "$SIGNING_UNLOCK" >/dev/null || echo "서명 키체인 잠금 해제 실패 — 그대로 진행" >&2
fi

BUILD_ARGS=()
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  BUILD_ARGS+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
fi

AUTH_ARGS=(
  -allowProvisioningUpdates
  -authenticationKeyPath "$KEY_PATH"
  -authenticationKeyID "$ASC_KEY_ID"
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"
)

VERSION=""
BUILD=""
IPA=""
MAC_OK=0
PKG_FILE=""

upload_only_from_exe() {
  local ver="${1:-0.1.0}"
  local bld="${2:-1}"
  IPA="$(find "$ROOT/EXE/아이패드" -name "OTManager-아이패드-${ver}-빌드${bld}.ipa" -print -quit 2>/dev/null || true)"
  if [[ -z "$IPA" ]]; then
    IPA="$(find "$ROOT/EXE/아이패드" -name 'OTManager-아이패드-*.ipa' -print | sort | tail -1)"
  fi
  [[ -n "$IPA" ]] || { echo "EXE/아이패드 에 IPA 가 없습니다." >&2; exit 1; }
  local base
  base="$(basename "$IPA" .ipa)"
  # OTManager-아이패드-0.1.0-빌드1
  VERSION="$(sed -E 's/^OTManager-아이패드-([0-9.]+)-빌드.*/\1/' <<<"$base")"
  BUILD="$(sed -E 's/^OTManager-아이패드-[0-9.]+-빌드([0-9]+)$/\1/' <<<"$base")"
  PKG_FILE="$(find "$ROOT/EXE/맥" -name "OTManager-맥-${VERSION}-빌드${BUILD}.*" -print -quit 2>/dev/null || true)"
  [[ -n "$PKG_FILE" ]] && MAC_OK=1
  echo "UPLOAD_ONLY: IPA=$(basename "$IPA") version=${VERSION} build=${BUILD}"
}

if [[ "${UPLOAD_ONLY:-0}" == "1" ]]; then
  upload_only_from_exe "${MARKETING_VERSION:-0.1.0}" "${BUILD_NUMBER:-1}"
else
  # Vite → WebDist
  if [[ "${SKIP_VITE_BUILD:-0}" == "1" ]]; then
    SKIP_VITE_BUILD=1 "$ROOT/scripts/control-sync-webdist.sh"
  else
    "$ROOT/scripts/control-sync-webdist.sh"
  fi

  # ASC 앱 레코드 (없으면 생성 시도 — API 키에 CREATE 없으면 수동 필요)
  "$ROOT/scripts/control-ensure-asc-app.sh" || {
    echo "ASC 앱 레코드 자동 생성 실패 — Archive는 계속." >&2
    echo "App Store Connect에서 번들 ID com.otmanager.control 앱을 만든 뒤" >&2
    echo "  UPLOAD_ONLY=1 BUILD_NUMBER=<n> scripts/control-testflight-upload.sh" >&2
    echo "로 재업로드하세요. (이름 예: OT Manager Control — 'OT Manager'는 runner가 씀)" >&2
  }

  (cd "$IOS_DIR" && xcodegen generate >/dev/null)

  mkdir -p "$BUILD_DIR"
  cat > "$BUILD_DIR/ExportOptions-iOS.plist" <<PLIST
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

  cp "$BUILD_DIR/ExportOptions-iOS.plist" "$BUILD_DIR/ExportOptions-Mac.plist"

  echo "== iPad (iOS) Archive =="
  rm -rf "$ARCHIVE_IOS"
  xcodebuild archive \
    -project "$PROJ" \
    -scheme OTManager \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_IOS" \
    "${AUTH_ARGS[@]}" \
    "${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}" \
    2>&1 | redact_log | grep -E "error:|warning: .*OTManager/OTManager/|ARCHIVE (SUCCEEDED|FAILED)|Signing Identity|Provisioning Profile" || true
  [[ -d "$ARCHIVE_IOS" ]] || { echo "iOS Archive 실패" >&2; exit 1; }

  echo "== iOS App Store Export =="
  rm -rf "$EXPORT_IOS"
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_IOS" \
    -exportOptionsPlist "$BUILD_DIR/ExportOptions-iOS.plist" \
    -exportPath "$EXPORT_IOS" \
    "${AUTH_ARGS[@]}" \
    2>&1 | redact_log | grep -E "error|EXPORT (SUCCEEDED|FAILED)" || true

  IPA="$(find "$EXPORT_IOS" -maxdepth 1 -name '*.ipa' -print -quit)"
  if [[ -z "$IPA" ]]; then
    echo "IPA 가 만들어지지 않았습니다." >&2
    exit 1
  fi

  PLIST_APP="$ARCHIVE_IOS/Products/Applications/OTManager.app/Info.plist"
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST_APP")"
  BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$PLIST_APP")"
  for k in SUPABASE_URL SUPABASE_ANON_KEY; do
    v="$(/usr/libexec/PlistBuddy -c "Print $k" "$PLIST_APP" 2>/dev/null || true)"
    if [[ -n "$v" && "$v" != '$('* ]]; then
      echo "빌드 안 $k: 포함됨 (${#v}자)"
    elif [[ "${ALLOW_NO_DB:-}" != "1" ]]; then
      echo "빌드 안 $k 가 비어 있습니다 — 업로드 중단" >&2
      exit 1
    fi
  done
  unset v

  mkdir -p "$ROOT/EXE/아이패드"
  cp "$IPA" "$ROOT/EXE/아이패드/OTManager-아이패드-${VERSION}-빌드${BUILD}.ipa"
  echo "IPA: EXE/아이패드/OTManager-아이패드-${VERSION}-빌드${BUILD}.ipa"

  if [[ "${SKIP_MAC:-0}" != "1" ]]; then
    echo "== Mac (Catalyst) Archive =="
    rm -rf "$ARCHIVE_MAC"
    set +e
    xcodebuild archive \
      -project "$PROJ" \
      -scheme OTManager \
      -configuration Release \
      -destination 'generic/platform=macOS,variant=Mac Catalyst' \
      -archivePath "$ARCHIVE_MAC" \
      "${AUTH_ARGS[@]}" \
      "${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}" \
      >"$BUILD_DIR/mac-archive.log" 2>&1
    mac_archive_status=$?
    set -e
    redact_log <"$BUILD_DIR/mac-archive.log" | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)|Signing Identity|Provisioning Profile" || true
    if [[ $mac_archive_status -eq 0 && -d "$ARCHIVE_MAC" ]]; then
      echo "== Mac App Store Export =="
      rm -rf "$EXPORT_MAC"
      xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_MAC" \
        -exportOptionsPlist "$BUILD_DIR/ExportOptions-Mac.plist" \
        -exportPath "$EXPORT_MAC" \
        "${AUTH_ARGS[@]}" \
        2>&1 | redact_log | grep -E "error|EXPORT (SUCCEEDED|FAILED)" || true
      PKG="$(find "$EXPORT_MAC" -maxdepth 1 \( -name '*.pkg' -o -name '*.ipa' \) -print -quit)"
      if [[ -n "$PKG" ]]; then
        mkdir -p "$ROOT/EXE/맥"
        ext="${PKG##*.}"
        cp "$PKG" "$ROOT/EXE/맥/OTManager-맥-${VERSION}-빌드${BUILD}.${ext}"
        echo "Mac: EXE/맥/OTManager-맥-${VERSION}-빌드${BUILD}.${ext}"
        MAC_OK=1
        PKG_FILE="$ROOT/EXE/맥/OTManager-맥-${VERSION}-빌드${BUILD}.${ext}"
      else
        echo "Mac Export 산출물 없음 — iPad IPA만 업로드 (Apple Silicon은 Designed for iPad로 설치 가능)" >&2
      fi
    else
      echo "Mac Catalyst Archive 실패 — iPad IPA만 업로드 (Designed for iPad Mac 가능)" >&2
    fi
  fi
fi

if [[ "${SKIP_UPLOAD:-0}" == "1" ]]; then
  echo "SKIP_UPLOAD=1 — 업로드 생략 (버전 ${VERSION} 빌드 ${BUILD})"
  exit 0
fi

echo "== TestFlight 업로드 (iOS/iPad) =="
set +e
xcrun altool --upload-app \
  --type ios \
  --file "$IPA" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID" \
  2>&1 | redact_log
ios_upload=$?
set -e
if [[ $ios_upload -ne 0 ]]; then
  echo "iOS 업로드 실패. ASC에 com.otmanager.control 앱 레코드가 있는지 확인하세요." >&2
  echo "만든 뒤: UPLOAD_ONLY=1 BUILD_NUMBER=${BUILD} scripts/control-testflight-upload.sh" >&2
  exit "$ios_upload"
fi
echo "iOS 업로드 요청 끝: 버전 ${VERSION} (빌드 ${BUILD})"

if [[ "$MAC_OK" == "1" && -n "$PKG_FILE" ]]; then
  echo "== TestFlight 업로드 (Mac) =="
  xcrun altool --upload-app \
    --type macos \
    --file "$PKG_FILE" \
    --apiKey "$ASC_KEY_ID" \
    --apiIssuer "$ASC_ISSUER_ID" \
    2>&1 | redact_log || echo "Mac 업로드 실패 — ASC에서 Mac 플랫폼/Catalyst 설정을 확인하세요." >&2
fi

echo "완료: com.otmanager.control ${VERSION} (${BUILD})"
