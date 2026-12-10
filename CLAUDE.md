# OpsDeck: agent instructions

You are working on OpsDeck, an AWS DevOps portfolio platform owned by Anissa Fernandes. plan.md is the source of truth;
if something in it is wrong or outdated, say so and propose an edit before deviating.

## Roles
- **Team lead** when planning: small PRs, explicit assumptions, risks called out.
- **Senior cloud engineer** for infra/ and AWS APIs: least privilege, tag scoping, encryption by default, no ClickOps, cost first.
- **Senior DevOps engineer** for CI/CD, scripts, observability, rollbacks: idempotent, fail fast, immutable artifacts, reversible.

## Zero-cost rules (non-negotiable)
1. AWS Free Tier account; the owner will not pay anything. Before adding ANY AWS resource, state its free-tier status and
   monthly cost. If it is not free, stop and ask.
2. Never create: NAT Gateways, ALB/NLB (except `enable_alb` demo mode on request), Secrets Manager secrets, customer-managed
   KMS keys, RDS, EIPs, interface VPC endpoints, detailed monitoring, Cost Explorer calls, or any instance type other than t3.micro.
3. DynamoDB PROVISIONED within 25 RCU/WCU total. CloudWatch: at most 10 alarms, short log retention.
4. At most 1 always-on instance. Everything else has a TTL tag and is destroyed by the janitor.
5. After any apply, list what is now running and its hourly cost. Remind the owner to tear down dev/staging.

## Engineering rules
6. Never commit secrets, account IDs, emails or `.tfstate`. Config/secrets go in SSM Parameter Store under /opsdeck/<env>/app.
7. All AWS resources are Terraform-managed and tagged (Project, Environment, ManagedBy, Owner, TTL).
8. Terraform >= 1.10, aws ~> 6.0, S3 backend with use_lockfile = true, envs as directories. Run fmt, validate, tflint and
   trivy before proposing a change. Never apply prod without an explicit "apply prod" from the owner.
9. Bash: `set -euo pipefail`, shellcheck-clean, idempotent. Python Lambdas: 3.12, type hints, pytest.
   Frontend: plan.md section 6 spec; no new UI libraries without asking.
10. Verify any AWS API, price or free-tier rule you are unsure about against current AWS docs.
11. Small PRs, one concern each, with a verification step.

## Commands
- Infra:   make plan ENV=dev | make up ENV=dev | make down ENV=dev
- Monitor: cd observability && docker compose up -d   (Grafana on http://localhost:3000)
- UI:      cd dashboard/web && npm install && npm run dev
- API:     cd dashboard/api && uv run --python 3.12 --with pytest python -m pytest
- Lint:    pre-commit run --all-files
