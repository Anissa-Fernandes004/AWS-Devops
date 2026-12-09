output "api_url" {
  description = "OpsDeck API base URL (set as VITE_API_URL for the dashboard build)."
  value       = aws_lambda_function_url.api.function_url
}

output "releases_table" {
  description = "Release registry table name."
  value       = aws_dynamodb_table.releases.name
}

output "deploy_events_table" {
  description = "Deploy events table name."
  value       = aws_dynamodb_table.deploy_events.name
}
