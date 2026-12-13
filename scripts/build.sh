#!/usr/bin/env bash
# Package the Lambda. The same commit always gives the same zip.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rm -f build/scheduler.zip
cd src
find . -name '*.py' -exec touch -d '2020-01-01 00:00:00 UTC' {} +
find . -name '*.py' | LC_ALL=C sort | TZ=UTC zip -X -q ../build/scheduler.zip -@
echo "Built build/scheduler.zip"
