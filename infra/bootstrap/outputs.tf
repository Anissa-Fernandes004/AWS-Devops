output "state_bucket" {
  description = "Set this as the GitHub Actions variable TF_STATE_BUCKET and pass it to terraform init -backend-config."
  value       = aws_s3_bucket.state.bucket
}

output "role_arns" {
  description = "Set these as GitHub Actions variables AWS_PLAN_ROLE_ARN, AWS_APPLY_ROLE_ARN, AWS_DEPLOY_ROLE_ARN."
  value       = { for k, r in aws_iam_role.gha : k => r.arn }
}
