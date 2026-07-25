#!/usr/bin/env bash
set -euo pipefail

MCP_ENDPOINT="${MCP_ENDPOINT:-http://127.0.0.1:8080/mcp}"
MANAGEMENT_ENDPOINT="${MANAGEMENT_ENDPOINT:-http://127.0.0.1:9991}"
EXPECTED_TOOL_COUNT=0
REQUIRED_TOOLS_CSV=""
FORBIDDEN_TOOLS_CSV=""
LIST_TOOLS=false
COMPARE_APPLICATIONS=false
IQ_URL="${SONATYPE_IQ_URL:-}"
IQ_USERNAME="${SONATYPE_IQ_USERNAME:-}"
IQ_PASSWORD="${SONATYPE_IQ_PASSWORD:-}"

usage() {
  cat <<'EOF'
Usage: bash tests/verify-mcp.sh [options]

Options:
  --mcp-endpoint URL             MCP endpoint (default: http://127.0.0.1:8080/mcp)
  --management-endpoint URL      Management endpoint (default: http://127.0.0.1:9991)
  --expected-tool-count NUMBER   Require an exact exposed-tool count
  --required-tools CSV           Comma-separated tools that must be exposed
  --forbidden-tools CSV          Comma-separated tools that must not be exposed
  --list-tools                   Print every exposed tool name
  --compare-applications         Compare MCP GetApplications with the IQ REST API
  --iq-url URL                   IQ root URL; defaults to SONATYPE_IQ_URL
  --iq-username USER             IQ username; defaults to SONATYPE_IQ_USERNAME
  --iq-password PASSWORD         IQ password; defaults to SONATYPE_IQ_PASSWORD
  -h, --help                     Show this help
EOF
}

while (($# > 0)); do
  case "$1" in
    --mcp-endpoint)
      MCP_ENDPOINT="$2"
      shift 2
      ;;
    --management-endpoint)
      MANAGEMENT_ENDPOINT="$2"
      shift 2
      ;;
    --expected-tool-count)
      EXPECTED_TOOL_COUNT="$2"
      shift 2
      ;;
    --required-tools)
      REQUIRED_TOOLS_CSV="$2"
      shift 2
      ;;
    --forbidden-tools)
      FORBIDDEN_TOOLS_CSV="$2"
      shift 2
      ;;
    --list-tools)
      LIST_TOOLS=true
      shift
      ;;
    --compare-applications)
      COMPARE_APPLICATIONS=true
      shift
      ;;
    --iq-url)
      IQ_URL="$2"
      shift 2
      ;;
    --iq-username)
      IQ_USERNAME="$2"
      shift 2
      ;;
    --iq-password)
      IQ_PASSWORD="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

for dependency in curl python3 base64; do
  if ! command -v "$dependency" >/dev/null 2>&1; then
    echo "Required command not found: $dependency" >&2
    exit 2
  fi
done

TEMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEMP_DIR"' EXIT
HEADERS_FILE="$TEMP_DIR/headers"
TOOLS_FILE="$TEMP_DIR/tools.json"

mcp_post() {
  local session_id="$1"
  local payload="$2"
  local output_file="$3"

  curl --fail-with-body --silent --show-error \
    -X POST "$MCP_ENDPOINT" \
    -H "Mcp-Session-Id: $session_id" \
    -H "Content-Type: application/json" \
    --data "$payload" \
    -o "$output_file"
}

contains_tool() {
  local tool_name="$1"
  python3 - "$TOOLS_FILE" "$tool_name" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
names = {tool.get("name") for tool in response.get("result", {}).get("tools", [])}
raise SystemExit(0 if sys.argv[2] in names else 1)
PY
}

check_tool_csv() {
  local csv="$1"
  local expected="$2"
  local label="$3"
  local tool_name

  IFS=',' read -r -a tool_names <<<"$csv"
  for tool_name in "${tool_names[@]}"; do
    tool_name="${tool_name#"${tool_name%%[![:space:]]*}"}"
    tool_name="${tool_name%"${tool_name##*[![:space:]]}"}"
    [[ -z "$tool_name" ]] && continue

    if [[ "$expected" == "present" ]] && ! contains_tool "$tool_name"; then
      echo "$label tool '$tool_name' is not exposed." >&2
      exit 1
    fi
    if [[ "$expected" == "absent" ]] && contains_tool "$tool_name"; then
      echo "$label tool '$tool_name' is exposed." >&2
      exit 1
    fi
  done
}

echo "[1/4] Checking management health..."
health="$(curl --fail-with-body --silent --show-error \
  "${MANAGEMENT_ENDPOINT%/}/health")"
if [[ "$health" != "ok" ]]; then
  echo "Health endpoint returned '$health', expected 'ok'." >&2
  exit 1
fi

echo "[2/4] Initializing MCP session..."
curl --fail-with-body --silent --show-error \
  -X POST "$MCP_ENDPOINT" \
  -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"sonatypeiq-mcp-verifier","version":"1.0"}}}' \
  -D "$HEADERS_FILE" \
  -o "$TEMP_DIR/initialize.json"

session_id="$(
  awk 'BEGIN { IGNORECASE=1 }
    /^Mcp-Session-Id:/ {
      sub(/\r$/, "", $2)
      print $2
      exit
    }' "$HEADERS_FILE"
)"
if [[ -z "$session_id" ]]; then
  echo "MCP server did not return Mcp-Session-Id." >&2
  exit 1
fi

mcp_post "$session_id" \
  '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
  "$TEMP_DIR/initialized.json"

echo "[3/4] Validating exposed tools..."
mcp_post "$session_id" \
  '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' \
  "$TOOLS_FILE"

tool_count="$(
  python3 - "$TOOLS_FILE" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
print(len(response.get("result", {}).get("tools", [])))
PY
)"
if ((EXPECTED_TOOL_COUNT > 0)) && ((tool_count != EXPECTED_TOOL_COUNT)); then
  echo "Expected $EXPECTED_TOOL_COUNT tools, got $tool_count." >&2
  exit 1
fi
check_tool_csv "$REQUIRED_TOOLS_CSV" present "Required"
check_tool_csv "$FORBIDDEN_TOOLS_CSV" absent "Forbidden"
echo "      Exposed tools: $tool_count"
if [[ "$LIST_TOOLS" == true ]]; then
  python3 - "$TOOLS_FILE" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
names = sorted(tool.get("name", "") for tool in response.get("result", {}).get("tools", []))
for name in names:
    print(f"      - {name}")
PY
fi

if [[ "$COMPARE_APPLICATIONS" == true ]]; then
  echo "[4/4] Comparing GetApplications with the native IQ REST API..."
  if [[ -z "$IQ_URL" || -z "$IQ_USERNAME" || -z "$IQ_PASSWORD" ]]; then
    echo "Application comparison requires IQ URL, username, and password." >&2
    exit 1
  fi
  if ! contains_tool "GetApplications"; then
    echo "GetApplications must be exposed for live comparison." >&2
    exit 1
  fi

  mcp_post "$session_id" \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"GetApplications","arguments":{"includeCategories":true}}}' \
    "$TEMP_DIR/mcp-applications.json"
  is_error="$(
    python3 - "$TEMP_DIR/mcp-applications.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
print(str(response.get("result", {}).get("isError", False)).lower())
PY
  )"
  if [[ "$is_error" == true ]]; then
    echo "GetApplications returned an MCP error:" >&2
    python3 - "$TEMP_DIR/mcp-applications.json" <<'PY' >&2
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
print(response["result"]["content"][0]["text"])
PY
    exit 1
  fi

  python3 - \
    "$TEMP_DIR/mcp-applications.json" \
    "$TEMP_DIR/mcp-normalized.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    response = json.load(source)
payload = json.loads(response["result"]["content"][0]["text"])
applications = payload.get("applications", [])
applications.sort(key=lambda item: str(item.get("id", "")))
with open(sys.argv[2], "w", encoding="utf-8") as destination:
    json.dump(applications, destination, sort_keys=True, separators=(",", ":"))
PY

  basic_credential="$(
    printf '%s' "${IQ_USERNAME}:${IQ_PASSWORD}" |
      base64 |
      tr -d '\r\n'
  )"
  curl --fail-with-body --silent --show-error \
    "${IQ_URL%/}/api/v2/applications?includeCategories=true" \
    -H "Authorization: Basic $basic_credential" \
    -o "$TEMP_DIR/direct-applications.json"

  python3 - \
    "$TEMP_DIR/direct-applications.json" \
    "$TEMP_DIR/direct-normalized.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as source:
    payload = json.load(source)
applications = payload.get("applications", [])
applications.sort(key=lambda item: str(item.get("id", "")))
with open(sys.argv[2], "w", encoding="utf-8") as destination:
    json.dump(applications, destination, sort_keys=True, separators=(",", ":"))
PY

  if ! cmp -s "$TEMP_DIR/mcp-normalized.json" "$TEMP_DIR/direct-normalized.json"; then
    echo "MCP GetApplications response differs from direct IQ REST response." >&2
    exit 1
  fi
else
  echo "[4/4] Live IQ comparison skipped (use --compare-applications to enable)."
fi

echo "PASS: MCP health, protocol, and tool exposure checks succeeded."
