#!/usr/bin/env bash
# TestFlight / ASC / APK 등 배포·업로드 셸 명령 차단
# 사용자 배포 승인 후: CURSOR_ALLOW_DEPLOY=1 로 우회
set -euo pipefail
cat >/dev/null
if [[ "${CURSOR_ALLOW_DEPLOY:-}" == "1" || "${CURSOR_ALLOW_DEPLOY:-}" == "true" || "${CURSOR_ALLOW_DEPLOY:-}" == "YES" || "${CURSOR_ALLOW_DEPLOY:-}" == "yes" ]]; then
  printf '{"permission":"allow"}\n'
  exit 0
fi
MSG='사용자 배포 승인 필요'
printf '{"permission":"deny","user_message":"%s","agent_message":"%s. 여기서 멈추고 사용자에게 배포 승인을 요청하세요."}\n' "$MSG" "$MSG"
