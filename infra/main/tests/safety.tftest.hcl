# Runs with a mocked AWS provider: no credentials, no cost.

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-south-1" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["ap-south-1a", "ap-south-1b", "ap-south-1c"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/uc14-mock" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:ap-south-1:123456789012:uc14-alerts" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:ap-south-1:123456789012:uc14-dlq" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:ap-south-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:ap-south-1:123456789012:log-group:mock" }
  }
  mock_resource "aws_lambda_alias" {
    defaults = { arn = "arn:aws:lambda:ap-south-1:123456789012:function:uc14-scheduler:live" }
  }
  mock_resource "aws_cloudwatch_metric_alarm" {
    defaults = { arn = "arn:aws:cloudwatch:ap-south-1:123456789012:alarm:mock" }
  }
}

variables {
  owner       = "tester"
  alert_email = "tester@example.com"
}

run "default_stack_builds" {
  command = apply

  assert {
    condition     = length(output.instance_ids) == 2
    error_message = "Expected one dev and one prod instance."
  }
  assert {
    condition     = output.database_id == "uc14-test-db"
    error_message = "The sample database should belong to the test environment."
  }
}

run "production_cannot_be_targeted" {
  command = plan
  variables {
    target_environments = ["dev", "prod"]
  }
  expect_failures = [var.target_environments]
}

run "unknown_environment_is_rejected" {
  command = plan
  variables {
    instances = { oops = { environment = "staging" } }
  }
  expect_failures = [var.instances]
}

run "bad_email_is_rejected" {
  command = plan
  variables {
    alert_email = "not-an-email"
  }
  expect_failures = [var.alert_email]
}
