mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  owner                = "tester"
  github_repository    = "octo-org/octo-repo"
  github_owner_id      = 123456
  github_repository_id = 456789
}

run "only_this_repository_can_deploy" {
  command = plan
  assert {
    condition     = local.github_subjects.deploy == "repo:octo-org@123456/octo-repo@456789:environment:production"
    error_message = "The deploy role must trust only the approved production environment."
  }
  assert {
    condition     = local.github_subjects.plan == "repo:octo-org@123456/octo-repo@456789:pull_request"
    error_message = "The plan role must trust only pull requests from this repository."
  }
}
