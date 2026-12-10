# One-time bootstrap (apply locally, once). Everything here is free:
# - S3 state bucket (a few KB of state), versioned, SSE-S3, TLS-only, private
# - GitHub Actions OIDC provider + 3 IAM roles (IAM is free)
# - Zero-spend and $1 monthly budgets (budgets without actions are free)

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  partition    = data.aws_partition.current.partition
  state_bucket = "opsdeck-tfstate-${var.name_suffix}"
  # GitHub now issues immutable OIDC subjects ("repo:owner@<id>/name@<id>:...")
  # for this repo; fall back to the legacy "repo:owner/name" form if unset.
  repo_sub = var.github_oidc_sub_prefix != null ? var.github_oidc_sub_prefix : "repo:${var.github_repository}"
}

# ---------------- Remote state bucket ----------------

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

#trivy:ignore:AVD-AWS-0132 SSE-S3 on purpose: a customer-managed KMS key costs $1/month (zero-cost rule 2)
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "trim-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days           = 30
      newer_noncurrent_versions = 20
    }
  }
}

data "aws_iam_policy_document" "state_tls_only" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket     = aws_s3_bucket.state.id
  policy     = data.aws_iam_policy_document.state_tls_only.json
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---------------- GitHub Actions OIDC ----------------

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "gha_assume" {
  for_each = {
    # Read-only plans on any branch or pull request.
    plan = ["${local.repo_sub}:pull_request", "${local.repo_sub}:ref:refs/heads/*"]
    # Applies only from GitHub Environments named infra-<env> (prod needs a reviewer).
    apply = ["${local.repo_sub}:environment:infra-dev", "${local.repo_sub}:environment:infra-staging", "${local.repo_sub}:environment:infra-prod", "${local.repo_sub}:environment:janitor"]
    # Deploys only from the app deploy environments.
    deploy = ["${local.repo_sub}:environment:dev", "${local.repo_sub}:environment:staging", "${local.repo_sub}:environment:production"]
  }

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
  }
}

resource "aws_iam_role" "gha" {
  for_each = data.aws_iam_policy_document.gha_assume

  name                 = "opsdeck-gha-${each.key}"
  assume_role_policy   = each.value.json
  max_session_duration = 3600
}

# plan: read everything + use the state lockfile.
resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.gha["plan"].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "state_rw" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/opsdeck/*"]
  }
}

resource "aws_iam_role_policy" "state_rw" {
  for_each = toset(["plan", "apply"])

  name   = "opsdeck-tfstate"
  role   = aws_iam_role.gha[each.key].id
  policy = data.aws_iam_policy_document.state_rw.json
}

# apply: only the services OpsDeck uses; IAM limited to opsdeck-* names.
data "aws_iam_policy_document" "apply" {
  statement {
    sid = "OpsDeckServices"
    actions = [
      "ec2:*",
      "autoscaling:*",
      "elasticloadbalancing:*",
      "codedeploy:*",
      "cloudwatch:*",
      "logs:*",
      "lambda:*",
      "dynamodb:*",
      "events:*",
      "scheduler:*",
      "cognito-idp:*",
      "ssm:*",
      "budgets:*",
      "tag:GetResources",
    ]
    resources = ["*"]
  }

  # S3 limited to opsdeck-* buckets (state, artifacts) instead of s3:*.
  statement {
    sid = "OpsDeckBucketsOnly"
    actions = [
      "s3:CreateBucket",
      "s3:DeleteBucket",
      "s3:DeleteBucketPolicy",
      "s3:DeleteObject",
      "s3:DeleteObjectVersion",
      "s3:Get*",
      "s3:List*",
      "s3:Put*",
    ]
    resources = [
      "arn:${local.partition}:s3:::opsdeck-*",
      "arn:${local.partition}:s3:::opsdeck-*/*",
    ]
  }

  statement {
    sid       = "S3ListAllBuckets"
    actions   = ["s3:ListAllMyBuckets"]
    resources = ["*"]
  }

  statement {
    sid     = "OpsDeckIamOnly"
    actions = ["iam:*"]
    resources = [
      "arn:${local.partition}:iam::${local.account_id}:role/opsdeck-*",
      "arn:${local.partition}:iam::${local.account_id}:instance-profile/opsdeck-*",
      "arn:${local.partition}:iam::${local.account_id}:policy/opsdeck-*",
    ]
  }

  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["*"]
  }

  statement {
    sid       = "PassOnlyOpsDeckRoles"
    actions   = ["iam:PassRole"]
    resources = ["arn:${local.partition}:iam::${local.account_id}:role/opsdeck-*"]
  }

  statement {
    sid       = "NeverCreateCostlyThings"
    effect    = "Deny"
    actions   = ["ec2:CreateNatGateway", "ec2:AllocateAddress", "ec2:CreateVpcEndpoint", "rds:*", "secretsmanager:CreateSecret", "kms:CreateKey"]
    resources = ["*"]
  }

  statement {
    sid       = "OnlyT3Micro"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = ["arn:${local.partition}:ec2:*:*:instance/*"]
    condition {
      test     = "StringNotEquals"
      variable = "ec2:InstanceType"
      values   = ["t3.micro"]
    }
  }
}

resource "aws_iam_role_policy" "apply" {
  name   = "opsdeck-apply"
  role   = aws_iam_role.gha["apply"].id
  policy = data.aws_iam_policy_document.apply.json
}

# deploy: upload revisions, start/monitor CodeDeploy or SSM deploys, write the release registry.
data "aws_iam_policy_document" "deploy" {
  statement {
    actions   = ["s3:PutObject", "s3:GetObject", "s3:GetObjectVersion", "s3:ListBucket"]
    resources = ["arn:${local.partition}:s3:::opsdeck-artifacts-${var.name_suffix}", "arn:${local.partition}:s3:::opsdeck-artifacts-${var.name_suffix}/*"]
  }
  statement {
    actions = [
      "codedeploy:CreateDeployment",
      "codedeploy:GetDeployment",
      "codedeploy:GetDeploymentConfig",
      "codedeploy:GetApplicationRevision",
      "codedeploy:RegisterApplicationRevision",
      "codedeploy:ListDeployments",
      "codedeploy:ListDeploymentInstances",
      "codedeploy:GetDeploymentInstance",
    ]
    resources = ["*"]
  }

  # SSM Run Command deploys (used on Free plan accounts, where CodeDeploy is
  # unavailable): only the stock AWS-RunShellScript document, only on
  # instances tagged Project=opsdeck.
  statement {
    sid       = "SsmRunShellScriptDocument"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:${local.partition}:ssm:${var.aws_region}::document/AWS-RunShellScript"]
  }
  statement {
    sid       = "SsmSendToOpsDeckInstances"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:${local.partition}:ec2:${var.aws_region}:${local.account_id}:instance/*"]
    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Project"
      values   = ["opsdeck"]
    }
  }
  # Record the last good release so scale-out instances can install it at boot.
  statement {
    sid       = "SsmRecordRelease"
    actions   = ["ssm:PutParameter"]
    resources = ["arn:${local.partition}:ssm:${var.aws_region}:${local.account_id}:parameter/opsdeck/*/app/release"]
  }
  statement {
    sid = "SsmAndEc2Read"
    actions = [
      "ssm:ListCommands",
      "ssm:ListCommandInvocations",
      "ssm:GetCommandInvocation",
      "ec2:DescribeInstances",
    ]
    resources = ["*"]
  }

  statement {
    actions   = ["dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:GetItem", "dynamodb:Query"]
    resources = ["arn:${local.partition}:dynamodb:${var.aws_region}:${local.account_id}:table/opsdeck-*"]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "opsdeck-deploy"
  role   = aws_iam_role.gha["deploy"].id
  policy = data.aws_iam_policy_document.deploy.json
}

# ---------------- Cost guardrails ----------------

module "guardrails" {
  source      = "../modules/guardrails"
  alert_email = var.budget_alert_email
}
