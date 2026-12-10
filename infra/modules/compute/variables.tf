variable "env" {
  description = "Environment name (dev, staging, prod)."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type. Only free-tier eligible t3.micro is allowed."
  type        = string
  default     = "t3.micro"

  validation {
    condition     = var.instance_type == "t3.micro"
    error_message = "Zero-cost rule: only t3.micro is allowed (plan.md section 9.1)."
  }
}

variable "min_size" {
  description = "ASG minimum size."
  type        = number
  default     = 1
}

variable "desired_capacity" {
  description = "ASG desired capacity."
  type        = number
  default     = 1
}

variable "max_size" {
  description = "ASG maximum size (capped at 3 to protect the 750 free instance-hours)."
  type        = number
  default     = 2

  validation {
    condition     = var.max_size >= 1 && var.max_size <= 3
    error_message = "max_size must be between 1 and 3."
  }
}

variable "subnet_ids" {
  description = "Subnets for the ASG."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups for the instances."
  type        = list(string)
}

variable "artifacts_bucket_arn" {
  description = "ARN of the deploy artifacts bucket (instances read revisions from it)."
  type        = string
}

variable "enable_scaling_policies" {
  description = "Create target-tracking policies. Each creates 2 CloudWatch alarms (10 are free), so keep off in dev/staging unless testing."
  type        = bool
  default     = false
}

variable "cpu_target" {
  description = "Target average CPU utilisation (%)."
  type        = number
  default     = 50
}

variable "network_in_target" {
  description = "Target average NetworkIn per instance (bytes per period)."
  type        = number
  default     = 5000000
}

variable "health_check_type" {
  description = "EC2, or ELB when demo-mode ALB is enabled."
  type        = string
  default     = "EC2"

  validation {
    condition     = contains(["EC2", "ELB"], var.health_check_type)
    error_message = "health_check_type must be EC2 or ELB."
  }
}

variable "root_volume_gb" {
  description = "Root gp3 volume size (30 GB of EBS is free on the legacy tier)."
  type        = number
  default     = 8

  validation {
    condition     = var.root_volume_gb >= 8 && var.root_volume_gb <= 10
    error_message = "root_volume_gb must be 8-10 GB."
  }
}

variable "instance_tags" {
  description = "Tags for instances and volumes (default_tags do not reach launch-template tag specifications)."
  type        = map(string)
}

variable "node_exporter_version" {
  description = "prometheus/node_exporter release."
  type        = string
  default     = "1.9.1"
}

variable "nginx_exporter_version" {
  description = "nginx/nginx-prometheus-exporter release."
  type        = string
  default     = "1.4.2"
}

variable "deploy_engine" {
  description = "\"ssm\" or \"codedeploy\"; decides whether user data installs the CodeDeploy agent or pulls the last release from SSM."
  type        = string
  default     = "ssm"
}
