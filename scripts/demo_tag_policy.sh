#!/usr/bin/env bash
# Show the tagging policy working. Uses EC2 --dry-run, so nothing is launched.
# Sign in as an IAM user or SSO role first: the root user cannot assume roles.
set -euo pipefail
export AWS_REGION="${AWS_REGION:-ap-south-1}"
ROLE="$(aws iam get-role --role-name uc14-developer --query Role.Arn --output text)"
SUBNET="$(aws ec2 describe-subnets --filters Name=tag:Name,Values=uc14-private-1 --query 'Subnets[0].SubnetId' --output text)"
IMAGE="$(aws ec2 describe-instances --filters Name=tag:Name,Values=uc14-dev-app --query 'Reservations[0].Instances[0].ImageId' --output text)"

read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN < <(
  aws sts assume-role --role-arn "$ROLE" --role-session-name tag-demo \
    --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text)
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
unset AWS_PROFILE

try() {
  local title="$1" output
  shift
  output="$(aws ec2 run-instances --dry-run --image-id "$IMAGE" --instance-type t3.micro \
    --subnet-id "$SUBNET" "$@" 2>&1 || true)"
  case "$output" in
    *DryRunOperation*) echo "ALLOWED  $title" ;;
    *UnauthorizedOperation*) echo "DENIED   $title" ;;
    *) echo "ERROR    $title: $output" ;;
  esac
}

tags() { echo "ResourceType=instance,Tags=[$1]"; }
ALL='{Key=Environment,Value=dev},{Key=Owner,Value=demo},{Key=Project,Value=uc14}'
try "no tags"
try "Owner tag missing" --tag-specifications "$(tags '{Key=Environment,Value=dev},{Key=Project,Value=uc14}')"
try "Environment=random" --tag-specifications "$(tags "${ALL/Value=dev/Value=random}")"
try "all required tags" --tag-specifications "$(tags "$ALL")"
