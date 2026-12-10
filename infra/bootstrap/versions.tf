terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  # Bootstrap uses LOCAL state on purpose: it creates the remote state bucket.
  # Keep terraform.tfstate out of git (see .gitignore); back it up somewhere private.
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "opsdeck"
      Environment = "shared"
      ManagedBy   = "terraform"
      Owner       = var.owner
      TTL         = "never"
    }
  }
}
