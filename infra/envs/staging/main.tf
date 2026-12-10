locals {
  env = basename(abspath(path.root))
  tags = {
    Project     = "opsdeck"
    Environment = local.env
    ManagedBy   = "terraform"
    Owner       = var.owner
    TTL         = var.ttl
  }
}

data "aws_s3_bucket" "artifacts" {
  bucket = "opsdeck-artifacts-${var.name_suffix}"
}

module "network" {
  source     = "../../modules/network"
  env        = local.env
  cidr       = var.cidr
  az_count   = 2
  admin_cidr = var.admin_cidr
}

module "compute" {
  source                  = "../../modules/compute"
  env                     = local.env
  instance_type           = "t3.micro"
  min_size                = var.min_size
  desired_capacity        = var.desired_capacity
  max_size                = var.max_size
  subnet_ids              = module.network.public_subnet_ids
  security_group_ids      = [module.network.web_security_group_id]
  artifacts_bucket_arn    = data.aws_s3_bucket.artifacts.arn
  enable_scaling_policies = var.enable_scaling_policies
  health_check_type       = var.enable_alb ? "ELB" : "EC2"
  instance_tags           = local.tags
  deploy_engine           = var.deploy_engine
}

module "alb" {
  source                     = "../../modules/alb"
  count                      = var.enable_alb ? 1 : 0
  env                        = local.env
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.public_subnet_ids
  asg_name                   = module.compute.asg_name
  instance_security_group_id = module.network.web_security_group_id
}

module "deploy" {
  source                 = "../../modules/deploy"
  env                    = local.env
  engine                 = var.deploy_engine
  asg_name               = module.compute.asg_name
  deployment_config_name = var.deployment_config_name
  enable_alarms          = var.enable_rollback_alarms
  target_group_name      = var.enable_alb ? module.alb[0].target_group_name : null
}
