output "artifacts_bucket" {
  description = "Set as the GitHub Actions variable ARTIFACTS_BUCKET."
  value       = module.artifacts.bucket_name
}

output "api_url" {
  description = "Set as the GitHub Actions variable OPSDECK_API_URL (used by the Pages build)."
  value       = module.dashboard.api_url
}

output "releases_table" {
  description = "Release registry table."
  value       = module.dashboard.releases_table
}
