output "asg_name" {
  description = "Auto Scaling group name."
  value       = module.compute.asg_name
}

output "codedeploy_app" {
  description = "CodeDeploy application name."
  value       = module.deploy.app_name
}

output "codedeploy_group" {
  description = "CodeDeploy deployment group name."
  value       = module.deploy.deployment_group_name
}

output "alb_dns_name" {
  description = "ALB DNS name in demo mode, else null."
  value       = var.enable_alb ? module.alb[0].dns_name : null
}

output "running_cost_note" {
  description = "Reminder printed after apply (plan.md zero-cost rule 5)."
  value       = "${local.env}: ${var.desired_capacity}x t3.micro (~$0.0112/h each) + public IPv4 ($0.005/h each)${var.enable_alb ? " + ALB (~$0.03/h)" : ""}. TTL=${var.ttl}. Run make down ENV=${local.env} when done (except prod)."
}

output "deploy_engine" {
  description = "How releases reach the instances."
  value       = module.deploy.engine
}
