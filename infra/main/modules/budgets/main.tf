variable "name" { type = string }
variable "monthly_limit_usd" { type = number }
variable "early_warning_usd" { type = number }
variable "sns_topic_arn" { type = string }
variable "activate_cost_tags" { type = bool }

locals {
  budgets = {
    monthly       = { limit = var.monthly_limit_usd, thresholds = [50, 80, 100], forecast = true }
    early-warning = { limit = var.early_warning_usd, thresholds = [100], forecast = false }
  }
}

resource "aws_budgets_budget" "this" {
  for_each     = local.budgets
  name         = "${var.name}-${each.key}"
  budget_type  = "COST"
  time_unit    = "MONTHLY"
  limit_amount = tostring(each.value.limit)
  limit_unit   = "USD"

  # Count usage before credits. Otherwise a credit-funded account shows $0.
  cost_types {
    include_credit = false
    include_refund = false
  }

  dynamic "notification" {
    for_each = each.value.thresholds
    content {
      comparison_operator       = "GREATER_THAN"
      threshold                 = notification.value
      threshold_type            = "PERCENTAGE"
      notification_type         = "ACTUAL"
      subscriber_sns_topic_arns = [var.sns_topic_arn]
    }
  }

  dynamic "notification" {
    for_each = each.value.forecast ? [100] : []
    content {
      comparison_operator       = "GREATER_THAN"
      threshold                 = notification.value
      threshold_type            = "PERCENTAGE"
      notification_type         = "FORECASTED"
      subscriber_sns_topic_arns = [var.sns_topic_arn]
    }
  }
}

# AWS rejects this until Billing has seen the tags, so it is off for the first apply.
resource "aws_ce_cost_allocation_tag" "this" {
  for_each = var.activate_cost_tags ? toset(["Environment", "Owner", "Project"]) : []
  tag_key  = each.value
  status   = "Active"
}
