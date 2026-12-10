# Public-subnet-only VPC: no NAT gateway (~$33/month each) and no interface
# endpoints. Instances get a public IPv4 address for outbound access.
# Cost: VPC, subnets, IGW, route tables and security groups are free.

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)
}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "opsdeck-${var.env}" }
}

# Lock down the default security group (CKV2_AWS_12).
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "opsdeck-${var.env}-default-unused" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "opsdeck-${var.env}" }
}

resource "aws_subnet" "public" {
  for_each = { for i, az in local.azs : az => i }

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = cidrsubnet(var.cidr, 8, each.value)
  map_public_ip_on_launch = true #trivy:ignore:AVD-AWS-0164 public subnets by design (no NAT, zero cost)

  tags = {
    Name = "opsdeck-${var.env}-public-${each.key}"
    Tier = "public"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "opsdeck-${var.env}-public" }
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# Web instances: HTTP from anywhere, exporters from admin_cidr only, no SSH
# (use SSM Session Manager).
resource "aws_security_group" "web" {
  name_prefix = "opsdeck-${var.env}-web-"
  description = "OpsDeck web instances"
  vpc_id      = aws_vpc.this.id

  lifecycle {
    create_before_destroy = true
  }

  tags = { Name = "opsdeck-${var.env}-web" }
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.web.id
  description       = "HTTP from the internet"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0" #trivy:ignore:AVD-AWS-0107 public static site
}

resource "aws_vpc_security_group_ingress_rule" "exporters" {
  for_each = { node_exporter = 9100, nginx_exporter = 9113 }

  security_group_id = aws_security_group.web.id
  description       = "${each.key} from admin CIDR"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
  cidr_ipv4         = var.admin_cidr
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.web.id
  description       = "Outbound for package installs, SSM, CodeDeploy"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0" #trivy:ignore:AVD-AWS-0104 no NAT; instances need outbound HTTPS
}
