# Shared, always-on, ~$0 resources: deploy artifacts bucket and the OpsDeck API.

locals {
  tags = {
    Project     = "opsdeck"
    Environment = "shared"
    ManagedBy   = "terraform"
    Owner       = var.owner
    TTL         = "never"
  }
}

module "artifacts" {
  source = "../../modules/artifacts"
  name   = "opsdeck-artifacts-${var.name_suffix}"
}

module "dashboard" {
  source          = "../../modules/dashboard"
  api_source_dir  = "${path.root}/../../../dashboard/api"
  allowed_origins = var.dashboard_origins
}
