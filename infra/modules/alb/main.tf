# DEMO MODE ONLY. An ALB is NOT free-tier friendly on the free plan budget:
# about $0.0225/h + LCU (~$16+/month if left on). The env roots create this
# module with count = var.enable_alb ? 1 : 0 and enable_alb defaults to false.
# Turn it on for a 1-2 hour recording, then turn it off again.

variable "env" {
  description = "Environment name."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "subnet_ids" {
  description = "Public subnets (at least 2 AZs)."
  type        = list(string)
}

variable "asg_name" {
  description = "ASG to attach to the target group."
  type        = string
}

variable "instance_security_group_id" {
  description = "Instance SG (already allows 80 from anywhere)."
  type        = string
}

locals {
  name = "opsdeck-${var.env}"
}

resource "aws_security_group" "alb" {
  name_prefix = "${local.name}-alb-"
  description = "OpsDeck demo ALB"
  vpc_id      = var.vpc_id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0" #trivy:ignore:AVD-AWS-0107 public demo endpoint
}

resource "aws_vpc_security_group_egress_rule" "to_instances" {
  security_group_id            = aws_security_group.alb.id
  description                  = "HTTP to instances"
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  referenced_security_group_id = var.instance_security_group_id
}

#trivy:ignore:AVD-AWS-0053 public by design
#trivy:ignore:AVD-AWS-0054 no domain/certificate in a zero-cost project
resource "aws_lb" "this" {
  name                       = local.name
  load_balancer_type         = "application"
  internal                   = false
  security_groups            = [aws_security_group.alb.id]
  subnets                    = var.subnet_ids
  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "this" {
  name     = local.name
  port     = 80
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    path                = "/healthz"
    matcher             = "200"
    interval            = 15
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP" #trivy:ignore:AVD-AWS-0054

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_autoscaling_attachment" "this" {
  autoscaling_group_name = var.asg_name
  lb_target_group_arn    = aws_lb_target_group.this.arn
}

output "dns_name" {
  description = "ALB DNS name."
  value       = aws_lb.this.dns_name
}

output "target_group_name" {
  description = "Target group name (for CodeDeploy traffic control)."
  value       = aws_lb_target_group.this.name
}
