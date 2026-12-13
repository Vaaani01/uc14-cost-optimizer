variable "region" {
  description = "AWS region for all resources"
  type        = string
  default     = "ap-south-1"
}

variable "owner" {
  description = "Value of the Owner tag on every resource"
  type        = string
}

variable "alert_email" {
  description = "Address that receives scheduler summaries, alarms and budget alerts"
  type        = string
  sensitive   = true
  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "Enter a valid email address."
  }
}

variable "vpc_cidr" {
  description = "Address range of the VPC"
  type        = string
  default     = "10.20.0.0/16"
}

variable "instances" {
  description = "Sample EC2 instances. Two t3.micro use 4 of the 5 vCPUs a new account allows; RDS covers test"
  type = map(object({
    environment   = string
    instance_type = optional(string, "t3.micro")
  }))
  default = {
    dev-app  = { environment = "dev" }
    prod-app = { environment = "prod" }
  }
  validation {
    condition     = alltrue([for i in var.instances : contains(["dev", "test", "prod"], i.environment)])
    error_message = "environment must be dev, test or prod."
  }
}

variable "database" {
  description = "Sample RDS database"
  type = object({
    environment    = string
    instance_class = string
    storage_gb     = number
  })
  default = {
    environment    = "test"
    instance_class = "db.t4g.micro"
    storage_gb     = 20
  }
}

variable "target_environments" {
  description = "Environments the scheduler may stop and start"
  type        = list(string)
  default     = ["dev", "test"]
  validation {
    condition     = length(var.target_environments) > 0 && alltrue([for e in var.target_environments : contains(["dev", "test"], e)])
    error_message = "Only dev and test can be scheduled. Production is never a target."
  }
}

variable "timezone" {
  description = "Time zone used by both schedules"
  type        = string
  default     = "Asia/Kolkata"
}

variable "stop_schedule" {
  description = "Runs every day so RDS is stopped again after its automatic 7-day restart"
  type        = string
  default     = "cron(0 20 * * ? *)"
}

variable "start_schedule" {
  description = "Working days only"
  type        = string
  default     = "cron(0 8 ? * MON-FRI *)"
}

variable "monthly_budget_usd" {
  description = "Monthly budget that alerts at 50, 80 and 100 percent"
  type        = number
  default     = 10
}

variable "early_warning_budget_usd" {
  description = "Very low budget, used to prove that a real alert arrives"
  type        = number
  default     = 1
}

variable "activate_cost_tags" {
  description = "Turn on about a day after the first apply, once AWS Billing has seen the tags"
  type        = bool
  default     = false
}
