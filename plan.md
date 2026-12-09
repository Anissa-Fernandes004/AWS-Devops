# OpsDeck — AWS DevOps Platform Upgrade: Plan & Execution Guide

> **Owner:** Smit · **Status:** Draft v1 (plan only, nothing implemented yet) · **Date:** 2026-12-09
> **Base:** this repo (`AWS-Devops`): CodePipeline → CodeBuild → CodeDeploy shipping a static Nginx site to EC2.
> **Target repo:** `AWS-Devops-Project` (currently empty). Seed it from this repo in Phase 0.

---

## 0. TL;DR

We turn a single-instance, ClickOps CodeDeploy demo into a Terraform-managed, three-environment platform. It has an Auto Scaling Group behind an ALB, Prometheus/Grafana observability, health-gated rollbacks, and **OpsDeck**, a web dashboard that shows topology, deployments, scaling, rollbacks and cost.

| # | Feature | How we deliver it (one line) |
|---|---|---|
| 1 | Infrastructure visualization | Dashboard API reads EC2/VPC/ELBv2 via tag-scoped describe calls → graph JSON → React Flow + ELK auto-layout |
| 2 | Deployment control centre | EventBridge captures CodePipeline/CodeBuild/CodeDeploy events → DynamoDB; logs streamed from CloudWatch Logs |
| 3 | Multi-environment | One Terraform root per env (`dev`, `staging`, `prod`), isolated state, SSM Parameter Store config, build-once-promote pipeline |
| 4 | Infrastructure as Code | Terraform ≥ 1.10, AWS provider `~> 6.0`, reusable modules, S3 backend with native lockfile, GitHub Actions via OIDC |
| 5 | Autoscaling | ASG target tracking on CPU **and** `ALBRequestCountPerTarget`; k6 / stress-ng demo; live scaling timeline |
| 6 | Observability | Prometheus + Alertmanager + Grafana on a monitoring EC2, EC2 service discovery, node/nginx exporters, dashboards as code |
| 7 | Rollback management | Immutable release registry + CodeDeploy redeploy of any prior revision, gated by CloudWatch alarms and auto-rollback |
| 8 | Cost analytics | Live run-rate from inventory × AWS Price List API, actuals/forecast from Cost Explorer (cached), Infracost on PRs, AWS Budgets |

---

## 1. Current state audit (what we start from)

Strengths: proper CodeDeploy lifecycle hooks, defensive Bash (`set -euo pipefail`, logging, retries), Nginx hardening, backup rotation.

Gaps and risks, fix them **before** building features:

| # | Finding | Severity | Fix (phase) |
|---|---|---|---|
| A1 | `environments/*.env` commit `DB_USER`/`DB_PASSWORD` in plaintext | **High** | Move to Secrets Manager (`/opsdeck/<env>/db`) and SSM Parameter Store, delete from repo, rotate anything real, add gitleaks pre-commit + CI (P0) |
| A2 | `appspec.yml` copies the **whole bundle** (scripts, env files, conf) into the web root `/var/www/html`. Nginx deny rules hide it today, but that is a single line of defense | Medium | Deploy site files to `/var/www/html`, everything else to `/opt/opsdeck/` (P0) |
| A3 | `appspec.yml` sets owner `www-data`, which doesn't exist on Amazon Linux 2023 (Nginx runs as `nginx` there) | Medium | Standardise on AL2023 AMI and use `nginx:nginx`, or create the group in `BeforeInstall` (P0) |
| A4 | `buildspec.yml` hardcodes `APP_ENV=production` | Medium | Build is env-agnostic; env comes from the deploy stage and SSM (P2) |
| A5 | Infra is created by hand: no IaC, no state, no reproducibility | High | Terraform (P1) |
| A6 | Single EC2 target with no LB or ASG, so any deploy means downtime and there is nothing to autoscale | High | ALB + ASG per env (P1) |
| A7 | "Rollback" is a local tarball on the same instance, which is lost with the instance | Medium | Release registry + CodeDeploy redeploy (P2) |
| A8 | README credits upstream author and references a missing `LICENSE` | Low | Add MIT `LICENSE` with upstream attribution kept (P0) |

---

## 2. Target architecture

```mermaid
flowchart TB
  subgraph GH[GitHub]
    R[AWS-Devops-Project repo]
    GA[GitHub Actions<br/>Terraform plan/apply · UI build]
  end

  subgraph AWS[AWS account · region var.aws_region]
    subgraph CICD[App delivery]
      CP[CodePipeline] --> CB[CodeBuild<br/>build once]
      CB --> ART[(S3 artifacts<br/>versioned)]
      CP --> CDd[CodeDeploy dev] --> CDs[CodeDeploy staging] --> APR{Manual approval} --> CDp[CodeDeploy prod]
    end

    subgraph ENV[Per environment: dev / staging / prod]
      ALB[ALB] --> TG[Target group] --> ASG[ASG: EC2 AL2023<br/>Nginx + node_exporter + nginx_exporter]
      CWA[CloudWatch alarms<br/>5xx · latency · unhealthy hosts]
    end

    subgraph SHARED[Shared stack]
      MON[Monitoring EC2<br/>Prometheus · Alertmanager · Grafana]
      EB[EventBridge rules] --> ING[Lambda: ingest] --> DDB[(DynamoDB<br/>deploy_events · releases · cost_cache)]
      APIGW[API Gateway HTTP API<br/>Cognito JWT] --> API[Lambda: OpsDeck API]
      CF[CloudFront] --> S3UI[(S3: OpsDeck UI)]
    end
  end

  R -->|CodeStar connection| CP
  GA -->|OIDC role| AWS
  CDd & CDs & CDp --> ASG
  MON -->|ec2_sd_configs| ASG
  CWA -->|stop + rollback| CDp
  API --> DDB
  API -->|describe / CE / pricing / logs| AWS
  User((Operator)) --> CF
  CF -->|/api/*| APIGW
```

### Key design decisions (and why)

1. **Build once, promote the same artifact.** One CodeBuild output (`<git-sha>.zip`) goes dev → staging → prod. Never rebuild per env, because that is how "works in staging" bugs ship.
2. **In-place rolling deploys with ALB deregistration (`HalfAtATime` in prod), not CodeDeploy blue/green.** Blue/green on EC2 *copies the ASG* outside Terraform, which causes permanent state drift. Rolling with LB deregistration gives zero downtime and keeps Terraform authoritative.
3. **CodeDeploy is attached to the ASG** (`autoscaling_groups = [...]`). Scale-out instances automatically receive the last successful revision, so autoscaling and deployments don't fight.
4. **Dashboard is serverless** (S3 + CloudFront + API GW + Lambda + DynamoDB). It costs close to $0 at idle, needs no servers to patch, and lives in a *shared* stack that reads all three envs by tag.
5. **Dashboard metric tiles come from CloudWatch `GetMetricData`. Deep dives go to Grafana.** API Lambdas stay out of the VPC (no NAT/endpoint cost). Only a tiny `prom-proxy` Lambda runs in the VPC to read Prometheus targets and alerts.
6. **Config in SSM, secrets in Secrets Manager**, fetched by the instance role at deploy time. `.env` files are removed from git.
7. **Single AWS account, three isolated envs** (separate state, tags, IAM conditions on `aws:ResourceTag/Environment`). In a real company, prod would be its own account under AWS Organizations; the module design keeps that migration to a provider/backend change.
8. **Access via SSM Session Manager**, so port 22 is never open. IMDSv2 required, EBS encrypted by default.

### Environment matrix

| Setting | dev | staging | prod |
|---|---|---|---|
| VPC CIDR | 10.10.0.0/16 | 10.20.0.0/16 | 10.30.0.0/16 |
| AZs | 2 | 2 | 2 (3 optional) |
| Instance type | t3.micro | t3.small | t3.small |
| ASG min/desired/max | 1/1/2 | 1/2/3 | 2/2/6 |
| Egress | NAT instance (fck-nat, t4g.nano) | single NAT GW | NAT GW per AZ (or single, budget mode) |
| Deploy config | AllAtOnce | HalfAtATime | HalfAtATime + alarms + bake time |
| Approval | auto | auto | manual (CodePipeline approval) |
| Rate limit (Nginx) | off | 20 r/s | 10 r/s |
| Log retention | 7 d | 14 d | 30 d |

---

## 3. Repository layout (target, in `AWS-Devops-Project`)

```
.
├── app/                         # The deployable web app (existing site moves here)
│   ├── site/index.html          #   → /var/www/html
│   ├── nginx/security.conf      #   → /etc/nginx/conf.d/
│   ├── scripts/*.sh             #   → /opt/opsdeck/scripts (CodeDeploy hooks)
│   ├── appspec.yml
│   └── buildspec.yml
├── infra/
│   ├── bootstrap/               # state bucket, GitHub OIDC provider + roles (apply once, local state)
│   ├── modules/
│   │   ├── network/             # VPC, subnets, IGW, NAT (gw|instance), flow logs
│   │   ├── alb/                 # ALB, listeners, TG, health check, access logs
│   │   ├── compute/             # launch template, ASG, scaling policies, instance role
│   │   ├── cicd/                # CodePipeline, CodeBuild, CodeDeploy app + groups, artifacts bucket
│   │   ├── alarms/              # CloudWatch alarms used by CodeDeploy + SNS
│   │   ├── observability/       # monitoring EC2, SGs, Prometheus/Grafana bootstrap
│   │   ├── dashboard/           # S3, CloudFront, API GW, Lambdas, DynamoDB, Cognito, EventBridge
│   │   └── cost/                # Budgets, cost allocation tags, CE cache schedule
│   └── envs/
│       ├── shared/              # pipeline, monitoring, dashboard (one per account)
│       ├── dev/
│       ├── staging/
│       └── prod/                # each: main.tf, variables.tf, terraform.tfvars, backend.tf, outputs.tf
├── observability/
│   ├── prometheus/prometheus.yml, rules/*.yml
│   ├── alertmanager/alertmanager.yml
│   ├── grafana/provisioning/{datasources,dashboards}/, dashboards/*.json
│   └── docker-compose.yml
├── dashboard/
│   ├── web/                     # React 19 + Vite + TS + Tailwind + shadcn/ui
│   └── api/                     # Python 3.12 Lambdas (Powertools), one router
├── loadtest/k6/*.js
├── .github/workflows/{terraform.yml,dashboard.yml,app-lint.yml}
├── docs/{runbooks/,adr/,demo-script.md}
├── CLAUDE.md                    # agent instructions (see §9)
└── plan.md
```

---

## 4. Terraform design (cloud engineering standards)

- **Versions:** `required_version = ">= 1.10"`, `aws = "~> 6.0"`. Pin exact versions in `.terraform.lock.hcl` (commit it).
- **State:** one S3 bucket (versioned, SSE-KMS, public access blocked, TLS-only policy), key `opsdeck/<env>/terraform.tfstate`, **`use_lockfile = true`** (S3 native locking; no DynamoDB lock table needed).
- **Envs are directories, not workspaces.** Each env is an explicit root module, so a prod change is a reviewable diff in `envs/prod/`.
- **Default tags** in the provider block: `Project=opsdeck`, `Environment=<env>`, `ManagedBy=terraform`, `Owner=smit`, `CostCenter=opsdeck-<env>`. All discovery (topology, cost, Prometheus SD) keys off these tags, so they are a contract.
- **Modules** are small and composable, take explicit inputs, and never reach into another env's state. Cross-stack values pass via `terraform_remote_state` (read-only) or SSM parameters.
- **Security baseline in modules:** IMDSv2 `http_tokens = "required"`, EBS encrypted, SG rules by SG reference (no `0.0.0.0/0` except ALB 80/443), ALB `drop_invalid_header_fields = true`, S3 public access block everywhere, least-privilege IAM with resource/tag conditions.
- **Quality gates (CI):** `terraform fmt -check`, `terraform validate`, `tflint` (aws ruleset), `trivy config` (tfsec is now part of Trivy), `checkov`, `infracost diff` comment, `terraform plan` comment on PR.
- **Apply flow (GitHub Actions + OIDC, no long-lived keys):** PR → plan all changed envs · merge to `main` → apply `dev` automatically → `staging`/`prod` via GitHub Environments with required reviewers.

Example env root (shape, not final code):

```hcl
# infra/envs/prod/main.tf
module "network" {
  source        = "../../modules/network"
  env           = "prod"
  cidr          = "10.30.0.0/16"
  az_count      = 2
  nat_mode      = "gateway_per_az"   # dev: "instance", staging: "gateway_single"
}

module "alb" {
  source            = "../../modules/alb"
  env               = "prod"
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  health_check_path = "/healthz"
  certificate_arn   = var.certificate_arn   # optional; HTTP-only if null
}

module "compute" {
  source              = "../../modules/compute"
  env                 = "prod"
  instance_type       = "t3.small"
  min_size            = 2
  max_size            = 6
  desired_capacity    = 2
  private_subnet_ids  = module.network.private_subnet_ids
  target_group_arns   = [module.alb.target_group_arn]
  cpu_target          = 50
  requests_per_target = 200
  alb_resource_label  = module.alb.resource_label_for_tg
}
```

---

## 5. Feature specs (implementation-level)

### F1 · Infrastructure visualization
- **API** `GET /api/topology?env=prod` → `{nodes:[], edges:[]}`; cached 30 s in Lambda memory, plus 60 s in DynamoDB.
- **Discovery:** `tag:GetResources` (Project=opsdeck, Environment=env), then `ec2:DescribeVpcs/Subnets/Instances/NatGateways/InternetGateways`, `elbv2:DescribeLoadBalancers/Listeners/TargetGroups/TargetHealth`, `autoscaling:DescribeAutoScalingGroups`.
- **Graph model:** VPC (group) ⊃ AZ (group) ⊃ Subnet (group, public/private) ⊃ Instance. Edges: IGW→ALB, ALB→Listener→TG→Instance (colored by target health), Instance→NAT→IGW.
- **UI:** React Flow with nested group nodes, `elkjs` layered layout, click a node to open a side panel with details (IDs, IPs, SGs, health, launch time, AMI), live health pulse.

### F2 · Deployment control centre
- **Ingest:** EventBridge rules on `CodePipeline Pipeline/Stage/Action Execution State Change`, `CodeBuild Build State Change`, `CodeDeploy Deployment State-change Notification` → `ingest` Lambda → DynamoDB `deploy_events` (PK `pipelineExecutionId`, SK `timestamp#source`).
- **API:** `GET /api/pipelines/{name}/executions` (history), `GET /api/executions/{id}` (stage graph), `GET /api/builds/{id}/logs?token=` (CloudWatch Logs `GetLogEvents` with `nextForwardToken` for live tailing), `GET /api/deployments/{id}` (CodeDeploy per-instance lifecycle events).
- **UI:** horizontal stage stepper (Source → Build → Dev → Staging → Approval → Prod) with live status, 3 s polling while running, a terminal-style log viewer (ANSI colors, follow mode, search), and a history table with commit, author, duration and result. Operators can **Approve/Reject** the prod gate (`codepipeline:PutApprovalResult`) and **Stop** a deployment.

### F3 · Multi-environment management
- Isolated Terraform roots + state per env, per-env tfvars (§2 matrix).
- Config: SSM `/opsdeck/<env>/app/*` (String), secrets: Secrets Manager `/opsdeck/<env>/db`. `load_environment_config.sh` is rewritten to `aws ssm get-parameters-by-path --path /opsdeck/$ENV/app --with-decryption` and renders Nginx config from a template.
- The instance learns its env from its own `Environment` tag (IMDSv2 instance tags enabled in the launch template), so the same artifact works everywhere.
- **UI:** global env switcher, plus an "Environments" page comparing the three side by side (version deployed, instance count, health, config diff from SSM with secrets masked).

### F4 · Infrastructure as Code
Covered in §4. Definition of done: `terraform destroy && terraform apply` on `dev` rebuilds a working env with zero console clicks, and the CodeStar GitHub connection handshake is the only manual step (documented).

### F5 · Autoscaling
- **Policies:** target tracking `ASGAverageCPUUtilization = 50` **and** `ALBRequestCountPerTarget = 200` (whichever needs more capacity wins), `default_instance_warmup = 120`, health check type `ELB`, grace 120 s.
- **Demo:**
  - CPU: SSM Run Command `stress-ng --cpu 0 --timeout 300s` on dev/staging (button in UI, disabled for prod).
  - Traffic: `loadtest/k6/ramp.js` (0 → 300 VUs over 5 min against the ALB), run locally or via a `loadtest` CodeBuild project triggered from the UI (staging only).
- **UI:** desired/in-service/pending chart with CPU% and requests/target overlay (CloudWatch `GetMetricData`, 1-min period), scaling activity feed (`DescribeScalingActivities`), policy thresholds drawn as reference lines.

### F6 · Observability (Prometheus + Grafana)
- **Monitoring host:** t3.small in shared private subnet, Docker Compose running Prometheus, Alertmanager and Grafana, with a 20 GB gp3 data volume and 15-day retention. Reach Grafana via SSM port forwarding by default, or via ALB host rule + HTTPS if a domain exists.
- **Exporters on app instances (baked into launch template user data):** `node_exporter :9100`, `nginx-prometheus-exporter :9113` reading `stub_status` on `127.0.0.1:8080`. SG allows those ports **only from the monitoring SG**.
- **Discovery:** `ec2_sd_configs` filtered on `tag:Project=opsdeck`, relabel `__meta_ec2_tag_Environment → env`, `__meta_ec2_availability_zone → az`.
- **ALB/ASG metrics:** YACE (yet-another-cloudwatch-exporter) pulls CloudWatch into Prometheus.
- **Alerts:** InstanceDown, HighCPU (>85% 10 m), Nginx5xxRate (>2% 5 m), DiskFill (<15%), TargetUnhealthy → Alertmanager → SNS/email.
- **Grafana as code:** provisioned datasource and dashboards (Node Exporter Full, NGINX, "OpsDeck Overview" with env variable). No click-made dashboards.
- **SLOs:** availability 99.5% (ALB 5xx), p95 latency < 300 ms. These burn-rate alerts are also the deploy gate signals.

### F7 · Rollback management
- **Release registry:** every successful build writes DynamoDB `releases` (`sha`, `version`, `s3_uri`, `s3_version_id`, `build_id`, `created_at`) and every deploy appends `{env, deployment_id, status, health_verdict}`. The artifact bucket is versioned, with lifecycle keeping the last 30 releases.
- **Automatic:** CodeDeploy deployment group `auto_rollback_configuration.events = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]` with `alarm_configuration` = ALB 5xx rate, `UnHealthyHostCount > 0`, p95 `TargetResponseTime`.
- **Health verification:** (1) `ValidateService` hook (HTTP 200, body marker, security headers, `/healthz` returns the expected sha), (2) ALB target health, (3) **bake window**: the API watches the alarms for 10 min (prod) / 3 min (staging) after success and marks the release `verified` or triggers rollback.
- **Manual "Deploy previous release":** the UI lists releases per env, and you choose one → `codedeploy:CreateDeployment` with that S3 revision (same hooks, same gates). Prod requires the `operator` Cognito group plus a typed confirmation. Every action is audited to DynamoDB `audit_log` (who, what, when).

### F8 · Cost analytics
- **Live estimate (works from day 1):** inventory (instances by type, ALB count, NAT GWs, EBS GB, public IPv4 count) × AWS Price List API (`pricing:GetProducts`, us-east-1 endpoint), cached daily → "estimated monthly run-rate" per env and service.
- **Actuals + forecast:** Cost Explorer `GetCostAndUsage` (group by `TAG:Environment`, `SERVICE`, daily, MTD) and `GetCostForecast`. **CE costs $0.01 per API request**, so a scheduled Lambda fills `cost_cache` once per day and the UI never calls CE directly. Activate `Environment` and `Project` as cost allocation tags in Billing (data appears after ~24 h).
- **Guardrails:** AWS Budgets per env (dev $15, staging $30, prod $60/mo, at 80%/100% alerts), Infracost diff on every Terraform PR.
- **UI:** KPI tiles (MTD, forecast, run-rate, budget used %), stacked area by service, env breakdown bar, top 5 cost drivers, and "what if" toggles (e.g. turn off dev nightly).

**Rough monthly run-rate (us-east-1 on-demand, light traffic; verify with Infracost):** ALB ≈ $16–18 each · NAT Gateway ≈ $33 each + $0.045/GB · t3.micro ≈ $7.6 · t3.small ≈ $15 · public IPv4 ≈ $3.6 each · monitoring host ≈ $17. All three envs + shared lands around **$140–200/mo**. To stay under ~$60, run staging/prod only during demos (`terraform apply`/`destroy` or ASG schedule to 0) and use the NAT instance everywhere.

---

## 6. OpsDeck UI design spec

**Stack:** React 19, Vite, TypeScript, Tailwind CSS, shadcn/ui (Radix), TanStack Query (polling/caching), TanStack Router, React Flow + elkjs, Recharts, lucide-react icons. Auth: Cognito Hosted UI (OIDC PKCE) using `oidc-client-ts`.

**Visual language**
- Dark-first theme with light mode. Neutral slate surfaces: bg `#0B0F17`, panel `#111827`, border `#1F2937`, text `#E5E7EB`/muted `#9CA3AF`.
- One accent (indigo `#6366F1`) for primary actions only. Status colors are reserved for state: success `#22C55E`, warning `#F59E0B`, danger `#EF4444`, info `#38BDF8`, running = animated indigo.
- **Environment identity** (always visible chip + 3 px top border): dev = sky, staging = amber, prod = rose. Prod pages also show a persistent "PRODUCTION" badge, and destructive buttons require typed confirmation.
- Type: Inter (UI), JetBrains Mono (IDs, logs, SHAs). 8 px spacing grid, 12 px radius cards, no gradients/glass on data surfaces (keep the marketing glassmorphism only on the deployed site).
- Charts: max 5 series, direct labels over legends, threshold lines dashed, consistent color per env across all charts.

**Layout:** left sidebar nav (collapsible) · top bar (env switcher, global search ⌘K, live indicator, user menu) · content grid 12 col.

**Pages**
1. **Overview:** per-env health cards (version, instances healthy/total, p95, 5xx %, MTD cost), latest pipeline run, firing alerts, recent activity feed.
2. **Infrastructure:** topology canvas (F1) + right drawer with details, filter by resource type, minimap, export PNG.
3. **Deployments:** pipeline stepper, live log viewer, history table, approve/stop actions (F2).
4. **Environments:** 3-column comparison, config diff (masked secrets), drift indicator (last `terraform plan` result from CI artifact).
5. **Scaling:** capacity + CPU/RPS chart, activity feed, demo controls (non-prod) (F5).
6. **Observability:** Prometheus target health, firing alerts, embedded key panels/links to Grafana (F6).
7. **Releases & Rollback:** release timeline per env, health verdicts, "Deploy this release" with diff vs current (F7).
8. **Cost:** KPIs, trend, breakdowns, budgets (F8).

**Overview wireframe**
```
┌ OpsDeck ─────────────── [ dev | staging | PROD ]  ⌘K   ● live   Smit ▾ ┐
│ ▸ Overview     ┌─ dev ──────────┐ ┌─ staging ──────┐ ┌─ prod ─────────┐ │
│   Infra        │ v1.4.2 a1b2c3d │ │ v1.4.2 a1b2c3d │ │ v1.4.1 9f8e7d6 │ │
│   Deployments  │ 1/1 healthy    │ │ 2/2 healthy    │ │ 4/4 healthy    │ │
│   Environments │ p95 82ms 0.0%  │ │ p95 95ms 0.1%  │ │ p95 120ms 0.2% │ │
│   Scaling      │ $6.10 MTD      │ │ $18.40 MTD     │ │ $41.70 MTD     │ │
│   Observability└────────────────┘ └────────────────┘ └────────────────┘ │
│   Releases     ┌ Latest pipeline ───────────────────────────────────────┐ │
│   Cost         │ ✓Source ✓Build ✓Dev ✓Staging ◌Approval ·Prod  [Approve]│ │
│                └────────────────────────────────────────────────────────┘ │
│                ┌ Alerts (1) ───────────┐ ┌ Activity ────────────────────┐ │
│                │ ⚠ HighCPU staging i-0… │ │ 14:02 scale-out prod 2→4     │ │
│                └───────────────────────┘ │ 13:55 deploy staging v1.4.2 ✓│ │
│                                          └──────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
```

**UX rules:** skeleton loaders (no spinners on whole pages), empty states with a next action, errors show the AWS error code + retry, every timestamp relative with absolute on hover (user's local TZ), every ID copyable, keyboard navigable, WCAG AA contrast, works at 1280 px and degrades to tablet.

---

## 7. Delivery plan (phases & milestones)

Estimates assume one developer working part-time with an AI pair. Each phase ends with a demo and a merged PR.

| Phase | Scope | Exit criteria | Est. |
|---|---|---|---|
| **P0 Foundations** | Seed `AWS-Devops-Project` from this repo into §3 layout; fix A1–A3, A8; gitleaks + shellcheck + yamllint CI; `infra/bootstrap` (state bucket, GitHub OIDC roles); CLAUDE.md | No secrets in tree; CI green; `terraform init` works against remote state | 2–3 d |
| **P1 Core infra** | `network`, `alb`, `compute`, `alarms` modules; `envs/dev` then `staging`/`prod`; SSM/Secrets Manager config | `curl http://<dev-alb>/healthz` = 200 from Terraform-only infra; destroy/apply reproducible | 4–5 d |
| **P2 Delivery** | `cicd` module: pipeline with build-once promotion, per-env deployment groups attached to ASGs, LB-aware rolling deploys, auto-rollback alarms, release registry writes | A commit reaches prod via approval; a deliberately broken build auto-rolls back in staging | 3–4 d |
| **P3 Observability** | Monitoring host, exporters in launch template, SD, alert rules, Grafana dashboards as code | All instances `up` in Prometheus with `env` label; test alert reaches email | 3 d |
| **P4 Dashboard core** | `dashboard` module (Cognito, API GW, Lambdas, DynamoDB, EventBridge, S3/CloudFront); UI shell + Overview, Infrastructure, Deployments | Topology renders for each env; live pipeline + logs visible during a real run | 6–8 d |
| **P5 Ops features** | Scaling page + demo controls, Releases & Rollback flow with bake window, Cost (Price List + CE cache + Budgets), Environments page | k6 run scales staging 2→3 and back on screen; rollback to N-1 from UI verified healthy; cost page shows run-rate per env | 6–8 d |
| **P6 Hardening & demo** | IAM least-privilege review, Trivy/Checkov clean, runbooks, ADRs, README rewrite, recorded demo script | Checklist in §8 fully green | 2–3 d |

Critical path: P0 → P1 → P2 → P4. P3 can run parallel to P2, and the P5 items are independent of each other.

---

## 8. Definition of done (project-level)

- [ ] Zero plaintext secrets in git history going forward; gitleaks in CI.
- [ ] Every AWS resource created by Terraform and carries the 5 default tags.
- [ ] `terraform plan` on all envs shows no drift after a full deploy cycle.
- [ ] Prod deploy requires approval, uses rolling LB-aware deploy and auto-rolls back on alarm.
- [ ] Rollback to any of the last 10 releases from the UI, verified by health gates.
- [ ] Autoscaling demonstrated for CPU and traffic with the timeline visible in OpsDeck.
- [ ] Prometheus scrapes all instances; Grafana dashboards are provisioned from repo.
- [ ] Cost page shows run-rate (Price List) and MTD/forecast (CE cache); budgets configured.
- [ ] Dashboard behind Cognito; viewer vs operator permissions enforced server-side.
- [ ] Runbooks: deploy, rollback, scale test, rotate secret, destroy env, cost cleanup.

---

## 9. Guiding prompt (reuse this to drive the build)

Paste **9.1** once into `CLAUDE.md` at the repo root, then use **9.2** to start each phase and **9.3** for reviews.

### 9.1 Master prompt / CLAUDE.md

```markdown
# OpsDeck — agent instructions

You are working on OpsDeck, an AWS DevOps platform. Follow plan.md as the source of truth;
if something in plan.md is wrong or outdated, say so and propose an edit before deviating.

## Roles
- Act as a **team lead** when planning: break work into small PRs, state assumptions, call out risks.
- Act as a **senior cloud engineer (10+ yrs)** for anything in infra/ or AWS APIs:
  least-privilege IAM, tag-based scoping, encryption by default, cost awareness, no ClickOps.
- Act as a **senior DevOps engineer (10+ yrs)** for CI/CD, scripts, observability, rollbacks:
  idempotent scripts, fail fast, immutable artifacts, everything observable and reversible.

## Hard rules
1. Never commit secrets, account IDs in code, or `.tfstate`. Use SSM/Secrets Manager.
2. Every AWS resource is Terraform-managed and tagged (Project, Environment, ManagedBy, Owner, CostCenter).
3. Terraform: >= 1.10, aws provider ~> 6.0, S3 backend with use_lockfile = true, envs as directories.
   Run `terraform fmt`, `validate`, `tflint`, `trivy config` before proposing a change.
4. Show `terraform plan` output summary before any apply. Never apply to prod without my explicit "apply prod".
5. Bash: `set -euo pipefail`, shellcheck-clean, idempotent, logs to /var/log/opsdeck/.
6. Python Lambdas: 3.12, AWS Lambda Powertools, type hints, pytest with moto/botocore Stubber.
7. Frontend: React + TS + Tailwind + shadcn/ui per plan.md §6 design spec. No new UI libraries without asking.
8. Check current docs (web search / AWS docs MCP) for any API or version you are not certain about.
9. Small PRs (< ~400 lines diff), one concern each, with a test or verification step in the description.
10. When done with a task: list what changed, how you verified it, and what is next in the phase.

## Commands
- Infra:  cd infra/envs/<env> && terraform init && terraform plan
- UI:     cd dashboard/web && npm i && npm run dev
- API:    cd dashboard/api && pytest
- Lint:   pre-commit run --all-files
```

### 9.2 Phase kickoff prompt

```text
We are starting Phase <N> (<name>) from plan.md §7.
1. Re-read plan.md sections relevant to this phase and the current repo state.
2. Give me a task breakdown as a checklist of small PRs (title, files touched, verification step).
3. Flag anything in plan.md that is wrong, risky or outdated for this phase.
4. Then implement the first PR only, run all linters/tests, and stop for my review.
Cloud parts: senior cloud engineer standard. DevOps parts: senior DevOps engineer standard.
```

### 9.3 Review prompt

```text
Review the current diff as a team lead plus senior cloud and DevOps engineers.
Check: security (IAM scope, secrets, SG exposure), cost impact (run infracost if infra changed),
correctness of AWS API usage, idempotency, rollback safety, test coverage, and adherence to plan.md.
Output: blocking issues, non-blocking suggestions, and a go/no-go.
```

### 9.4 Debug prompt

```text
<paste error / failing CodeDeploy event / plan output>
Diagnose root cause before proposing a fix. Show the evidence (logs, API output, docs) for your diagnosis,
give the minimal fix, and tell me how to verify it and how to roll it back.
```

---

## 10. Tooling: skills, MCP servers and CLIs

**Claude Code skills/plugins (install from GitHub)**

| What | Why | Install |
|---|---|---|
| `hashicorp/agent-skills` (official) | Terraform style guide, module generation, testing | `claude plugin marketplace add hashicorp/agent-skills` → `claude plugin install terraform@hashicorp` |
| `antonbabenko/terraform-skill` | Battle-tested module, testing and CI patterns from the terraform-aws-modules maintainer | `/plugin marketplace add antonbabenko/agent-plugins` → `/plugin install terraform-skill@antonbabenko` |
| `anthropics/skills` → `frontend-design`, `webapp-testing` | Distinctive UI build for OpsDeck; Playwright-based UI testing | `/plugin marketplace add anthropics/skills` → `/plugin install example-skills@anthropic-agent-skills` |

**MCP servers (`awslabs/mcp`, official AWS)**

| Server | Use |
|---|---|
| `awslabs.aws-documentation-mcp-server` | Ground answers in current AWS docs |
| `awslabs.aws-iac-mcp-server` | IaC guidance/validation |
| `awslabs.aws-pricing-mcp-server` | Price lookups for F8 and design trade-offs |
| `awslabs.billing-cost-management-mcp-server` | Cost Explorer/Budgets queries while building F8 |
| `awslabs.cloudwatch-mcp-server` | Metrics/alarms/logs debugging |
| `awslabs.prometheus-mcp-server` | PromQL help (targets Amazon Managed Prometheus; for self-hosted Prometheus use it for query authoring only) |

Example: `claude mcp add aws-pricing -- uvx awslabs.aws-pricing-mcp-server@latest`. Point MCP servers at a **read-only** AWS profile.

**CLIs to install locally:** `terraform` (≥ 1.10) or `tfenv`, `aws` CLI v2 + Session Manager plugin, `tflint`, `trivy`, `checkov`, `infracost`, `gitleaks`, `pre-commit`, `shellcheck`, `k6`, Node.js 22 LTS, Python 3.12 + `uv`, Docker.

---

## 11. Risks & mitigations

| Risk | Mitigation |
|---|---|
| AWS bill surprise (NAT, ALB ×3, idle envs) | Budgets + Infracost; NAT instance in dev; destroy/scale-to-zero staging & prod outside demos |
| CodeDeploy vs ASG race on scale-out during a deploy | Deployment group attached to ASG; suspend `AZRebalance` during deploy; documented in runbook |
| Cost Explorer data lag / API cost | Price List run-rate as primary "estimate"; CE cached daily |
| Dashboard actions misused on prod | Cognito groups, server-side authz, typed confirmation, audit log, IAM tag conditions |
| Scope creep on UI | Pages ship in P4/P5 order; polish only after DoD items are green |

## 12. Open decisions (defaults chosen, change if needed)

1. **Region:** default `ap-south-1`, set via `var.aws_region`.
2. **Domain + HTTPS:** optional. Without a domain we use the CloudFront default domain for OpsDeck and HTTP ALBs for app envs.
3. **Single vs multi-account:** single account for this project (§2 decision 7).
4. **Target repo:** plan assumes we build in `AWS-Devops-Project` (empty today) and keep `AWS-Devops` as the reference base.
