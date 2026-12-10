variable "aws_region" {
  description = "AWS region for all OpsDeck resources."
  type        = string
  default     = "ap-south-1"
}

variable "owner" {
  description = "Owner tag value."
  type        = string
  default     = "anissa"
}

variable "github_repository" {
  description = "GitHub repository allowed to assume the CI roles, as owner/name."
  type        = string
  default     = "Anissa-Fernandes004/AWS-Devops-Project"
}

variable "github_oidc_sub_prefix" {
  description = "OIDC sub prefix GitHub issues for the repo. Read it with: gh api repos/<owner>/<repo>/actions/oidc/customization/sub (sub_claim_prefix). null = legacy repo:<owner>/<name>."
  type        = string
  default     = "repo:Anissa-Fernandes004@116260770/AWS-Devops-Project@1490014161"
}

variable "name_suffix" {
  description = "Short random-ish suffix that makes S3 bucket names globally unique (lowercase letters/digits)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{4,12}$", var.name_suffix))
    error_message = "name_suffix must be 4-12 lowercase letters or digits."
  }
}

variable "budget_alert_email" {
  description = "Email that receives budget alerts."
  type        = string
}
