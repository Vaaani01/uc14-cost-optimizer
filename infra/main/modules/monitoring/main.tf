variable "name" { type = string }
variable "alert_email" {
  type      = string
  sensitive = true
}
variable "function_name" { type = string }
variable "dlq_name" { type = string }
variable "metric_space" { type = string }

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# ---- Encrypted alert topic ----
# A customer key is required: Budgets and CloudWatch cannot publish to a topic
# encrypted with the AWS-managed aws/sns key.

data "aws_iam_policy_document" "key" {
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
  statement {
    sid       = "AlertServices"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com", "cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_kms_key" "alerts" {
  description             = "Encrypts the UC14 alert topic"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.key.json
}

resource "aws_kms_alias" "alerts" {
  name          = "alias/${var.name}-alerts"
  target_key_id = aws_kms_key.alerts.key_id
}

resource "aws_sns_topic" "alerts" {
  name              = "${var.name}-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn
}

data "aws_iam_policy_document" "topic" {
  statement {
    sid       = "AlertServicesPublish"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com", "cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.topic.json
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---- Alarms ----

resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = "${var.name}-scheduler-errors"
  alarm_description   = "A stop or start run failed. Check the Lambda log."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = var.function_name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "missed_stop" {
  alarm_name          = "${var.name}-stop-did-not-run"
  alarm_description   = "No stop run in 24 hours, so resources may be running overnight."
  namespace           = var.metric_space
  metric_name         = "RunCompleted"
  dimensions          = { Action = "stop" }
  statistic           = "Sum"
  period              = 86400
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "dlq" {
  alarm_name          = "${var.name}-failed-runs-waiting"
  alarm_description   = "A run failed after its retries and is in the dead-letter queue."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = var.dlq_name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# ---- Dashboard ----

locals {
  region = data.aws_region.current.region
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = "${var.name}-scheduler"
  dashboard_body = jsonencode({
    widgets = [
      {
        type = "alarm", x = 0, y = 0, width = 24, height = 3
        properties = {
          title = "Alarms"
          alarms = [
            aws_cloudwatch_metric_alarm.errors.arn,
            aws_cloudwatch_metric_alarm.missed_stop.arn,
            aws_cloudwatch_metric_alarm.dlq.arn,
          ]
        }
      },
      {
        type = "metric", x = 0, y = 3, width = 12, height = 6
        properties = {
          title = "Resources stopped and started", region = local.region, stat = "Sum", period = 300
          metrics = [
            [var.metric_space, "ResourcesChanged", "Action", "stop", { label = "Stopped" }],
            [var.metric_space, "ResourcesChanged", "Action", "start", { label = "Started" }],
            [var.metric_space, "ResourcesFailed", "Action", "stop", { label = "Failed to stop" }],
            [var.metric_space, "ResourcesFailed", "Action", "start", { label = "Failed to start" }],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 3, width = 12, height = 6
        properties = {
          title = "Lambda health", region = local.region, stat = "Sum", period = 300
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", var.function_name],
            ["AWS/Lambda", "Errors", "FunctionName", var.function_name],
          ]
        }
      },
      {
        type = "log", x = 0, y = 9, width = 24, height = 6
        properties = {
          title = "Latest runs", region = local.region, view = "table"
          query = "SOURCE '/aws/lambda/${var.function_name}' | fields @timestamp, @message | filter @message like /matched|Could not/ | sort @timestamp desc | limit 20"
        }
      },
    ]
  })
}

output "sns_topic_arn" { value = aws_sns_topic.alerts.arn }
output "kms_key_arn" { value = aws_kms_key.alerts.arn }
output "dashboard_name" { value = aws_cloudwatch_dashboard.this.dashboard_name }
