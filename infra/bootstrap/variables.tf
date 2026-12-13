variable "region" {
  description = "AWS region for all resources"
  type        = string
  default     = "ap-south-1"
}

variable "owner" {
  description = "Value of the Owner tag"
  type        = string
}

variable "github_repository" {
  description = "Repository allowed to deploy, as owner/name"
  type        = string
  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "Use the form owner/name."
  }
}

variable "create_oidc_provider" {
  description = "Set to false if this account already has the GitHub OIDC provider"
  type        = bool
  default     = true
}

variable "github_owner_id" {
  description = "Numeric ID from https://api.github.com/repos/OWNER/NAME (owner.id)"
  type        = number
}

variable "github_repository_id" {
  description = "Numeric ID from https://api.github.com/repos/OWNER/NAME (id)"
  type        = number
}
