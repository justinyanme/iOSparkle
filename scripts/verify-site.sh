#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
python3 site/build.py
python3 site/verify.py

scratch=$(mktemp -d)
server_pid=
cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

local_bin=/Users/justinyan/.agents/skills/impeccable/scripts/impeccable
if [[ -n "${IMPECCABLE_BIN:-}" ]]; then
  detector=$(command -v "$IMPECCABLE_BIN")
elif [[ -x "$local_bin" ]]; then
  detector=$local_bin
elif command -v impeccable >/dev/null; then
  detector=$(command -v impeccable)
elif [[ "${CI:-}" == true ]]; then
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
      asset=impeccable-darwin-arm64
      digest=0d96cf802af6c52f3ed0925a409c7f4a1eda6a4c4b8274ff545b1d23e8dd6ae6
      ;;
    Darwin-x86_64)
      asset=impeccable-darwin-x64
      digest=af28d77242fc345f11ade5075c304beef2e938a3df70905a95f9864708ee0a2a
      ;;
    *)
      echo "No pinned Impeccable download for this platform. Set IMPECCABLE_BIN." >&2
      exit 1
      ;;
  esac
  detector="$scratch/$asset"
  curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/pbakaus/impeccable/releases/download/engine-v0.1.31/$asset" \
    --output "$detector"
  printf '%s  %s\n' "$digest" "$detector" | shasum -a 256 --check
  chmod +x "$detector"
else
  echo "Install Impeccable or set IMPECCABLE_BIN to its executable." >&2
  exit 1
fi

if [[ -z "${CHROME_PATH:-}" ]]; then
  chrome_app='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
  if [[ -x "$chrome_app" ]]; then
    CHROME_PATH=$chrome_app
  else
    CHROME_PATH=$(command -v google-chrome || command -v chromium || command -v chromium-browser || true)
  fi
fi
if [[ ! -x "$CHROME_PATH" ]]; then
  echo "Chrome or Chromium is required for live scans. Set CHROME_PATH to its executable." >&2
  exit 1
fi
export CHROME_PATH
"$CHROME_PATH" --version

python3 - "$scratch/port" 2>"$scratch/server.log" <<'PY' &
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys

handler = partial(SimpleHTTPRequestHandler, directory="site/public")
with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
    ready = Path(sys.argv[1])
    pending = ready.with_suffix(".tmp")
    pending.write_text(str(server.server_port), encoding="ascii")
    pending.rename(ready)
    server.serve_forever()
PY
server_pid=$!
for attempt in {1..100}; do
  [[ ! -s "$scratch/port" ]] || break
  kill -0 "$server_pid" 2>/dev/null || break
  sleep 0.05
done
if [[ ! -s "$scratch/port" ]]; then
  cat "$scratch/server.log" >&2
  echo "Could not start the site verification server." >&2
  exit 1
fi
port=$(cat "$scratch/port")

scan() {
  local label=$1
  shift
  local status=0
  "$detector" detect --json --no-config "$@" > "$scratch/findings.json" || status=$?
  python3 - "$scratch/findings.json" "$label" "$status" <<'PY'
import json
from pathlib import Path
import sys

report, label, status = sys.argv[1:]
if status not in {"0", "2"}:
    sys.exit(f"{label} detector failed with exit {status}")
findings = json.loads(Path(report).read_text(encoding="utf-8"))
advisories = sum(item.get("advisory", False) for item in findings)
print(f"{label} {len(findings) - advisories} findings, {advisories} advisories")
if findings:
    print(json.dumps(findings, indent=2), file=sys.stderr)
if findings or status != "0":
    sys.exit(1)
PY
}

# Scan the rendered entry pages and shared UI assets. The link and mirror
# checks above cover every generated chapter.
pages=(site/public/index.html site/public/docs/index.html site/public/docs/quickstart/index.html)
scan "Static HTML, CSS, and JavaScript" "${pages[@]}" site/public/assets/site.css site/public/assets/site.js
for theme in dark light; do
  for viewport in 1440x900 390x844; do
    for route in / /docs/quickstart/; do
      scan "$route theme=$theme viewport=$viewport" --viewport "$viewport" \
        "http://127.0.0.1:$port$route?theme=$theme"
    done
  done
done
echo "Site verification passed."
