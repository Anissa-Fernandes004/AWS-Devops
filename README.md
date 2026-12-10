# OpsDeck: a zero-cost AWS DevOps platform

OpsDeck takes a single-instance CodeDeploy demo and turns it into a Terraform-managed, three-environment platform on the AWS Free Tier.
It has health-gated deployments with automatic rollback, autoscaling, local monitoring, and a dashboard that shows topology,
deployments, scaling, releases and cost. The goal is a portfolio project that costs **$0**.

The full design, phases and trade-offs are in [plan.md](plan.md).

> **Deploy engine.** AWS Free plan accounts can't use CodeDeploy (it returns `SubscriptionRequiredException`), so deploys run through
> **SSM Run Command** by default (`deploy_engine = "ssm"`): `app/scripts/ssm_deploy.sh` runs the same `appspec.yml` hooks in order and
> restores the previous release if validation fails. On a paid-plan account, set `deploy_engine = "codedeploy"` to use CodeDeploy instead.

```mermaid
flowchart LR
  dev[git push] --> gha[GitHub Actions<br/>build once]
  gha -->|"&lt;sha&gt;.zip"| s3[(S3 artifacts)]
  gha -->|OIDC| cd[SSM Run Command<br/>or CodeDeploy]
  cd --> d[dev ASG]
  cd --> s[staging ASG]
  cd -->|after approval| p[prod ASG]
  p -. alarms / failed validation .-> cd
  ui[OpsDeck UI<br/>GitHub Pages] --> api[Lambda function URL<br/>read-only]
  api --> aws[(EC2 · ASG · DynamoDB · Free Tier API)]
  prom[Prometheus + Grafana<br/>on your laptop] --> p
```

## Repository layout

| Path | What it is |
|---|---|
| `app/` | The deployed site: `site/` (web root), `nginx/`, `scripts/` (deploy hooks, run by `ssm_deploy.sh` or CodeDeploy), `config/<env>.env`, `appspec.yml` |
| `infra/bootstrap` | One-time setup: Terraform state bucket, GitHub OIDC roles, zero-spend budgets |
| `infra/modules` | `network`, `compute`, `deploy`, `alb` (demo only), `artifacts`, `dashboard`, `guardrails` |
| `infra/envs/{shared,dev,staging,prod}` | One Terraform root per environment |
| `dashboard/web` | OpsDeck UI (React, Vite, TypeScript, Tailwind) |
| `dashboard/api` | Read-only API Lambda (Python 3.12) |
| `observability/` | Prometheus, Alertmanager and Grafana for `docker compose` |
| `.github/workflows` | CI, deploy, rollback, Terraform, nightly janitor, GitHub Pages |
| `docs/runbooks` | How to deploy, roll back, scale, and what to do about a charge |

## How it stays at $0

- One always-on `t3.micro` (prod). Dev and staging are created on demand and destroyed every night by `janitor.yml`.
- No NAT gateway, no load balancer (except a one-hour `enable_alb` demo), no Secrets Manager, no customer-managed KMS keys, no Elastic IPs.
- GitHub Actions replaces CodePipeline/CodeBuild. A Lambda function URL replaces API Gateway. GitHub Pages hosts the UI.
- Prometheus and Grafana run on your laptop, not on a second instance.
- Zero-spend and $1 budgets email on the first cent. The Terraform apply role cannot create NAT gateways, EIPs, RDS, Secrets Manager secrets, KMS keys or any instance type except `t3.micro`.
- Secrets are SSM Parameter Store SecureStrings (standard tier is free), never files in the repo.

The only ongoing line items are the prod instance (~$8/month), its public IPv4 address (~$3.65/month) and 8 GB of gp3, which are covered by the legacy 12-month free tier or by the new free plan's credits.

## Getting started

Nothing here needs the AWS CLI. Terraform reads credentials from the environment.

1. **Look at it first.** `cd dashboard/web && npm install && npm run dev` opens the dashboard with sample data.
2. **Bootstrap once** (needs an AWS account and an access key for an admin user, set as `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`):
   ```bash
   cd infra/bootstrap
   cp terraform.tfvars.example terraform.tfvars   # set name_suffix and your email
   terraform init && terraform apply
   ```
   Confirm the budget subscription email that AWS sends.
3. **Configure GitHub** (Settings, then Secrets and variables, then Actions):
   variables `AWS_READY=true`, `AWS_REGION`, `NAME_SUFFIX`, `TF_STATE_BUCKET`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `AWS_DEPLOY_ROLE_ARN`, `ARTIFACTS_BUCKET`, `OPSDECK_API_URL`;
   secret `ADMIN_CIDR` (your IP as `x.x.x.x/32`).
   Environments: `dev`, `staging`, `production` (required reviewer), `infra-dev`, `infra-staging`, `infra-prod` (required reviewer), `janitor`.
   Set `name_suffix` in each `infra/envs/*/terraform.tfvars`.
4. **Create infrastructure** with the Terraform workflow: `shared`, then `prod` (and `dev`/`staging` when you need them).
5. **Deploy** by pushing to `main`. The deploy workflow builds once and promotes dev, then staging, then prod after approval.
6. **Record a snapshot** during a live demo with `OPSDECK_API_URL=... npm run snapshot` in `dashboard/web`, and commit it, so the Pages site keeps working after AWS is torn down.

## Credits

Based on [AWS-DevOps_Real-Time_Deployment](https://github.com/NotHarshhaa/AWS-DevOps_Real-Time_Deployment) by NotHarshhaa (MIT). See [LICENSE](LICENSE).
