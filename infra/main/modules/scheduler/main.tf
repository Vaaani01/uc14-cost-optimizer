data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  function_name    = "${var.name}-scheduler"
  metric_namespace = "UC14/Scheduler"
  arn_scope        = "${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}"
}

data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = var.source_dir
  output_path = "${path.root}/../../build/scheduler.zip"
  excludes    = ["**/__pycache__/**", "**/*.pyc"]
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = 14
}

resource "aws_sqs_queue" "dlq" {
  name                      = "${local.function_name}-dlq"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}

# ---- What the Lambda may do ----

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = local.function_name
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

data "aws_iam_policy_document" "lambda" {
  statement {
    sid       = "Discover"
    actions   = ["ec2:DescribeInstances", "rds:DescribeDBInstances"]
    resources = ["*"] # these describe calls cannot be limited to one resource
  }
  statement {
    sid     = "StopStartNonProductionOnly"
    actions = ["ec2:StopInstances", "ec2:StartInstances", "rds:StopDBInstance", "rds:StartDBInstance"]
    resources = [
      "arn:aws:ec2:${local.arn_scope}:instance/*",
      "arn:aws:rds:${local.arn_scope}:db:*",
    ]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Environment"
      values   = var.target_environments
    }
  }
  statement {
    sid       = "WriteLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
  statement {
    sid       = "SendSummary"
    actions   = ["sns:Publish"]
    resources = [var.sns_topic_arn]
  }
  statement {
    sid       = "UseTopicKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
  statement {
    sid       = "SaveFailedRuns"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.dlq.arn]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "scheduler"
  role   = aws_iam_role.lambda.name
  policy = data.aws_iam_policy_document.lambda.json
}

# ---- Function ----

resource "aws_lambda_function" "this" {
  function_name    = local.function_name
  description      = "Stops and starts non-production EC2 and RDS resources by tag"
  role             = aws_iam_role.lambda.arn
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  handler          = "scheduler.handler.lambda_handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  timeout          = 120
  memory_size      = 256
  publish          = true

  environment {
    variables = {
      TARGET_ENVIRONMENTS = join(",", var.target_environments)
      SNS_TOPIC_ARN       = var.sns_topic_arn
      METRIC_NAMESPACE    = local.metric_namespace
    }
  }

  # Terraform creates the function. After that, the pipeline ships new code.
  lifecycle {
    ignore_changes = [filename, source_code_hash, s3_bucket, s3_key]
  }

  depends_on = [aws_iam_role_policy.lambda]
}

# Schedules call this alias. A deployment or a rollback only moves the alias.
resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.this.function_name
  function_version = aws_lambda_function.this.version
  lifecycle {
    ignore_changes = [function_version]
  }
}

resource "aws_lambda_function_event_invoke_config" "live" {
  function_name                = aws_lambda_function.this.function_name
  qualifier                    = aws_lambda_alias.live.name
  maximum_retry_attempts       = 1
  maximum_event_age_in_seconds = 3600
  destination_config {
    on_failure {
      destination = aws_sqs_queue.dlq.arn
    }
  }
}

# ---- Schedules ----

data "aws_iam_policy_document" "events_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "events" {
  name               = "${var.name}-eventbridge"
  assume_role_policy = data.aws_iam_policy_document.events_trust.json
}

data "aws_iam_policy_document" "events" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_alias.live.arn]
  }
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.dlq.arn]
  }
}

resource "aws_iam_role_policy" "events" {
  name   = "invoke-scheduler"
  role   = aws_iam_role.events.name
  policy = data.aws_iam_policy_document.events.json
}

resource "aws_scheduler_schedule_group" "this" {
  name = var.name
}

resource "aws_scheduler_schedule" "this" {
  for_each = {
    stop  = var.stop_schedule
    start = var.start_schedule
  }
  name                         = "${var.name}-${each.key}"
  group_name                   = aws_scheduler_schedule_group.this.name
  description                  = "${each.key} non-production resources"
  schedule_expression          = each.value
  schedule_expression_timezone = var.timezone

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_alias.live.arn
    role_arn = aws_iam_role.events.arn
    input    = jsonencode({ action = each.key, dry_run = false })
    retry_policy {
      maximum_retry_attempts       = 3
      maximum_event_age_in_seconds = 3600
    }
    dead_letter_config {
      arn = aws_sqs_queue.dlq.arn
    }
  }

  depends_on = [aws_iam_role_policy.events]
}
