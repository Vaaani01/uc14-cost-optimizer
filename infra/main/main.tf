locals {
  name = "uc14"
  # Shared infrastructure gets Environment=shared. Each workload overrides it.
  common_tags = {
    Project     = local.name
    Owner       = var.owner
    Environment = "shared"
    ManagedBy   = "terraform"
  }
}

module "network" {
  source   = "./modules/network"
  name     = local.name
  vpc_cidr = var.vpc_cidr
}

module "workloads" {
  source                = "./modules/workloads"
  name                  = local.name
  subnet_ids            = module.network.private_subnet_ids
  app_security_group_id = module.network.app_security_group_id
  db_security_group_id  = module.network.db_security_group_id
  instances             = var.instances
  database              = var.database
}

module "scheduler" {
  source              = "./modules/scheduler"
  name                = local.name
  source_dir          = "${path.root}/../../src"
  target_environments = var.target_environments
  timezone            = var.timezone
  stop_schedule       = var.stop_schedule
  start_schedule      = var.start_schedule
  sns_topic_arn       = module.monitoring.sns_topic_arn
  kms_key_arn         = module.monitoring.kms_key_arn
}

module "monitoring" {
  source        = "./modules/monitoring"
  name          = local.name
  alert_email   = var.alert_email
  function_name = module.scheduler.function_name
  dlq_name      = module.scheduler.dlq_name
  metric_space  = module.scheduler.metric_namespace
}

module "budgets" {
  source             = "./modules/budgets"
  name               = local.name
  monthly_limit_usd  = var.monthly_budget_usd
  early_warning_usd  = var.early_warning_budget_usd
  sns_topic_arn      = module.monitoring.sns_topic_arn
  activate_cost_tags = var.activate_cost_tags
}

module "tag_governance" {
  source                 = "./modules/tag_governance"
  name                   = local.name
  required_tags          = ["Environment", "Owner", "Project"]
  allowed_environments   = ["dev", "test", "prod"]
  allowed_instance_types = ["t3.micro", "t3.small"]
}
