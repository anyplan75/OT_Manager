#!/usr/bin/env bash
# OTRunner Supabase 접속 정보를 Secrets.xcconfig(깃허브 차단 파일)에 넣는 도우미 (맥미니에서 실행)
#
#   scripts/ios-set-supabase-secrets.sh            # 화면에 안 보이게 직접 입력
#   scripts/ios-set-supabase-secrets.sh --from-env # 환경 변수 SUPABASE_URL·SUPABASE_ANON_KEY 에서 읽기
#   scripts/ios-set-supabase-secrets.sh --from-file <파일|->  # .env 형식 파일(또는 - = 표준 입력)에서 읽기
#       SUPABASE_URL/VITE_SUPABASE_URL, SUPABASE_ANON_KEY/VITE_SUPABASE_ANON_KEY 줄을 찾음
#       원격 예) 맥북에서: ssh juns-macmini '~/Dev/OT_Manager/scripts/ios-set-supabase-secrets.sh --from-file -' < 내.env
#   scripts/ios-set-supabase-secrets.sh --check    # 들어 있는지만 확인 (값은 안 찍음, 없으면 종료 코드 1)
#
# xcconfig 에서는 // 가 주석이라 주소의 // 를 /$()/ 로 바꿔 적습니다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FILE="$ROOT/ios/OTRunner/OTRunner/Config/Secrets.xcconfig"

if [[ "${1:-}" == "--check" ]]; then
  grep -Eq '^SUPABASE_URL *= *[^ ]+' "$FILE" 2>/dev/null && grep -Eq '^SUPABASE_ANON_KEY *= *[^ ]+' "$FILE" 2>/dev/null
  exit $?
fi

if ! (cd "$ROOT" && git check-ignore -q "$FILE"); then
  echo "Secrets.xcconfig 가 .gitignore 에 없습니다 — 중단" >&2
  exit 1
fi

if [[ "${1:-}" == "--from-env" ]]; then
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
    # 마지막으로 나온 줄의 값, 앞뒤 따옴표·공백 제거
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

SB_URL="$url" SB_KEY="$key" python3 - "$FILE" <<'PY'
import os, re, sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_text() if path.exists() else ""
lines = [l for l in text.splitlines() if not re.match(r"\s*SUPABASE_(URL|ANON_KEY)\s*=", l)]
from urllib.parse import urlsplit
p = urlsplit(os.environ["SB_URL"])
# .../rest/v1/ 같은 경로는 떼고 https://xxxx.supabase.co 까지만 저장
url = f"{p.scheme}://{p.netloc}".replace("//", "/$()/")
lines += [f"SUPABASE_URL = {url}", f"SUPABASE_ANON_KEY = {os.environ['SB_KEY']}"]
path.write_text("\n".join(lines) + "\n")
os.chmod(path, 0o600)
PY
echo "Secrets.xcconfig 에 SUPABASE_URL·SUPABASE_ANON_KEY 를 넣었습니다 (값은 표시하지 않음)."
