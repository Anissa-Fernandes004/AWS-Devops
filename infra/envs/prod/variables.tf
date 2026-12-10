variable "aws_region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "name_suffix" {
  description = "Same suffix used in infra/bootstrap (artifacts bucket name)."
  type        = string
}

variable "owner" {
  description = "Owner tag value."
  type        = string
  default     = "anissa"
}

variable "admin_cidr" {
  description = "Your public IP as x.x.x.x/32, for exporter scraping. Set in admin.auto.tfvars (git-ignored) or TF_VAR_admin_cidr."
  type        = string
}

variable "cidr" {
  description = "VPC CIDR."
  type        = string
}

variable "ttl" {
  description = "TTL tag: hours this env may live (janitor destroys it after), or never."
  type        = string
}

variable "min_size" {
  description = "ASG min size."
  type        = number
  default     = 1
}

variable "desired_capacity" {
  description = "ASG desired capacity."
  type        = number
  default     = 1
}

variable "max_size" {
  description = "ASG max size."
  type        = number
  default     = 2
}

variable "deployment_config_name" {
  description = "CodeDeploy deployment config."
  type        = string
  default     = "CodeDeployDefault.OneAtATime"
}

variable "enable_scaling_policies" {
  description = "Create CPU and NetworkIn target-tracking policies (4 alarms)."
  type        = bool
  default     = false
}

variable "enable_rollback_alarms" {
  description = "Create StatusCheckFailed and CPU>90% alarms wired to CodeDeploy rollback (2 alarms)."
  type        = bool
  default     = false
}

variable "enable_alb" {
  description = "DEMO MODE ONLY: creates an ALB (~$0.03/h incl. LCU). Leave false except for a 1-2 h recording."
  type        = bool
  default     = false
}

variable "deploy_engine" {
  description = "\"ssm\" (SSM Run Command; works on AWS Free plan accounts) or \"codedeploy\" (paid-plan accounts)."
  type        = string
  default     = "ssm"
}
