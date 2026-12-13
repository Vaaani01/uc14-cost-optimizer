#!/usr/bin/env bash
# Blue-green release: publish a new version, test it, then move the live alias.
# If the test fails, the schedules keep using the old version.
set -euo pipefail
: "${ARTIFACTS_BUCKET:?}" "${GIT_SHA:?}"
FUNCTION="${FUNCTION:-uc14-scheduler}"
KEY="scheduler/${GIT_SHA}.zip"
RESPONSE="$(mktemp)"
trap 'rm -f "$RESPONSE"' EXIT

"$(dirname "$0")/build.sh"
aws s3 cp build/scheduler.zip "s3://${ARTIFACTS_BUCKET}/${KEY}" --only-show-errors

aws lambda wait function-updated-v2 --function-name "$FUNCTION"
aws lambda update-function-code --function-name "$FUNCTION" \
  --s3-bucket "$ARTIFACTS_BUCKET" --s3-key "$KEY" --query CodeSha256 --output text
aws lambda wait function-updated-v2 --function-name "$FUNCTION"

OLD="$(aws lambda get-alias --function-name "$FUNCTION" --name live --query FunctionVersion --output text)"
NEW="$(aws lambda publish-version --function-name "$FUNCTION" --description "$GIT_SHA" --query Version --output text)"
aws lambda wait published-version-active --function-name "$FUNCTION" --qualifier "$NEW"

# Smoke test the new version with a dry run. Nothing is stopped.
ERROR="$(aws lambda invoke --function-name "$FUNCTION" --qualifier "$NEW" \
  --cli-binary-format raw-in-base64-out --payload '{"action":"stop","dry_run":true}' \
  --query FunctionError --output text "$RESPONSE")"
if [[ "$ERROR" != "None" ]] || ! grep -q '"dry_run": *true' "$RESPONSE"; then
  echo "Smoke test failed. 'live' stays on version ${OLD}."
  exit 1
fi

aws lambda update-alias --function-name "$FUNCTION" --name live --function-version "$NEW" >/dev/null
echo "live moved from version ${OLD} to version ${NEW}"
