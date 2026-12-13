output "function_name" {
  value = module.scheduler.function_name
}

output "instance_ids" {
  value = module.workloads.instance_ids
}

output "database_id" {
  value = module.workloads.database_id
}

output "dashboard_name" {
  value = module.monitoring.dashboard_name
}

output "developer_role_arn" {
  description = "Assume this role to demonstrate that untagged launches are denied"
  value       = module.tag_governance.developer_role_arn
}
