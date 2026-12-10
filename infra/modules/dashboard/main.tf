# OpsDeck API: Lambda function URL (no API Gateway), DynamoDB, EventBridge.
# Cost, all within always-free limits:
# - Lambda: 1M requests + 400k GB-s per month free; 256 MB, 10 s timeout.
# - Function URL: no charge beyond Lambda.
# - DynamoDB: 2 tables x 1 RCU/1 WCU provisioned (25 RCU/WCU always free).
# - EventBridge: AWS service events on the default bus are free.
# - CloudWatch Logs: 3-day retention, tiny volume.
# The function URL is public and READ-ONLY; it exposes no write actions.

data "aws_region" "current" {}
data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  name   = "opsdeck"
  ddb_rw = 1
}

# ---------------- DynamoDB ----------------

resource "aws_dynamodb_table" "releases" {
  name           = "${local.name}-releases"
  billing_mode   = "PROVISIONED"
  read_capacity  = local.ddb_rw
  write_capacity = local.ddb_rw
  hash_key       = "sha"

  attribute {
    name = "sha"
    type = "S"
  }

  server_side_encryption {
    enabled = true # AWS-owned key: free
  }

  point_in_time_recovery {
    enabled = false # PITR is billed per GB-month
  }
}

resource "aws_dynamodb_table" "deploy_events" {
  name           = "${local.name}-deploy-events"
  billing_mode   = "PROVISIONED"
  read_capacity  = local.ddb_rw
  write_capacity = local.ddb_rw
  hash_key       = "env"
  range_key      = "ts"

  attribute {
    name = "env"
    type = "S"
  }

  attribute {
    name = "ts"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  server_side_encryption {
    enabled = true
  }
}

# ---------------- Lambda packaging ----------------

# The handler is opsdeck_api.app.handler, so the package directory must be
# at the root of the zip (app.py uses relative imports).
data "archive_file" "api" {
  type        = "zip"
  output_path = "${path.root}/.build/opsdeck_api.zip"

  dynamic "source" {
    for_each = fileset("${var.api_source_dir}/opsdeck_api", "*.py")
    content {
      content  = file("${var.api_source_dir}/opsdeck_api/${source.value}")
      filename = "opsdeck_api/${source.value}"
    }
  }
}

# ---------------- IAM ----------------

data "aws_iam_policy_document" "assume_lambda" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "api" {
  name               = "${local.name}-api"
  assume_role_policy = data.aws_iam_policy_document.assume_lambda.json
}

resource "aws_iam_role" "ingest" {
  name               = "${local.name}-ingest"
  assume_role_policy = data.aws_iam_policy_document.assume_lambda.json
}

data "aws_iam_policy_document" "logs" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/${local.name}-*:*"]
  }
}

data "aws_iam_policy_document" "api" {
  source_policy_documents = [data.aws_iam_policy_document.logs.json]

  statement {
    sid = "ReadOnlyDiscovery"
    actions = [
      "ec2:DescribeVpcs",
      "ec2:DescribeSubnets",
      "ec2:DescribeInstances",
      "ec2:DescribeInternetGateways",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeRouteTables",
      "autoscaling:DescribeAutoScalingGroups",
      "autoscaling:DescribeScalingActivities",
      "elasticloadbalancing:DescribeLoadBalancers",
      "elasticloadbalancing:DescribeTargetHealth",
      "cloudwatch:GetMetricData",
      "codedeploy:ListDeployments",
      "codedeploy:BatchGetDeployments",
      "codedeploy:ListDeploymentInstances",
      "codedeploy:BatchGetDeploymentTargets",
      "pricing:GetProducts",
      "freetier:GetFreeTierUsage",
      "tag:GetResources",
    ]
    resources = ["*"] # describe/list APIs do not support resource-level permissions
  }

  statement {
    sid       = "ReadTables"
    actions   = ["dynamodb:Scan", "dynamodb:Query", "dynamodb:GetItem"]
    resources = [aws_dynamodb_table.releases.arn, aws_dynamodb_table.deploy_events.arn]
  }
}

resource "aws_iam_role_policy" "api" {
  name   = "${local.name}-api"
  role   = aws_iam_role.api.id
  policy = data.aws_iam_policy_document.api.json
}

data "aws_iam_policy_document" "ingest" {
  source_policy_documents = [data.aws_iam_policy_document.logs.json]

  statement {
    actions   = ["dynamodb:PutItem"]
    resources = [aws_dynamodb_table.deploy_events.arn]
  }
}

resource "aws_iam_role_policy" "ingest" {
  name   = "${local.name}-ingest"
  role   = aws_iam_role.ingest.id
  policy = data.aws_iam_policy_document.ingest.json
}

# ---------------- Functions ----------------

resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/lambda/${local.name}-api"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_log_group" "ingest" {
  name              = "/aws/lambda/${local.name}-ingest"
  retention_in_days = var.log_retention_days
}

#trivy:ignore:AVD-AWS-0066 X-Ray tracing is billed beyond the free tier; off by choice
resource "aws_lambda_function" "api" {
  function_name    = "${local.name}-api"
  role             = aws_iam_role.api.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "opsdeck_api.app.handler"
  filename         = data.archive_file.api.output_path
  source_code_hash = data.archive_file.api.output_base64sha256
  memory_size      = 256
  timeout          = 10

  environment {
    variables = {
      PROJECT_TAG    = "opsdeck"
      RELEASES_TABLE = aws_dynamodb_table.releases.name
      EVENTS_TABLE   = aws_dynamodb_table.deploy_events.name
    }
  }

  depends_on = [aws_cloudwatch_log_group.api]
}

resource "aws_lambda_function_url" "api" {
  function_name      = aws_lambda_function.api.function_name
  authorization_type = "NONE" # read-only, no secrets in responses

  cors {
    allow_origins = var.allowed_origins
    allow_methods = ["GET"]
    allow_headers = ["content-type"]
    max_age       = 3600
  }
}

# A public (NONE) function URL needs both statements, or it returns 403.
# See https://docs.aws.amazon.com/lambda/latest/dg/urls-auth.html
resource "aws_lambda_permission" "url_public" {
  statement_id           = "FunctionURLAllowPublicAccess"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.api.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

resource "aws_lambda_permission" "url_invoke" {
  statement_id             = "FunctionURLInvokeAllowPublicAccess"
  action                   = "lambda:InvokeFunction"
  function_name            = aws_lambda_function.api.function_name
  principal                = "*"
  invoked_via_function_url = true
}

#trivy:ignore:AVD-AWS-0066
resource "aws_lambda_function" "ingest" {
  function_name    = "${local.name}-ingest"
  role             = aws_iam_role.ingest.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "opsdeck_api.ingest.handler"
  filename         = data.archive_file.api.output_path
  source_code_hash = data.archive_file.api.output_base64sha256
  memory_size      = 128
  timeout          = 10

  environment {
    variables = {
      EVENTS_TABLE = aws_dynamodb_table.deploy_events.name
    }
  }

  depends_on = [aws_cloudwatch_log_group.ingest]
}

# ---------------- Events ----------------

resource "aws_cloudwatch_event_rule" "codedeploy" {
  name        = "${local.name}-codedeploy-state"
  description = "OpsDeck CodeDeploy deployment state changes"
  event_pattern = jsonencode({
    source        = ["aws.codedeploy"]
    "detail-type" = ["CodeDeploy Deployment State-change Notification"]
    detail = {
      application = [{ prefix = "opsdeck-" }]
    }
  })
}

resource "aws_cloudwatch_event_target" "ingest" {
  rule = aws_cloudwatch_event_rule.codedeploy.name
  arn  = aws_lambda_function.ingest.arn
}

resource "aws_lambda_permission" "events" {
  statement_id  = "AllowEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ingest.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.codedeploy.arn
}
