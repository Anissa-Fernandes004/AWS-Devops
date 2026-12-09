output "app_name" {
  description = "CodeDeploy application name."
  value       = aws_codedeploy_app.this.name
}

output "deployment_group_name" {
  description = "CodeDeploy deployment group name."
  value       = aws_codedeploy_deployment_group.this.deployment_group_name
}

output "alarm_names" {
  description = "Rollback alarm names (empty when alarms are off)."
  value       = concat(aws_cloudwatch_metric_alarm.status_check[*].alarm_name, aws_cloudwatch_metric_alarm.cpu_high[*].alarm_name)
}
