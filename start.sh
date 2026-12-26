#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
cd "$PROJECT_DIR"
PORT="${PORT:-${APP_PORT:-3000}}"
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT > 0 && PORT < 65536 )) || { echo 'PORT must be an integer from 1 to 65535.' >&2; exit 1; }
export PORT

run_timed() {
  /usr/bin/time -p "$@"
}

BUILT_DIR="$PROJECT_DIR/dist"
run_timed mkdir -p "$BUILT_DIR"

if [[ -f "$PROJECT_DIR/package.json" ]]; then
  run_timed npm install
  if run_timed node -e 'const p=require(process.argv[1]); process.exit(p.scripts?.build ? 0 : 1)' "$PROJECT_DIR/package.json"; then
    run_timed npm run build
    if [[ ! -f "$BUILT_DIR/index.html" ]]; then
      echo "Build completed but $BUILT_DIR/index.html is missing." >&2
      exit 1
    fi
  elif [[ -f "$PROJECT_DIR/public/index.html" ]]; then
    run_timed cp -a "$PROJECT_DIR/public/." "$BUILT_DIR/"
  elif [[ -f "$PROJECT_DIR/index.html" ]]; then
    run_timed cp "$PROJECT_DIR/index.html" "$BUILT_DIR/index.html"
  else
    echo 'No build script or static index.html was found.' >&2
    exit 1
  fi
elif [[ -f "$PROJECT_DIR/public/index.html" ]]; then
  run_timed cp -a "$PROJECT_DIR/public/." "$BUILT_DIR/"
elif [[ -f "$PROJECT_DIR/index.html" ]]; then
  run_timed cp "$PROJECT_DIR/index.html" "$BUILT_DIR/index.html"
else
  echo 'No generated index.html or supported static source was found.' >&2
  exit 1
fi

[[ -f "$BUILT_DIR/index.html" ]] || { echo "Static output is missing: $BUILT_DIR/index.html" >&2; exit 1; }
METADATA_DIR="${OPENCODE_WEB_DIR:-${RUNNER_TEMP:-/home/runner/work/_temp}/omgithub-web}"
run_timed mkdir -p "$METADATA_DIR"
PROJECT_JSON="$PROJECT_DIR" BUILT_JSON="$BUILT_DIR" METADATA_JSON="$METADATA_DIR/deployment-output.json" run_timed node -e 'const fs=require("node:fs"); fs.writeFileSync(process.env.METADATA_JSON, JSON.stringify({project:process.env.PROJECT_JSON,directory:process.env.BUILT_JSON}, null, 2)+"\n")'

echo "Serving $BUILT_DIR on port $PORT"
exec /usr/bin/time -p python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILT_DIR"
