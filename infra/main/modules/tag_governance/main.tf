# The tagging policy as IAM rules: a developer can only launch EC2 instances
# that carry every required tag with an approved Environment value.

variable "name" { type = string }
variable "required_tags" { type = list(string) }
variable "allowed_environments" { type = list(string) }
variable "allowed_instance_types" { type = list(string) }

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  scope        = "${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}"
  instance_arn = "arn:aws:ec2:${local.scope}:instance/*"
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

resource "aws_iam_role" "developer" {
  name               = "${var.name}-developer"
  description        = "Can launch small EC2 instances, but only with the required tags"
  assume_role_policy = data.aws_iam_policy_document.trust.json
}

data "aws_iam_policy_document" "developer" {
  statement {
    sid       = "ReadEc2"
    actions   = ["ec2:Describe*"]
    resources = ["*"]
  }
  statement {
    sid     = "LaunchSupportingResources"
    actions = ["ec2:RunInstances"]
    resources = [
      "arn:aws:ec2:${data.aws_region.current.region}::image/*",
      "arn:aws:ec2:${local.scope}:network-interface/*",
      "arn:aws:ec2:${local.scope}:security-group/*",
      "arn:aws:ec2:${local.scope}:subnet/*",
      "arn:aws:ec2:${local.scope}:volume/*",
    ]
  }
  statement {
    sid       = "LaunchSmallInstances"
    actions   = ["ec2:RunInstances"]
    resources = [local.instance_arn]
    condition {
      test     = "StringEquals"
      variable = "ec2:InstanceType"
      values   = var.allowed_instance_types
    }
  }
  statement {
    sid       = "TagOnlyWhileLaunching"
    actions   = ["ec2:CreateTags"]
    resources = ["arn:aws:ec2:${local.scope}:*/*"]
    condition {
      test     = "StringEquals"
      variable = "ec2:CreateAction"
      values   = ["RunInstances"]
    }
  }

  # One Deny per tag. Keys inside a single condition are ANDed, so a combined
  # statement would only deny launches that are missing every tag.
  dynamic "statement" {
    for_each = var.required_tags
    content {
      sid       = "DenyWithout${statement.value}"
      effect    = "Deny"
      actions   = ["ec2:RunInstances"]
      resources = [local.instance_arn]
      condition {
        test     = "Null"
        variable = "aws:RequestTag/${statement.value}"
        values   = ["true"]
      }
    }
  }
  statement {
    sid       = "DenyUnknownEnvironment"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = [local.instance_arn]
    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestTag/Environment"
      values   = var.allowed_environments
    }
  }
}

resource "aws_iam_role_policy" "developer" {
  name   = "tagged-launches-only"
  role   = aws_iam_role.developer.name
  policy = data.aws_iam_policy_document.developer.json
}

output "developer_role_arn" { value = aws_iam_role.developer.arn }
output "policy_json" { value = data.aws_iam_policy_document.developer.json }
