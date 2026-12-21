#!/usr/bin/env bash
# TestFlight / ASC / APK 등 배포·업로드 셸 명령 차단
# (사용자가 "배포해"라고 명시하기 전까지)
set -euo pipefail
cat >/dev/null
MSG='사용자 배포 승인 필요'
printf '{"permission":"deny","user_message":"%s","agent_message":"%s. 사용자가 \\"배포해\\"라고 명시하기 전까지 TestFlight/ASC/APK 등 배포·업로드 명령을 실행하지 마세요."}\n' "$MSG" "$MSG"
