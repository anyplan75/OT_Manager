#!/usr/bin/env bash
# App Store Connect에 OT Manager 관제 앱(com.otmanager.control) 레코드가 없으면 생성
# 비밀 열쇠 값은 화면에 찍지 않습니다.
set -euo pipefail

BUNDLE_ID="${BUNDLE_ID:-com.otmanager.control}"
APP_NAME="${APP_NAME:-OT Manager}"
SKU="${SKU:-otmanager-control}"
PRIMARY_LOCALE="${PRIMARY_LOCALE:-ko}"
PLATFORMS="${PLATFORMS:-IOS,MAC_OS}"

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

export ASC_KEY_ID ASC_ISSUER_ID KEY_PATH BUNDLE_ID APP_NAME SKU PRIMARY_LOCALE PLATFORMS
python3 <<'PY'
import json, os, sys, time, urllib.error, urllib.request
import jwt  # PyJWT

key_id = os.environ["ASC_KEY_ID"]
issuer = os.environ["ASC_ISSUER_ID"]
key_path = os.environ["KEY_PATH"]
bundle_id = os.environ["BUNDLE_ID"]
app_name = os.environ["APP_NAME"]
sku = os.environ["SKU"]
locale = os.environ["PRIMARY_LOCALE"]
platforms = [p.strip() for p in os.environ["PLATFORMS"].split(",") if p.strip()]

private_key = open(key_path, "r", encoding="utf-8").read()
now = int(time.time())
token = jwt.encode(
    {"iss": issuer, "iat": now, "exp": now + 19 * 60, "aud": "appstoreconnect-v1"},
    private_key,
    algorithm="ES256",
    headers={"kid": key_id, "typ": "JWT"},
)
if isinstance(token, bytes):
    token = token.decode("ascii")

def api(method, path, body=None):
    url = "https://api.appstoreconnect.apple.com" + path
    data = None if body is None else json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read().decode("utf-8")
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            payload = json.loads(raw) if raw else {}
        except json.JSONDecodeError:
            payload = {"raw": raw[:500]}
        return e.code, payload

def err_detail(payload):
    errs = payload.get("errors") or []
    parts = []
    for e in errs:
        parts.append(f"{e.get('code')}: {e.get('detail') or e.get('title')}")
    return "; ".join(parts) or str(payload)[:300]

# 1) 앱이 이미 있는지
status, data = api("GET", f"/v1/apps?filter[bundleId]={bundle_id}")
if status != 200:
    print(f"앱 조회 실패 ({status}): {err_detail(data)}", file=sys.stderr)
    sys.exit(1)
apps = data.get("data") or []
if apps:
    app_id = apps[0]["id"]
    print(f"ASC 앱 이미 있음: {bundle_id} (id={app_id})")
    sys.exit(0)

# 2) 번들 ID 등록(없으면)
status, data = api("GET", f"/v1/bundleIds?filter[identifier]={bundle_id}")
if status != 200:
    print(f"번들 ID 조회 실패 ({status}): {err_detail(data)}", file=sys.stderr)
    sys.exit(1)
bundle_rows = data.get("data") or []
if not bundle_rows:
    # IOS 플랫폼으로 등록 (Catalyst/Designed for iPad Mac은 같은 번들)
    body = {
        "data": {
            "type": "bundleIds",
            "attributes": {
                "identifier": bundle_id,
                "name": "OT Manager Control",
                "platform": "IOS",
            },
        }
    }
    status, data = api("POST", "/v1/bundleIds", body)
    if status not in (200, 201):
        print(f"번들 ID 생성 실패 ({status}): {err_detail(data)}", file=sys.stderr)
        sys.exit(1)
    print(f"번들 ID 등록됨: {bundle_id}")
else:
    print(f"번들 ID 이미 있음: {bundle_id}")

# 3) 앱 레코드 생성
body = {
    "data": {
        "type": "apps",
        "attributes": {
            "bundleId": bundle_id,
            "name": app_name,
            "primaryLocale": locale,
            "sku": sku,
            "platforms": platforms,
        },
    }
}
status, data = api("POST", "/v1/apps", body)
if status not in (200, 201):
    # 플랫폼 필드가 거절되면 iOS만으로 재시도
    print(f"앱 생성 1차 실패 ({status}): {err_detail(data)} — iOS만으로 재시도", file=sys.stderr)
    body["data"]["attributes"]["platforms"] = ["IOS"]
    status, data = api("POST", "/v1/apps", body)
if status not in (200, 201):
    print(f"앱 생성 실패 ({status}): {err_detail(data)}", file=sys.stderr)
    sys.exit(1)
app_id = data["data"]["id"]
print(f"ASC 앱 생성됨: {bundle_id} name={app_name} (id={app_id})")
PY
