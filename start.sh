#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT > 0 && PORT < 65536 )) || { echo "PORT must be between 1 and 65535." >&2; exit 1; }

STATIC_DIR="${STATIC_DIR:-$PROJECT_DIR/dist}"
if [[ -f "$PROJECT_DIR/package.json" ]]; then
  if [[ -f "$PROJECT_DIR/package-lock.json" || -f "$PROJECT_DIR/npm-shrinkwrap.json" ]]; then
    /usr/bin/time -p npm ci --no-audit --no-fund
  else
    /usr/bin/time -p npm install --no-audit --no-fund
  fi
  if /usr/bin/time -p node -e 'const p=require(process.argv[1]); process.exit(p.scripts?.build ? 0 : 1)' "$PROJECT_DIR/package.json"; then
    /usr/bin/time -p npm run build
  elif [[ -f "$PROJECT_DIR/index.html" ]]; then
    STATIC_DIR="$PROJECT_DIR"
  else
    echo "package.json has no build script and no root index.html." >&2
    exit 1
  fi
elif [[ -f "$PROJECT_DIR/index.html" ]]; then
  STATIC_DIR="$PROJECT_DIR"
else
  echo "No project source found: expected package.json with a build script or index.html in $PROJECT_DIR." >&2
  exit 1
fi

STATIC_DIR="$(cd -- "$STATIC_DIR" 2>/dev/null && pwd -P)" || { echo "Static build directory is missing: $STATIC_DIR" >&2; exit 1; }
case "$STATIC_DIR" in
  "$PROJECT_DIR"|"$PROJECT_DIR"/*) ;;
  *) echo "Static build directory must be inside PROJECT_DIR: $STATIC_DIR" >&2; exit 1 ;;
esac
[[ -f "$STATIC_DIR/index.html" ]] || { echo "Static build is missing index.html: $STATIC_DIR" >&2; exit 1; }

DEPLOYMENT_FILE="/home/runner/work/_temp/omgithub-web/deployment-output.json"
/usr/bin/time -p mkdir -p "$(dirname "$DEPLOYMENT_FILE")"
PROJECT_DIR="$PROJECT_DIR" STATIC_DIR="$STATIC_DIR" DEPLOYMENT_FILE="$DEPLOYMENT_FILE" /usr/bin/time -p node --input-type=module -e '
  import { writeFileSync } from "node:fs";
  writeFileSync(process.env.DEPLOYMENT_FILE, JSON.stringify({ project: process.env.PROJECT_DIR, directory: process.env.STATIC_DIR }));
'

echo "Serving $STATIC_DIR on 0.0.0.0:$PORT"
/usr/bin/time -p python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$STATIC_DIR"
