# GitHub Actions signs in with short-lived OIDC tokens. No AWS keys are stored.

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  oidc_arn = "arn:aws:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"
  # Repositories created after 15 July 2026 put numeric IDs in the token subject,
  # so a deleted and re-registered name cannot impersonate this repository.
  owner_name = split("/", var.github_repository)[0]
  repo_name  = split("/", var.github_repository)[1]
  subject    = "repo:${local.owner_name}@${var.github_owner_id}/${local.repo_name}@${var.github_repository_id}"
  # Pull requests may only plan. Deploying needs the approved "production" environment.
  github_subjects = {
    plan   = "${local.subject}:pull_request"
    deploy = "${local.subject}:environment:production"
  }
}

data "aws_iam_policy_document" "github_trust" {
  for_each = local.github_subjects
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [each.value]
    }
  }
}

# Named ci-uc14-* on purpose: the deploy role may only edit roles named uc14-*,
# so it cannot change its own permissions.
resource "aws_iam_role" "github" {
  for_each             = local.github_subjects
  name                 = "ci-uc14-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.github_trust[each.key].json
  max_session_duration = 3600
  depends_on           = [aws_iam_openid_connect_provider.github]
}

resource "aws_iam_role_policy_attachment" "plan_read_only" {
  role       = aws_iam_role.github["plan"].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid = "RegionalServices"
    actions = [
      "ec2:*", "rds:*", "lambda:*", "scheduler:*", "sns:*", "sqs:*",
      "cloudwatch:*", "logs:*", "kms:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }
  statement {
    sid       = "BudgetsAndCostTags"
    actions   = ["budgets:*", "ce:ListCostAllocationTags", "ce:UpdateCostAllocationTagsStatus"]
    resources = ["*"]
  }
  statement {
    sid = "ProjectRolesOnly"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateRole", "iam:UpdateAssumeRolePolicy", "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole",
      "iam:PutRolePolicy", "iam:GetRolePolicy", "iam:DeleteRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/uc14-*"]
  }
  statement {
    sid       = "PassProjectRoles"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/uc14-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com", "scheduler.amazonaws.com"]
    }
  }
  statement {
    sid       = "RdsServiceRole"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/aws-service-role/rds.amazonaws.com/*"]
  }
  statement {
    sid       = "RdsManagedPassword"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource", "secretsmanager:DescribeSecret", "secretsmanager:RotateSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${local.account_id}:secret:rds!*"]
  }
  statement {
    sid       = "AmazonLinuxImageId"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${var.region}::parameter/aws/service/ami-amazon-linux-latest/*"]
  }
  statement {
    sid       = "StateAndArtifacts"
    actions   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = flatten([for b in aws_s3_bucket.this : [b.arn, "${b.arn}/*"]])
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "deploy"
  role   = aws_iam_role.github["deploy"].name
  policy = data.aws_iam_policy_document.deploy.json
}

output "github_variables" {
  description = "Create these as GitHub Actions repository variables"
  value = {
    AWS_REGION       = var.region
    AWS_PLAN_ROLE    = aws_iam_role.github["plan"].arn
    AWS_DEPLOY_ROLE  = aws_iam_role.github["deploy"].arn
    STATE_BUCKET     = local.buckets.state
    ARTIFACTS_BUCKET = local.buckets.artifacts
  }
}
