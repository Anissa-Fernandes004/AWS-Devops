variable "env" {
  description = "Environment name (dev, staging, prod)."
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling group that CodeDeploy deploys to."
  type        = string
}

variable "deployment_config_name" {
  description = "CodeDeployDefault.AllAtOnce (dev) or CodeDeployDefault.OneAtATime (staging/prod)."
  type        = string
  default     = "CodeDeployDefault.OneAtATime"
}

variable "enable_alarms" {
  description = "Create StatusCheckFailed and CPU>90% alarms and stop+roll back on them (2 of the 10 free alarms)."
  type        = bool
  default     = false
}

variable "target_group_name" {
  description = "ALB target group name when demo mode is on, else null."
  type        = string
  default     = null
}

