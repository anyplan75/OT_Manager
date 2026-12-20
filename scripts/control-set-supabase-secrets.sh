#!/usr/bin/env bash
# OT Manager 관제 앱 Secrets.xcconfig 도우미 (OTRunner 와 동일 패턴, 경로는 ios/OTManager)
#
#   scripts/control-set-supabase-secrets.sh
#   scripts/control-set-supabase-secrets.sh --from-env
#   scripts/control-set-supabase-secrets.sh --from-file <파일|->
#   scripts/control-set-supabase-secrets.sh --from-otrunner  # OTRunner Secrets 에서 URL·키만 복사
#   scripts/control-set-supabase-secrets.sh --check
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FILE="$ROOT/ios/OTManager/OTManager/Config/Secrets.xcconfig"
OTR="$ROOT/ios/OTRunner/OTRunner/Config/Secrets.xcconfig"

if [[ "${1:-}" == "--check" ]]; then
  grep -Eq '^SUPABASE_URL *= *[^ ]+' "$FILE" 2>/dev/null && grep -Eq '^SUPABASE_ANON_KEY *= *[^ ]+' "$FILE" 2>/dev/null
  exit $?
fi

if ! (cd "$ROOT" && git check-ignore -q "$FILE"); then
  echo "Secrets.xcconfig 가 .gitignore 에 없습니다 — 중단" >&2
  exit 1
fi

mkdir -p "$(dirname "$FILE")"

if [[ "${1:-}" == "--from-otrunner" ]]; then
  if [[ ! -f "$OTR" ]]; then
    echo "OTRunner Secrets.xcconfig 가 없습니다." >&2
    exit 1
  fi
  eval "$(python3 - "$OTR" <<'PY'
import re, shlex, sys
from pathlib import Path
vals = {}
for line in Path(sys.argv[1]).read_text().splitlines():
    if "=" not in line or line.strip().startswith("//"):
        continue
    k, v = line.split("=", 1)
    k, v = k.strip(), v.strip()
    if k in ("SUPABASE_URL", "SUPABASE_ANON_KEY") and v:
        # xcconfig 이스케이프를 실제 URL로
        vals[k] = v.replace("/$()/", "//")
for k, v in vals.items():
    print(f"{k}={shlex.quote(v)}")
PY
)"
  url="${SUPABASE_URL:-}"
  key="${SUPABASE_ANON_KEY:-}"
elif [[ "${1:-}" == "--from-env" ]]; then
  url="${SUPABASE_URL:-}"
  key="${SUPABASE_ANON_KEY:-}"
elif [[ "${1:-}" == "--from-file" ]]; then
  src="${2:-}"
  [[ "$src" == "-" ]] && src=/dev/stdin
  if [[ -z "$src" || ( "$src" != /dev/stdin && ! -f "$src" ) ]]; then
    echo "읽을 파일이 없습니다." >&2
    exit 1
  fi
  env_value() {
    grep -E "^\s*(export\s+)?(VITE_)?$1\s*=" <<<"$content" | tail -n 1 | sed -E 's/^[^=]*=\s*//; s/\s+$//; s/^["'"'"']//; s/["'"'"']$//'
  }
  content="$(cat "$src")"
  url="$(env_value SUPABASE_URL)"
  key="$(env_value SUPABASE_ANON_KEY)"
  unset content
else
  read -r -s -p "Supabase URL: " url; echo
  read -r -s -p "Supabase anon key: " key; echo
fi

if [[ ! "$url" =~ ^https?://[^[:space:]]+$ || -z "$key" || "$key" =~ [[:space:]] ]]; then
  echo "주소 또는 anon key 형식이 맞지 않습니다." >&2
  exit 1
fi

# 팀 ID가 없으면 OTRunner 것 복사
if [[ -f "$FILE" ]] && grep -q '^DEVELOPMENT_TEAM' "$FILE" 2>/dev/null; then
  :
elif [[ -f "$OTR" ]] && grep -q '^DEVELOPMENT_TEAM' "$OTR" 2>/dev/null; then
  team_line="$(grep '^DEVELOPMENT_TEAM' "$OTR" | head -1)"
else
  team_line=""
fi

SB_URL="$url" SB_KEY="$key" TEAM_LINE="${team_line:-}" python3 - "$FILE" <<'PY'
import os, re, sys
from pathlib import Path
from urllib.parse import urlsplit
path = Path(sys.argv[1])
text = path.read_text() if path.exists() else ""
lines = [l for l in text.splitlines() if not re.match(r"\s*SUPABASE_(URL|ANON_KEY)\s*=", l)]
p = urlsplit(os.environ["SB_URL"])
url = f"{p.scheme}://{p.netloc}".replace("//", "/$()/")
lines += [f"SUPABASE_URL = {url}", f"SUPABASE_ANON_KEY = {os.environ['SB_KEY']}"]
if os.environ.get("TEAM_LINE") and not any(re.match(r"\s*DEVELOPMENT_TEAM\s*=", l) for l in lines):
    lines.insert(0, os.environ["TEAM_LINE"])
path.write_text("\n".join(lines) + "\n")
os.chmod(path, 0o600)
PY
echo "OT Manager Secrets.xcconfig 에 SUPABASE_URL·SUPABASE_ANON_KEY 를 넣었습니다 (값은 표시하지 않음)."
