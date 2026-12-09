terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # Partial config: pass bucket and region at init time so no account-specific
  # names are committed:
  #   terraform init -backend-config="bucket=$TF_STATE_BUCKET" -backend-config="region=ap-south-1"
  backend "s3" {
    key          = "opsdeck/shared/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.tags
  }
}
