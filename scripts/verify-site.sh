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

local_bin="${HOME:-}/.agents/skills/impeccable/scripts/impeccable"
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

# Measures the topbar of each ?route= in a 390px frame. Served only during
# verification so the published site carries no test code.
MEASURE = b"""<!doctype html><meta charset="utf-8"><body><script>
(async () => {
  const results = [];
  for (const route of new URLSearchParams(location.search).getAll("route")) {
    const frame = document.createElement("iframe");
    frame.style.cssText = "width:390px;height:844px;border:0";
    document.body.append(frame);
    await new Promise((done) => { frame.onload = done; frame.src = route; });
    const doc = frame.contentDocument;
    const boxes = [...doc.querySelector(".topbar").children].map((item) => item.getBoundingClientRect());
    const picker = doc.querySelector("[data-lang-picker]");
    picker.open = true;
    const menu = picker.querySelector(".lang-menu").getBoundingClientRect();
    results.push({
      route,
      items: boxes.length,
      scrollWidth: doc.documentElement.scrollWidth,
      clientWidth: doc.documentElement.clientWidth,
      singleRow: Math.max(...boxes.map((box) => box.top)) < Math.min(...boxes.map((box) => box.bottom)),
      trigger: Math.round(picker.querySelector("summary").getBoundingClientRect().height),
      options: [...picker.querySelectorAll(".lang-option")].map((option) => Math.round(option.getBoundingClientRect().height)),
      menu: [Math.round(menu.left), Math.round(menu.right), Math.round(menu.bottom)],
    });
    frame.remove();
  }
  const output = document.createElement("pre");
  output.id = "result";
  output.textContent = JSON.stringify(results);
  document.body.append(output);
})();
</script>"""


class Handler(SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/__measure-topbar"):
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(MEASURE)))
            self.end_headers()
            self.wfile.write(MEASURE)
        else:
            super().do_GET()


handler = partial(Handler, directory="site/public")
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

# Scan all 27 rendered HTML pages and shared UI assets in every language, then
# run live browser scans across entry, overview, code/table, and Q&A routes.
chapters=(quickstart client-sdk channel-and-feed-spec self-hosting cli-and-audit troubleshooting faq)
routes=()
pages=()
for locale in "" zh-hans/ zh-hant/; do
  routes+=(
    "/$locale"
    "/${locale}docs/"
    "/${locale}docs/quickstart/"
    "/${locale}docs/self-hosting/"
    "/${locale}docs/troubleshooting/"
    "/${locale}docs/faq/"
  )
  pages+=("site/public/${locale}index.html" "site/public/${locale}docs/index.html")
  for chapter in "${chapters[@]}"; do
    pages+=("site/public/${locale}docs/${chapter}/index.html")
  done
done
if [[ "${#pages[@]}" -ne 27 ]]; then
  echo "Expected 27 generated HTML pages, found ${#pages[@]}." >&2
  exit 1
fi
scan "Static HTML (27 pages), CSS, and JavaScript" "${pages[@]}" site/public/assets/site.css site/public/assets/site.js
for theme in dark light; do
  for viewport in 1440x900 390x844; do
    for route in "${routes[@]}"; do
      scan "$route theme=$theme viewport=$viewport" --viewport "$viewport" \
        "http://127.0.0.1:$port$route?theme=$theme"
    done
  done
done

# The five topbar items must share one row at 390px with the language menu on screen.
query=""
for route in "${routes[@]}"; do query+="&route=$route"; done
"$CHROME_PATH" --headless --disable-gpu --no-first-run --no-default-browser-check \
  --user-data-dir="$scratch/chrome" --window-size=1024,900 --virtual-time-budget=30000 \
  --dump-dom "http://127.0.0.1:$port/__measure-topbar?${query#&}" > "$scratch/topbar.html" 2>/dev/null
python3 - "$scratch/topbar.html" "${#routes[@]}" <<'PY'
from html import unescape
import json
from pathlib import Path
import re
import sys

expected = int(sys.argv[2])
match = re.search(r'<pre id="result">(.*?)</pre>', Path(sys.argv[1]).read_text(encoding="utf-8"), re.S)
if not match:
    sys.exit("Could not measure the topbar at 390px.")
results = json.loads(unescape(match[1]))
if len(results) != expected:
    sys.exit(f"Measured {len(results)} of {expected} pages at 390px.")
for page in results:
    left, right, _ = page["menu"]
    # Classic scrollbars can take up to 15px of the 390px frame.
    width = page["clientWidth"]
    if not (page["items"] == 5 and page["singleRow"] and width >= 375 and page["scrollWidth"] <= width
            and page["trigger"] >= 44 and min(page["options"]) >= 44 and 0 <= left and right <= width):
        sys.exit(f"{page['route']} topbar fails at 390px: {page}")
    print(f"{page['route']} topbar at 390px: 5 items in one row, no horizontal overflow "
          f"(scrollWidth {page['scrollWidth']} <= clientWidth {width}), menu {left}-{right}px, targets >= 44px")
PY
echo "Site verification passed."
