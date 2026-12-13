# Sample resources that the scheduler manages. prod-app proves production is safe.

variable "name" { type = string }
variable "subnet_ids" { type = list(string) }
variable "app_security_group_id" { type = string }
variable "db_security_group_id" { type = string }
variable "instances" {
  type = map(object({
    environment   = string
    instance_type = string
  }))
}
variable "database" {
  type = object({
    environment    = string
    instance_class = string
    storage_gb     = number
  })
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  # Spread instances across the subnets, and therefore the AZs.
  subnet_for = { for i, key in sort(keys(var.instances)) : key => var.subnet_ids[i % length(var.subnet_ids)] }
}

resource "aws_instance" "app" {
  for_each               = var.instances
  ami                    = nonsensitive(data.aws_ssm_parameter.al2023.value)
  instance_type          = each.value.instance_type
  subnet_id              = local.subnet_for[each.key]
  vpc_security_group_ids = [var.app_security_group_id]
  ebs_optimized          = true

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  # Standard mode cannot run up surprise CPU credit charges.
  credit_specification {
    cpu_credits = "standard"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
    tags = {
      Name        = "${var.name}-${each.key}"
      Environment = each.value.environment
    }
  }

  tags = {
    Name        = "${var.name}-${each.key}"
    Environment = each.value.environment
  }

  lifecycle {
    ignore_changes = [ami] # a newer image must not replace running servers
  }
}

resource "aws_db_subnet_group" "this" {
  name       = var.name
  subnet_ids = var.subnet_ids
}

resource "aws_db_instance" "this" {
  identifier     = "${var.name}-${var.database.environment}-db"
  engine         = "postgres"
  engine_version = "17"
  instance_class = var.database.instance_class

  allocated_storage = var.database.storage_gb
  storage_type      = "gp3"
  storage_encrypted = true

  username                    = "uc14admin"
  manage_master_user_password = true # RDS keeps the password in Secrets Manager

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.db_security_group_id]
  publicly_accessible    = false

  iam_database_authentication_enabled = true
  auto_minor_version_upgrade          = true

  # Disposable sample database: these settings allow a clean terraform destroy.
  backup_retention_period = 1
  skip_final_snapshot     = true
  deletion_protection     = false

  copy_tags_to_snapshot = true
  tags                  = { Environment = var.database.environment }
}

output "instance_ids" { value = { for key, instance in aws_instance.app : key => instance.id } }
output "database_id" { value = aws_db_instance.this.identifier }
