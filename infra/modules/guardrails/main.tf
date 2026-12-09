# Cost guardrails. Cost: AWS Budgets without actions are free.
# - zero-spend budget: alerts on the first cent of actual spend
# - monthly budget: alerts at 80% actual and 100% forecast

variable "alert_email" {
  description = "Email address for budget alerts."
  type        = string
}

variable "monthly_limit_usd" {
  description = "Monthly budget in USD."
  type        = string
  default     = "1"
}

resource "aws_budgets_budget" "zero_spend" {
  name         = "opsdeck-zero-spend"
  budget_type  = "COST"
  limit_amount = "0.01"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }
}

resource "aws_budgets_budget" "monthly" {
  name         = "opsdeck-monthly"
  budget_type  = "COST"
  limit_amount = var.monthly_limit_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}

output "budget_names" {
  description = "Budget names."
  value       = [aws_budgets_budget.zero_spend.name, aws_budgets_budget.monthly.name]
}
