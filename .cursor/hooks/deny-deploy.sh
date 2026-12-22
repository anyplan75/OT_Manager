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
printf '{"permission":"deny","user_message":"%s","agent_message":"%s. 사용자가 \"배포해\"라고 명시하기 전까지 TestFlight/ASC/APK 등 배포·업로드 명령을 실행하지 마세요. (임시 허용: CURSOR_ALLOW_DEPLOY=1)"}\n' "$MSG" "$MSG"
