variable "aws_region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "name_suffix" {
  description = "Same suffix used in infra/bootstrap; makes bucket names globally unique."
  type        = string
}

variable "owner" {
  description = "Owner tag value."
  type        = string
  default     = "anissa"
}

variable "dashboard_origins" {
  description = "Origins allowed to call the OpsDeck API (GitHub Pages + local Vite)."
  type        = list(string)
  default     = ["https://anissa-fernandes004.github.io", "http://localhost:5173"]
}
