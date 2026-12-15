#!/bin/sh
set -eu
cd "$(dirname "$0")/../desktop"
if [ ! -x node_modules/.bin/vite ] || [ package-lock.json -nt node_modules/.package-lock.json ]; then
  npm ci
fi
npm run build
