#!/usr/bin/env bash
# Vite dist/ → ios/OTManager/OTManager/WebDist 복사 (관제 iPad/Mac 앱 번들용)
# 비밀 값은 화면에 찍지 않습니다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WEB_DIST="$ROOT/ios/OTManager/OTManager/WebDist"
SECRETS="$ROOT/ios/OTManager/OTManager/Config/Secrets.xcconfig"

cd "$ROOT"

# Secrets.xcconfig → 빌드 환경 변수 (xcconfig 의 /$()/ → //)
load_secrets_env() {
  [[ -f "$SECRETS" ]] || return 0
  eval "$(python3 - "$SECRETS" <<'PY'
import re, shlex, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text()
vals = {}
for line in text.splitlines():
    line = line.strip()
    if not line or line.startswith("//") or "=" not in line:
        continue
    k, v = line.split("=", 1)
    k, v = k.strip(), v.strip()
    if k in ("SUPABASE_URL", "SUPABASE_ANON_KEY"):
        vals[k] = v.replace("/$()/", "//")
for k, v in vals.items():
    if v:
        print(f"export {k}={shlex.quote(v)}")
PY
)"
}

if [[ "${SKIP_VITE_BUILD:-0}" != "1" ]]; then
  load_secrets_env
  # .env.local 이 있고 환경 변수가 비었으면 Vite loadEnv 가 읽음
  echo "== Vite 관제 UI 빌드 =="
  npm run build
fi

if [[ ! -f "$ROOT/dist/index.html" ]]; then
  echo "dist/index.html 이 없습니다. npm run build 를 먼저 실행하세요." >&2
  exit 1
fi

echo "== WebDist 동기화 =="
rm -rf "$WEB_DIST"
mkdir -p "$WEB_DIST"
# dist 내용만 복사 (숨김 파일 제외)
rsync -a --exclude '.DS_Store' "$ROOT/dist/" "$WEB_DIST/"
# 파일 수·크기만 표시 (경로에 비밀 없음)
python3 - <<PY
from pathlib import Path
root = Path("$WEB_DIST")
files = [p for p in root.rglob("*") if p.is_file()]
size = sum(p.stat().st_size for p in files)
print(f"WebDist: 파일 {len(files)}개, {size/1024:.0f} KB")
PY
