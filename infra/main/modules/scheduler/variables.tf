variable "name" { type = string }
variable "source_dir" { type = string }
variable "target_environments" { type = list(string) }
variable "timezone" { type = string }
variable "stop_schedule" { type = string }
variable "start_schedule" { type = string }
variable "sns_topic_arn" { type = string }
variable "kms_key_arn" { type = string }
