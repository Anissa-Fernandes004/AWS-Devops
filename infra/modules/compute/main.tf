# Launch template + ASG for the OpsDeck web tier.
# Cost: t3.micro is free-tier eligible (750 h/month on the legacy tier, credits
# on the free plan); 8 GB gp3 is within the 30 GB EBS allowance; the public
# IPv4 address costs $0.005/h outside free-tier IPv4 hours. Detailed
# monitoring and EBS optimisation are off.

data "aws_region" "current" {}
data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  name = "opsdeck-${var.env}"
}

# ---------- Instance role: SSM Session Manager + CodeDeploy agent + own config ----------

data "aws_iam_policy_document" "assume_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name               = "${local.name}-instance"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "instance" {
  statement {
    sid       = "ReadDeployRevisions"
    actions   = ["s3:GetObject", "s3:GetObjectVersion"]
    resources = ["${var.artifacts_bucket_arn}/*"]
  }

  statement {
    sid       = "ListDeployRevisions"
    actions   = ["s3:ListBucket"]
    resources = [var.artifacts_bucket_arn]
  }

  statement {
    sid     = "ReadOwnEnvConfig"
    actions = ["ssm:GetParametersByPath", "ssm:GetParameters", "ssm:GetParameter"]
    resources = [
      "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/opsdeck/${var.env}/app",
      "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/opsdeck/${var.env}/app/*",
    ]
  }
}

resource "aws_iam_role_policy" "instance" {
  name   = "opsdeck-instance"
  role   = aws_iam_role.instance.id
  policy = data.aws_iam_policy_document.instance.json
}

resource "aws_iam_instance_profile" "this" {
  name = "${local.name}-instance"
  role = aws_iam_role.instance.name
}

# ---------- Launch template ----------

resource "aws_launch_template" "this" {
  name_prefix   = "${local.name}-"
  image_id      = data.aws_ssm_parameter.al2023.insecure_value
  instance_type = var.instance_type
  ebs_optimized = false

  iam_instance_profile {
    arn = aws_iam_instance_profile.this.arn
  }

  vpc_security_group_ids = var.security_group_ids

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled" # load_environment_config.sh reads the Environment tag
  }

  monitoring {
    enabled = false # detailed monitoring costs money; basic 5-minute metrics are free
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.root_volume_gb
      volume_type           = "gp3"
      encrypted             = true # AWS-managed aws/ebs key, no KMS charge
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    region                 = data.aws_region.current.region
    env                    = var.env
    node_exporter_version  = var.node_exporter_version
    nginx_exporter_version = var.nginx_exporter_version
    deploy_engine          = var.deploy_engine
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = merge(var.instance_tags, { Name = local.name })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(var.instance_tags, { Name = local.name })
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ---------- Auto Scaling group ----------

resource "aws_autoscaling_group" "this" {
  name                      = local.name
  min_size                  = var.min_size
  desired_capacity          = var.desired_capacity
  max_size                  = var.max_size
  vpc_zone_identifier       = var.subnet_ids
  health_check_type         = var.health_check_type
  health_check_grace_period = 300
  default_instance_warmup   = 120

  # ASG group metrics are free at 1-minute granularity; OpsDeck charts them.
  enabled_metrics = [
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupMinSize",
    "GroupMaxSize",
    "GroupTotalInstances",
  ]

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 0 # single instance: allow replace-in-place
    }
  }

  dynamic "tag" {
    for_each = merge(var.instance_tags, { Name = local.name })
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = false # instances are tagged by the launch template
    }
  }

  lifecycle {
    ignore_changes = [desired_capacity] # owned by scaling policies at runtime
  }
}

resource "aws_autoscaling_policy" "cpu" {
  count = var.enable_scaling_policies ? 1 : 0

  name                   = "${local.name}-cpu"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.cpu_target
  }
}

resource "aws_autoscaling_policy" "network_in" {
  count = var.enable_scaling_policies ? 1 : 0

  name                   = "${local.name}-network-in"
  autoscaling_group_name = aws_autoscaling_group.this.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageNetworkIn"
    }
    target_value = var.network_in_target
  }
}
