# 서명 키체인 열기·잠그기 도우미. 업로드 스크립트가 source 해서 씁니다.
#
# Xcode는 빌드할 때 받은 환경변수를 중간 파일(DerivedData)에 그대로 적습니다.
# 그래서 암호를 환경에서 바로 빼고, 잠금 해제 스크립트에만 넘깁니다.

_signing_pass="${SIGNING_KEYCHAIN_PASS:-}"
export -n _signing_pass
unset SIGNING_KEYCHAIN_PASS

_signing_dir="${HOME}/.appstoreconnect/signing"
_signing_keychain="$_signing_dir/signing.keychain-db"
_signing_search_list=()

signing_keychain_has_pass() {
  [[ -n "$_signing_pass" ]]
}

_signing_keychain_close() {
  local status=$?
  trap - EXIT
  _signing_pass=""
  if security lock-keychain "$_signing_keychain"; then
    echo "서명 키체인을 다시 잠갔습니다."
  else
    echo "경고: 서명 키체인을 잠그지 못했습니다. 직접 잠가 주세요." >&2
  fi
  # 잠긴 키체인이 검색 목록에 남으면 다른 앱을 서명할 때 암호 창이 뜰 수 있어 원래 목록으로 돌립니다.
  if [[ ${#_signing_search_list[@]} -gt 0 ]]; then
    security list-keychains -d user -s "${_signing_search_list[@]}" || true
  fi
  exit "$status"
}

# 키체인을 엽니다. 스크립트가 성공·실패·중단 중 무엇으로 끝나도 다시 잠급니다.
# (강제 종료 kill -9 는 막을 수 없습니다.)
signing_keychain_open() {
  local unlock="$_signing_dir/unlock.sh" line
  [[ -x "$unlock" ]] || return 0
  if ! signing_keychain_has_pass; then
    echo "SIGNING_KEYCHAIN_PASS 가 없어 서명 키체인을 열 수 없습니다." >&2
    return 1
  fi

  while IFS= read -r line; do
    line="${line#*\"}"
    line="${line%\"*}"
    [[ -n "$line" ]] && _signing_search_list+=("$line")
  done < <(security list-keychains -d user)

  trap _signing_keychain_close EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # source 하지 않고 따로 실행해야 암호가 이 스크립트와 xcodebuild 쪽으로 새지 않습니다.
  if ! SIGNING_KEYCHAIN_PASS="$_signing_pass" "$unlock" >/dev/null; then
    echo "서명 키체인을 열지 못해 멈춥니다." >&2
    return 1
  fi
  _signing_pass=""
}
