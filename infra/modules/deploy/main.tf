# Deploy plumbing for one environment.
#   engine = "ssm":        no AWS resources needed beyond the instance role's SSM
#                          access; .github/workflows/_deploy.yml drives deploys
#                          with SSM Run Command. Works on AWS Free plan accounts.
#   engine = "codedeploy": CodeDeploy application + deployment group on the ASG,
#                          with auto-rollback. Needs a paid-plan account.
# Cost: both are free. Up to 2 CloudWatch alarms (10 are free).

data "aws_partition" "current" {}

locals {
  name          = "opsdeck-${var.env}"
  codedeploy_on = var.engine == "codedeploy" ? 1 : 0
}

data "aws_iam_policy_document" "assume_codedeploy" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codedeploy.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "codedeploy" {
  count = local.codedeploy_on

  name               = "${local.name}-codedeploy"
  assume_role_policy = data.aws_iam_policy_document.assume_codedeploy.json
}

resource "aws_iam_role_policy_attachment" "codedeploy" {
  count = local.codedeploy_on

  role       = aws_iam_role.codedeploy[0].name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSCodeDeployRole"
}

resource "aws_codedeploy_app" "this" {
  count = local.codedeploy_on

  name             = local.name
  compute_platform = "Server"
}

resource "aws_cloudwatch_metric_alarm" "status_check" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name}-status-check-failed"
  alarm_description   = "Any instance in the ASG fails EC2 status checks"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  count = var.enable_alarms ? 1 : 0

  alarm_name          = "${local.name}-cpu-above-90"
  alarm_description   = "ASG average CPU above 90% for 5 minutes"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = 90
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_codedeploy_deployment_group" "this" {
  count = local.codedeploy_on

  app_name               = aws_codedeploy_app.this[0].name
  deployment_group_name  = local.name
  service_role_arn       = aws_iam_role.codedeploy[0].arn
  deployment_config_name = var.deployment_config_name
  autoscaling_groups     = [var.asg_name]

  deployment_style {
    deployment_type   = "IN_PLACE"
    deployment_option = var.target_group_name == null ? "WITHOUT_TRAFFIC_CONTROL" : "WITH_TRAFFIC_CONTROL"
  }

  dynamic "load_balancer_info" {
    for_each = var.target_group_name == null ? [] : [var.target_group_name]
    content {
      target_group_info {
        name = load_balancer_info.value
      }
    }
  }

  auto_rollback_configuration {
    enabled = true
    events  = var.enable_alarms ? ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"] : ["DEPLOYMENT_FAILURE"]
  }

  dynamic "alarm_configuration" {
    for_each = var.enable_alarms ? [1] : []
    content {
      enabled = true
      alarms  = [aws_cloudwatch_metric_alarm.status_check[0].alarm_name, aws_cloudwatch_metric_alarm.cpu_high[0].alarm_name]
    }
  }

  # Scale-out instances receive the last successful revision automatically.
  outdated_instances_strategy = "UPDATE"
}
