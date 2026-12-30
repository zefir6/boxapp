# Sourced by the test scripts. Starts a disposable Homebox in Docker on $PORT and a fake AI on $AI_PORT, and sets URL, KEY and
# AI_URL. Both go away when the script ends. Never touches the server in .env.
NAME="boxapp-test-$$" AI_URL="http://127.0.0.1:$AI_PORT"
URL="http://127.0.0.1:$PORT"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; [ -z "${AI_PID:-}" ] || kill "$AI_PID" 2>/dev/null || true; }
trap cleanup EXIT

docker run -d --name "$NAME" -p "127.0.0.1:$PORT:7745" -e HBOX_OPTIONS_ALLOW_REGISTRATION=true \
  -e HBOX_AUTH_API_KEY_PEPPER="$(openssl rand -hex 32)" ghcr.io/sysadminsmedia/homebox:0.27.1 >/dev/null
python3 scripts/fake_ai.py $AI_PORT & AI_PID=$!
for _ in $(seq 60); do curl -fs "$URL/api/v1/status" >/dev/null && break; sleep 0.5; done

post() { curl -fsS -H 'Content-Type: application/json' "${@:3}" -d "$2" "$URL/api/v1/$1"; }
json() { python3 -c "import json,sys; print(json.load(sys.stdin)['token'])"; }
post users/register '{"name":"t","email":"t@example.com","password":"testtest1234","token":""}'
LOGIN=$(post users/login '{"username":"t@example.com","password":"testtest1234"}' | json)
KEY=$(post users/self/api-keys '{"name":"test"}' -H "Authorization: Bearer ${LOGIN#Bearer }" | json)
