variable "api_source_dir" {
  description = "Path to dashboard/api (contains the opsdeck_api package)."
  type        = string
}

variable "allowed_origins" {
  description = "Browser origins allowed to call the API (GitHub Pages origin, local dev)."
  type        = list(string)
  default     = ["http://localhost:5173"]
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention for the Lambdas (short = free)."
  type        = number
  default     = 3
}
