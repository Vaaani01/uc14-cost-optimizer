#!/usr/bin/env bash
# Point the live alias at an earlier version. Usage: scripts/rollback.sh VERSION
set -euo pipefail
VERSION="${1:?Usage: rollback.sh VERSION}"
FUNCTION="${FUNCTION:-uc14-scheduler}"
[[ "$VERSION" =~ ^[0-9]+$ ]] || { echo "VERSION must be a number"; exit 1; }

OLD="$(aws lambda get-alias --function-name "$FUNCTION" --name live --query FunctionVersion --output text)"
aws lambda get-function --function-name "$FUNCTION" --qualifier "$VERSION" >/dev/null
aws lambda update-alias --function-name "$FUNCTION" --name live --function-version "$VERSION" >/dev/null
echo "live rolled back from version ${OLD} to version ${VERSION}"
