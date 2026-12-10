# OpsDeck — AWS DevOps Platform Upgrade: Plan & Execution Guide

> **Owner:** Anissa Fernandes · **Status:** Draft v2: zero-cost edition (plan only, nothing implemented yet) · **Date:** 2026-12-09
> **Base:** this repo (`AWS-Devops`): CodePipeline → CodeBuild → CodeDeploy shipping a static Nginx site to EC2.
> **Target repo:** `AWS-Devops-Project` (currently empty). Seed it from this repo in Phase 0.
> **Hard constraint:** AWS Free Tier account, portfolio project, **$0 out of pocket**. Every design choice below is filtered through that.

---

## 0. TL;DR

We turn a single-instance, ClickOps CodeDeploy demo into a Terraform-managed, three-environment platform. It is observable, has health-gated rollbacks, and comes with **OpsDeck**, a web dashboard that shows topology, deployments, scaling, rollbacks and cost. All of it runs on free-tier services, or on on-demand resources that live for hours, not months.

| # | Feature | Zero-cost delivery (one line) |
|---|---|---|
| 1 | Infrastructure visualization | Lambda reads EC2/VPC/ASG (and ALB when demo mode is on) via tag-scoped describe calls → React Flow graph |
| 2 | Deployment control centre | GitHub Actions (free for public repos) builds and promotes; CodeDeploy (free for EC2) deploys; UI shows workflow steps, logs and CodeDeploy history |
| 3 | Multi-environment | Three Terraform envs with independent config. `prod` is always on (1× t3.micro); `dev`/`staging` are created on demand and auto-destroyed nightly |
| 4 | Infrastructure as Code | Terraform ≥ 1.10, AWS provider `~> 6.0`, S3 backend with native lockfile, GitHub Actions via OIDC |
| 5 | Autoscaling | ASG target tracking on CPU **and** `ASGAverageNetworkIn` (traffic). Short demo bursts to 3 instances, then back to 1 |
| 6 | Observability | Prometheus + Grafana in Docker Compose **on your laptop** (EC2 service discovery), with optional Grafana Cloud free tier for an always-on public dashboard |
| 7 | Rollback management | Release registry (DynamoDB, provisioned within free tier) + CodeDeploy redeploy of any prior revision, gated by health probes and alarms |
| 8 | Cost analytics | Live run-rate from inventory × AWS Price List API (free) + Free Tier usage API (free) + credits/limit tracking. Cost Explorer API is **off** ($0.01/call) |

---

## 1. Know your account type first (do this before anything else)

AWS changed the free tier on **15 July 2025**. Check which one you have in **Billing → Free Tier / Account plan**.

| | **Free plan** (accounts created on/after 15 Jul 2025) | **Legacy 12-month free tier** (older accounts) |
|---|---|---|
| Can you be charged? | **No**, as long as you never click "Upgrade to paid plan" | **Yes**, anything over the free limits is billed to your card |
| What's free | $100 credits + up to $100 more for onboarding activities, plus Always Free services | 12 months of free limits (e.g. 750 h/month t2/t3.micro, 30 GB EBS) plus Always Free |
| Ends | After 6 months or when credits run out. The account is then **suspended** and data is deleted after 90 days unless you upgrade | Free limits stop after 12 months; the account stays open and starts billing |
| What this plan does | Keeps credit burn to about **$10–13/month**, so credits last the full 6 months | Stays inside the 750 instance-hour budget, plus a zero-spend budget alarm |

**Portfolio consequence:** the AWS side will not live forever. That is why OpsDeck has a **snapshot mode** (§5.9): the UI is hosted on GitHub Pages and replays recorded real data when AWS is torn down. Your portfolio link keeps working after the account closes.

---

## 2. Current state audit (what we start from)

| # | Finding | Severity | Fix (phase) |
|---|---|---|---|
| A1 | `environments/*.env` commit `DB_USER`/`DB_PASSWORD` in plaintext | **High** | Move to **SSM Parameter Store SecureString** (standard tier, free, AWS-managed KMS key) at `/opsdeck/<env>/...`. Delete from repo, add gitleaks pre-commit + CI (P0). Secrets Manager is skipped because it costs $0.40/secret/month |
| A2 | `appspec.yml` copies the **whole bundle** (scripts, env files, conf) into the web root `/var/www/html`, relying only on Nginx deny rules | Medium | Site files go to `/var/www/html`, everything else to `/opt/opsdeck/` (P0) |
| A3 | `appspec.yml` sets owner `www-data`, which doesn't exist on Amazon Linux 2023 (Nginx runs as `nginx`) | Medium | Standardise on AL2023 and use `nginx:nginx` (P0) |
| A4 | `buildspec.yml` hardcodes `APP_ENV=production` | Medium | Build is env-agnostic; the instance reads its env from its tag (P2) |
| A5 | `ApplicationStop` stops Nginx, which means downtime on every deploy and hurts a single-instance setup | Medium | Swap files atomically and `nginx -s reload`, so the static site has zero downtime (P2) |
| A6 | Infra is created by hand: no IaC, no reproducibility | High | Terraform (P1) |
| A7 | Rollback is a tarball on the same instance, which is lost with the instance | Medium | Release registry + CodeDeploy redeploy (P2) |
| A8 | README credits the upstream author and references a missing `LICENSE` | Low | Add MIT `LICENSE` with upstream attribution kept (P0) |

---

## 3. Target architecture (zero-cost)

```mermaid
flowchart TB
  subgraph GH[GitHub · free]
    R[AWS-Devops-Project · public repo]
    GA[GitHub Actions<br/>lint · build · terraform · promote · nightly janitor]
    GP[GitHub Pages<br/>OpsDeck UI]
  end

  subgraph AWS[AWS account · var.aws_region]
    subgraph ENV[Per env: VPC · public subnets only · no NAT · no ALB by default]
      ASG[ASG: t3.micro AL2023<br/>Nginx + node_exporter + nginx_exporter]
      CD[CodeDeploy app + deployment group<br/>free for EC2]
      AL[CloudWatch alarms<br/>StatusCheckFailed · CPU]
      ALB[(ALB · demo mode only · off by default)]
    end
    ART[(S3 artifacts · versioned · last 10)]
    FN[Lambda function URL<br/>OpsDeck API · no API Gateway]
    EB[EventBridge default bus] --> ING[Lambda: ingest]
    ING --> DDB[(DynamoDB · provisioned 1–2 RCU/WCU)]
    FN --> DDB
    SSM[(SSM Parameter Store)]
    COG[Cognito · operator login]
  end

  subgraph LAPTOP[Your laptop · free]
    PROM[Prometheus + Alertmanager + Grafana<br/>docker compose]
  end

  R --> GA
  GA -->|OIDC · upload + create-deployment| ART & CD
  CD --> ASG
  AL -->|stop + rollback| CD
  GP -->|fetch| FN
  FN -->|describe · pricing · freetier · codedeploy · GitHub API| AWS
  PROM -->|ec2_sd_configs · your IP only| ASG
  ASG -.->|optional remote_write| GC[Grafana Cloud free tier]
```

### What we removed, and why

| Removed / swapped | Monthly cost avoided | Replacement |
|---|---|---|
| ALB per env (×3) | ~$50 | No LB by default. `enable_alb` toggle for a 1–2 h demo (a few cents, free-plan accounts only) |
| NAT Gateways | ~$33 each | Public subnets only. Instances have a public IP; SG allows 80 from the world, exporters from your IP only, **no SSH** (SSM Session Manager) |
| CodePipeline + CodeBuild | Small, but not guaranteed free | GitHub Actions (unlimited minutes on public repos). CodeDeploy kept (free for EC2) |
| API Gateway | Free only for 12 months / credits | Lambda **function URL** (no extra charge beyond Lambda's always-free 1M requests) |
| Secrets Manager | $0.40/secret | SSM Parameter Store SecureString (standard tier) |
| Customer-managed KMS keys | $1/key | AWS-managed keys (`aws/ssm`, SSE-S3) |
| Always-on monitoring EC2 | ~$8 + IPv4 | Prometheus + Grafana on your laptop; Grafana Cloud free tier optional |
| Cost Explorer API | $0.01/request | Price List API + Free Tier API (both free) |
| VPC flow logs, detailed monitoring, long log retention | small but non-zero | Off, basic 5-min metrics, 3-day log retention |
| S3 + CloudFront for UI | pennies | GitHub Pages (also survives the AWS account closing) |

### Key design decisions

1. **One always-on instance, everything else is ephemeral.** `prod` = 1× t3.micro 24/7 (≈ 730 h). That alone uses the legacy 750 h budget, so **every other instance-hour must be short-lived**: dev/staging and scaling bursts are measured in hours, and a nightly janitor destroys leftovers.
2. **Build once, promote the same artifact.** GitHub Actions builds `<sha>.zip` once and uploads it to S3. The same object is deployed to dev → staging → prod (GitHub Environments with required reviewer on prod).
3. **CodeDeploy is attached to the ASG**, so scale-out instances get the last good revision automatically.
   > **Update (Dec 2026):** CodeDeploy is not available on AWS **Free plan** accounts (`SubscriptionRequiredException`). The deploy module
   > now has `engine = "ssm" | "codedeploy"`, default `ssm`: GitHub Actions sends `AWS-RunShellScript` via SSM Run Command (free), and
   > `app/scripts/ssm_deploy.sh` runs the appspec hooks in order with an on-instance rollback to the previous release. The last good
   > release is stored at `/opsdeck/<env>/app/release`, and user data installs it on scale-out instances. Deploy history goes to the
   > `deploy_events` table from the workflow. Alarm-triggered auto-rollback remains CodeDeploy-only.
4. **No load balancer by default, honestly stated.** Autoscaling is demonstrated on CPU and network-in. The traffic test round-robins across instance IPs from k6 (client-side balancing). If you want a real ALB in the recording, flip `enable_alb = true` for the demo hour and destroy it after.
5. **Health gates without an ALB:** the `ValidateService` hook, a bake-window prober Lambda hitting `/healthz` on every instance (it must return the new sha), and CloudWatch alarms (`StatusCheckFailed`, CPU > 90%) wired to CodeDeploy auto-rollback.
6. **Snapshot mode** keeps the portfolio demo alive with $0 AWS spend (§5.9).

### Environment matrix

| Setting | dev | staging | prod |
|---|---|---|---|
| Lifetime | on demand, TTL 4 h | on demand, TTL 4 h | always on |
| VPC CIDR | 10.10.0.0/16 | 10.20.0.0/16 | 10.30.0.0/16 |
| Subnets | 2 public (2 AZs) | 2 public | 2 public |
| Instance | t3.micro | t3.micro | t3.micro |
| ASG min/desired/max | 1/1/2 | 1/1/2 | 1/1/3 |
| Root volume | 8 GB gp3, delete on termination | same | same |
| Deploy config | AllAtOnce | OneAtATime | OneAtATime + alarms + 5 min bake |
| Promotion gate | auto | auto | required reviewer (GitHub Environment) |
| Nginx rate limit | off | 20 r/s | 10 r/s |
| Log retention | 1 d | 3 d | 3 d |

> Both `t3.micro` and `t4g.micro` are free-tier eligible on the new plan; legacy accounts only cover `t2.micro`/`t3.micro`, so we use **t3.micro** everywhere.

---

## 4. Repository layout (target, in `AWS-Devops-Project`)

```
.
├── app/
│   ├── site/index.html          # → /var/www/html
│   ├── nginx/security.conf      # → /etc/nginx/conf.d/
│   ├── scripts/*.sh             # → /opt/opsdeck/scripts (CodeDeploy hooks)
│   └── appspec.yml
├── infra/
│   ├── bootstrap/               # state bucket, GitHub OIDC provider + roles, zero-spend budget (local state, apply once)
│   ├── modules/
│   │   ├── network/             # VPC, 2 public subnets, IGW, route table, SGs
│   │   ├── compute/             # launch template, ASG, scaling policies, instance role (SSM + CodeDeploy)
│   │   ├── alb/                 # count = var.enable_alb ? 1 : 0
│   │   ├── deploy/              # CodeDeploy app + deployment group, alarms, artifacts bucket
│   │   ├── dashboard/           # Lambda function URLs, DynamoDB, EventBridge rules, Cognito
│   │   └── guardrails/          # Budgets, free-tier alerts, janitor IAM
│   └── envs/{shared,dev,staging,prod}/   # main.tf, variables.tf, terraform.tfvars, backend.tf, outputs.tf
├── observability/
│   ├── docker-compose.yml       # prometheus, alertmanager, grafana (run locally)
│   ├── prometheus/prometheus.yml, rules/*.yml
│   └── grafana/provisioning/, dashboards/*.json
├── dashboard/
│   ├── web/                     # React + Vite + TS + Tailwind + shadcn/ui → GitHub Pages
│   ├── web/public/snapshots/    # recorded JSON for snapshot mode
│   └── api/                     # Python 3.12 Lambdas (Powertools)
├── loadtest/k6/*.js
├── .github/workflows/{ci.yml,deploy.yml,terraform.yml,pages.yml,janitor.yml}
├── docs/{runbooks/,adr/,demo-script.md}
├── CLAUDE.md
└── plan.md
```

---

## 5. Feature specs (implementation-level)

### 5.1 Terraform (F4)
- **Versions:** `required_version = ">= 1.10"`, `aws = "~> 6.0"`, commit `.terraform.lock.hcl`.
- **State:** one S3 bucket (versioned, SSE-S3, public access blocked, TLS-only), key `opsdeck/<env>/terraform.tfstate`, **`use_lockfile = true`** (no DynamoDB lock table).
- **Envs are directories**, not workspaces. `shared` holds the deploy artifacts bucket, dashboard and guardrails.
- **Default tags:** `Project=opsdeck`, `Environment=<env>`, `ManagedBy=terraform`, `Owner=anissa`, `TTL=<hours|never>`. Discovery, cost and the janitor all key off these.
- **Free-tier guardrails coded in:** `instance_type` variable validation allows only `t3.micro`. `max_size` ≤ 3. `enable_alb` defaults false. EBS `delete_on_termination = true`. No EIPs. `ebs_optimized` and detailed monitoring off.
- **Security baseline:** IMDSv2 required, EBS encrypted (AWS-managed key), SG rules by reference, exporters (9100/9113) only from `var.admin_cidr`, no port 22.
- **CI:** `fmt -check`, `validate`, `tflint`, `trivy config`, `checkov`, plan as PR comment, `infracost` comment (free for public repos/CLI). Apply: `dev` on merge, `staging`/`prod` via GitHub Environments.
- **Janitor** (`janitor.yml`, nightly cron): `terraform destroy` for `dev`/`staging`, then an AWS sweep that lists anything tagged `Project=opsdeck` with expired `TTL` or untagged instances/volumes/EIPs/ALBs and reports or deletes them.

```hcl
# infra/envs/prod/main.tf (shape, not final code)
module "network" {
  source   = "../../modules/network"
  env      = "prod"
  cidr     = "10.30.0.0/16"
  az_count = 2
}

module "compute" {
  source            = "../../modules/compute"
  env               = "prod"
  instance_type     = "t3.micro"
  min_size          = 1
  desired_capacity  = 1
  max_size          = 3
  subnet_ids        = module.network.public_subnet_ids
  cpu_target        = 50
  network_in_target = 5000000   # bytes per 5-min period per instance, tuned in P5
  admin_cidr        = var.admin_cidr
}

module "alb" {
  source     = "../../modules/alb"
  count      = var.enable_alb ? 1 : 0   # demo mode only
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.public_subnet_ids
  asg_name   = module.compute.asg_name
}
```

### 5.2 Infrastructure visualization (F1)
- **API** `GET /api/topology?env=prod` → `{nodes, edges}`, cached 60 s.
- **Discovery:** `tag:GetResources`, `ec2:DescribeVpcs/Subnets/Instances/InternetGateways/SecurityGroups/RouteTables`, `autoscaling:DescribeAutoScalingGroups`, and `elbv2:*` only when an ALB exists.
- **Graph:** VPC ⊃ AZ ⊃ Subnet ⊃ Instance. Edges: IGW → route table → subnet, SG rules as labelled edges, ASG membership, ALB → TG → instance when demo mode is on.
- **UI:** React Flow + `elkjs` layered layout, side drawer with details, status colors from instance state + `/healthz` probe.

### 5.3 Deployment control centre (F2)
- **Pipeline = GitHub Actions** `deploy.yml`: `build` → `deploy-dev` → `deploy-staging` → `deploy-prod` (GitHub Environment `production` with you as required reviewer). Each deploy job assumes an OIDC role and runs `aws deploy create-deployment`, then waits.
- **API:** `GET /api/runs` (GitHub REST `actions/runs`), `GET /api/runs/{id}/jobs` (steps with status), `GET /api/jobs/{id}/logs` (plain-text job logs), `GET /api/deployments?env=` (CodeDeploy `ListDeployments` + `BatchGetDeployments`), `GET /api/deployments/{id}/instances` (per-hook lifecycle events). A fine-grained, read-only GitHub token is stored in SSM SecureString.
- **Events:** EventBridge rule for `CodeDeploy Deployment State-change Notification` → `ingest` Lambda → DynamoDB `deploy_events` (AWS service events on the default bus are free).
- **UI:** stage stepper (Build → Dev → Staging → Approval → Prod), live step status (poll 5 s while running), terminal-style log viewer, history table. The "Approve" button deep-links to the GitHub approval page, so no extra write scopes are needed.

### 5.4 Multi-environment management (F3)
- Independent Terraform roots, state and tfvars per env (§3 matrix).
- Config in SSM `/opsdeck/<env>/app/*`, secrets as SecureString. `load_environment_config.sh` is rewritten to `aws ssm get-parameters-by-path --path /opsdeck/$ENV/app --with-decryption` and renders Nginx config from a template.
- The instance reads its env from its own `Environment` tag (instance metadata tags enabled), so one artifact works everywhere.
- **On-demand envs:** `make up ENV=staging` / `make down ENV=staging`, or the "Spin up" button in OpsDeck, which triggers a `workflow_dispatch`.
- **UI:** env switcher; Environments page shows state (running / stopped / destroyed), TTL countdown, deployed sha, config diff (secrets masked).

### 5.5 Autoscaling (F5)
- **Policies:** target tracking `ASGAverageCPUUtilization = 50` and `ASGAverageNetworkIn` (traffic), `default_instance_warmup = 120`, health check type `EC2` (or `ELB` when demo mode is on).
- **Alarm budget:** CloudWatch gives 10 alarms free. The two target-tracking policies create ~4 alarms, plus 2 CodeDeploy alarms, for 6 in prod. Keep dev/staging policies off unless they are under test.
- **Demo (≈ 30 min, ≈ 1–1.5 extra instance-hours):**
  - CPU: SSM Run Command `stress-ng --cpu 0 --timeout 600s` (button disabled for prod unless a "demo" flag is set).
  - Traffic: `loadtest/k6/ramp.js` reads current instance IPs from the API and round-robins requests (0 → 200 VUs over 5 min).
  - Then scale-in returns to 1. Run `make demo-reset` to force `desired=1` if needed.
- **UI:** capacity chart (desired/in-service) with CPU and NetworkIn overlays (CloudWatch `GetMetricData`, 5-min basic metrics; ASG group metrics are free at 1-min), threshold lines, scaling activity feed.

### 5.6 Observability (F6)
- **Exporters on instances** (user data): `node_exporter :9100`, `nginx-prometheus-exporter :9113` reading `stub_status` on `127.0.0.1:8080`. SG opens 9100/9113 only to `var.admin_cidr` (your public IP).
- **Stack runs locally:** `observability/docker-compose.yml` runs Prometheus, Alertmanager and Grafana. Prometheus uses `ec2_sd_configs` with your read-only AWS profile, filtered on `tag:Project=opsdeck`, and relabels `Environment → env`, `availability_zone → az`, `public_ip → __address__`.
- **Alerts:** InstanceDown, HighCPU, Nginx5xxRate, DiskFill → Alertmanager → email (or a Discord/Slack webhook).
- **Grafana as code:** provisioned datasource + dashboards (Node Exporter Full, NGINX, "OpsDeck Overview").
- **Always-on option (free):** Grafana Alloy on the prod instance `remote_write`s to **Grafana Cloud free tier**, giving you a public dashboard link for the portfolio. Keep series under the free limit by dropping unused node_exporter collectors.
- **Why not on AWS:** a second always-on EC2 breaks the 750 h budget, and a t3.micro's 1 GB RAM is too tight to co-host Prometheus + Grafana with the app.

### 5.7 Rollback management (F7)
- **Release registry:** the build job writes DynamoDB `releases` (`sha`, `version`, `s3_key`, `s3_version_id`, `run_id`, `created_at`). Each deploy appends `{env, deployment_id, status, health_verdict}`. The bucket keeps the last 10 versions (lifecycle rule).
- **Automatic:** deployment group `auto_rollback_configuration.events = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]`, with alarms `StatusCheckFailed` and CPU > 90% for 5 min.
- **Health verification:** (1) `ValidateService`: HTTP 200, body marker, security headers, `/healthz` returns the expected sha. (2) **Bake window:** a `verify` Lambda (EventBridge Scheduler, free tier) probes every instance for 5 min (prod) / 2 min (staging). On failure it redeploys the previous `verified` release and marks the bad one `rejected`.
- **Manual "Deploy previous release":** the UI lists releases per env. Choosing one calls `codedeploy:CreateDeployment` with that S3 revision, using the same hooks and gates. This requires a Cognito `operator` login + typed confirmation on prod. Every action goes to the `audit_log` table.

### 5.8 Cost analytics (F8)
- **Estimated run-rate (live, free):** inventory (instances by type and hours, EBS GB, public IPv4 count, ALB if any, S3 bytes) × **AWS Price List API** (`pricing:GetProducts`), cached daily in DynamoDB.
- **Free Tier tracking (free):** `freetier:GetFreeTierUsage` shows actual vs limit and forecast per free-tier offer (e.g. EC2 hours used / 750). On a free-plan account, also show credits remaining (Billing console / Free Tier API) and days left in the plan.
- **Cost Explorer:** off by default, because each API call costs $0.01. If you want real "actuals" in the UI, enable a weekly cached call (≈ $0.04/month, from credits on the free plan).
- **Guardrails:** AWS Budgets **zero-spend budget** + $1 monthly budget with email alerts (budgets without actions are free), and free-tier usage alerts turned on in Billing preferences.
- **UI:** KPI tiles (estimated monthly run-rate, free-tier hours used %, credits left / days left, budget status), run-rate by env and service, "projected at month end", and a "cost of this demo" counter while dev/staging/ALB are up.

**Expected spend (approx., on-demand list prices; confirm with Infracost/Price List):**

| Item | Free plan (credits) | Legacy 12-month tier |
|---|---|---|
| prod t3.micro 24/7 | ~$8/mo | $0 (within 750 h) |
| Public IPv4 (1 address) | ~$3.65/mo | $0 if within the free-tier IPv4 hours, else ~$3.65, so check in Billing |
| 8 GB gp3 | ~$0.65/mo | $0 (within 30 GB) |
| S3 artifacts/state, DynamoDB, Lambda, EventBridge, SSM, CloudWatch basic | ~$0 | ~$0 |
| Ephemeral dev/staging/demo bursts (~20 h/month) | ~$0.30 | Counts against 750 h, so keep prod + extras ≤ 750 h or stop prod for a day |
| **Total** | **≈ $12/month of credits** (≈ $72 over 6 months, under the $100 starter credit) | **$0** if guardrails hold |

### 5.9 Snapshot mode (portfolio safety net)
- `make snapshot` calls every API endpoint during a real demo and writes JSON to `dashboard/web/public/snapshots/<date>/`.
- The UI detects API unavailability (or `?mode=snapshot`) and replays the snapshot with a clear "Recorded on <date>" banner.
- The UI is deployed to **GitHub Pages** by `pages.yml`, so the portfolio link works with **zero AWS resources running**.
- Record a 3–4 minute demo video (deploy → scale → rollback → cost) and link it from the README.

---

## 6. OpsDeck UI design spec

**Stack:** React 19, Vite, TypeScript, Tailwind CSS, shadcn/ui (Radix), TanStack Query, TanStack Router (hash history for GitHub Pages), React Flow + elkjs, Recharts, lucide-react. Auth: Cognito Hosted UI (OIDC PKCE, `oidc-client-ts`) for operator actions only. Read-only views work without login (sensitive fields masked server-side).

**Visual language**
- Dark-first with light mode. Surfaces: bg `#0B0F17`, panel `#111827`, border `#1F2937`, text `#E5E7EB`, muted `#9CA3AF`.
- One accent (indigo `#6366F1`) for primary actions. Status colors only for state: success `#22C55E`, warning `#F59E0B`, danger `#EF4444`, info `#38BDF8`, running = animated indigo.
- **Environment identity** (chip + 3 px top border): dev = sky, staging = amber, prod = rose. Destroyed envs render greyed with a "Spin up" CTA.
- **Cost-awareness UI:** a small top-bar pill shows "≈ $0.42/day · 61% free hours used". It turns amber at 80% and red at 100%.
- Type: Inter (UI), JetBrains Mono (IDs, logs, SHAs). 8 px grid, 12 px radius cards, no glassmorphism on data surfaces.
- Charts: ≤ 5 series, direct labels, dashed threshold lines, consistent color per env.

**Layout:** collapsible left sidebar · top bar (env switcher, ⌘K search, live/snapshot indicator, cost pill, user menu) · 12-col content grid.

**Pages:** Overview · Infrastructure · Deployments · Environments · Scaling · Observability · Releases & Rollback · Cost (scope per §5).

**Overview wireframe**
```
┌ OpsDeck ───── [ dev ○ | staging ○ | PROD ● ]  ⌘K  ● live  ≈$0.40/day · 61% free hrs Anissa ▾ ┐
│ ▸ Overview     ┌─ dev ───────────┐ ┌─ staging ───────┐ ┌─ prod ──────────────┐ │
│   Infra        │ destroyed       │ │ up · TTL 2h14m  │ │ v1.4.1 9f8e7d6      │ │
│   Deployments  │ [ Spin up ]     │ │ v1.4.2 a1b2c3d  │ │ 1/1 healthy · 41ms  │ │
│   Environments │                 │ │ 1/1 healthy     │ │ CPU 7% · ASG 1/3    │ │
│   Scaling      └─────────────────┘ └─────────────────┘ └─────────────────────┘ │
│   Observability┌ Latest run ─────────────────────────────────────────────────┐ │
│   Releases     │ ✓Build ✓Dev ✓Staging ◌Approval ·Prod      [Approve on GitHub]│ │
│   Cost         └──────────────────────────────────────────────────────────────┘ │
│                ┌ Alerts ────────────────┐ ┌ Activity ───────────────────────┐ │
│                │ none firing            │ │ 14:02 scale-out prod 1→2 (CPU)  │ │
│                └────────────────────────┘ │ 13:55 deploy staging a1b2c3d ✓  │ │
│                                           └─────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────────────────┘
```

**UX rules:** skeleton loaders, empty states with a next action, errors show the AWS error code + retry, relative timestamps with absolute on hover (local TZ), copyable IDs, keyboard navigable, WCAG AA, works at 1280 px and degrades to tablet.

---

## 7. Delivery plan (phases & milestones)

One developer part-time with an AI pair. Each phase ends with a demo and a merged PR. **Every phase ends with `make down` for dev/staging, plus a Billing check.**

| Phase | Scope | Exit criteria | Est. |
|---|---|---|---|
| **P0 Foundations & guardrails** | Confirm account type (§1); zero-spend + $1 budgets, free-tier alerts; seed `AWS-Devops-Project` (public) into §4 layout; fix A1–A3, A8; gitleaks/shellcheck/yamllint CI; `infra/bootstrap` (state bucket, OIDC roles); CLAUDE.md | Budgets emailing; no secrets in tree; CI green; remote state works | 2–3 d |
| **P1 Core infra** | `network`, `compute`, `deploy` modules; `envs/dev` then `prod`; SSM config | `curl http://<prod-ip>/healthz` = 200 from Terraform-only infra; destroy/apply reproducible; janitor destroys dev overnight | 3–4 d |
| **P2 Delivery & rollback** | GitHub Actions build-once/promote, CodeDeploy groups on ASGs, reload-based hooks, alarms + auto-rollback, release registry, `verify` bake Lambda | A commit reaches prod after approval; a deliberately broken release auto-rolls back in staging | 3–4 d |
| **P3 Observability** | Exporters in user data, local docker-compose stack, alert rules, Grafana dashboards as code; optional Grafana Cloud | All instances `up` with `env` label; test alert reaches you | 2 d |
| **P4 Dashboard core** | Lambda function URLs, DynamoDB, EventBridge, Cognito; UI shell + Overview, Infrastructure, Deployments; GitHub Pages deploy | Topology renders per env; live run + logs visible during a real deploy | 5–7 d |
| **P5 Ops features** | Scaling page + demo controls, Releases & Rollback UI, Cost page (Price List + Free Tier API), Environments page with spin-up/TTL | k6/stress run scales prod 1→2/3 and back on screen; rollback to N-1 from UI verified healthy; cost pill accurate within ~10% of Billing | 5–7 d |
| **P6 Portfolio polish** | Snapshot mode, demo video, README rewrite with architecture diagram + "how it stays at $0", ADRs, runbooks, Trivy/Checkov clean | Portfolio link works with all AWS resources destroyed | 2–3 d |

---

## 8. Definition of done

- [ ] Billing shows **$0.00 charged** (legacy) or credit burn ≤ $15/month (free plan) for every month of the project.
- [ ] Zero-spend budget, free-tier alerts and the nightly janitor are active.
- [ ] No plaintext secrets; gitleaks in CI.
- [ ] Every AWS resource is created by Terraform, tagged, and `terraform plan` shows no drift.
- [ ] Prod promotion needs approval, auto-rolls back on failed validation or alarm, and supports rollback to any of the last 10 releases from the UI.
- [ ] Autoscaling shown for CPU and traffic, with the timeline visible in OpsDeck.
- [ ] Prometheus scrapes all instances; Grafana dashboards are provisioned from the repo.
- [ ] Cost page shows run-rate, free-tier usage and budget status.
- [ ] OpsDeck works live and in snapshot mode from GitHub Pages.
- [ ] Runbooks: deploy, rollback, scale demo, spin up/down env, rotate secret, "I see a charge", destroy everything.

---

## 9. Guiding prompt (reuse this to drive the build)

Put **9.1** in `CLAUDE.md` at the repo root, then use **9.2** to start each phase and **9.3** for reviews.

### 9.1 Master prompt / CLAUDE.md

```markdown
# OpsDeck — agent instructions

You are working on OpsDeck, an AWS DevOps portfolio platform. plan.md is the source of truth;
if something in it is wrong or outdated, say so and propose an edit before deviating.

## Roles
- **Team lead** when planning: small PRs, explicit assumptions, risks called out.
- **Senior cloud engineer (10+ yrs)** for infra/ and AWS APIs: least privilege, tag scoping,
  encryption by default, no ClickOps, and cost-first thinking.
- **Senior DevOps engineer (10+ yrs)** for CI/CD, scripts, observability, rollbacks:
  idempotent, fail fast, immutable artifacts, observable and reversible.

## Zero-cost rules (non-negotiable)
1. This is an AWS Free Tier account and the owner will not pay anything. Before adding ANY AWS resource,
   state its free-tier status and monthly cost. If it is not free, stop and ask.
2. Never create: NAT Gateways, ALB/NLB (except `enable_alb` demo mode on request), Secrets Manager secrets,
   customer-managed KMS keys, RDS, EIPs, interface VPC endpoints, detailed monitoring, Cost Explorer calls
   in loops, or any instance type other than t3.micro.
3. DynamoDB in PROVISIONED mode within 25 RCU/WCU total. CloudWatch: ≤ 10 alarms, short log retention.
4. Max 1 always-on instance. Everything else has a TTL tag and is destroyed by the janitor.
5. After any apply, list what is now running and its hourly cost. Remind me to `make down` for dev/staging.

## Engineering rules
6. Never commit secrets, account IDs or `.tfstate`. Config/secrets go in SSM Parameter Store.
7. All AWS resources are Terraform-managed and tagged (Project, Environment, ManagedBy, Owner, TTL).
8. Terraform >= 1.10, aws ~> 6.0, S3 backend with use_lockfile = true, envs as directories.
   Run fmt, validate, tflint, trivy config before proposing a change. Show the plan summary before any apply.
   Never apply prod without my explicit "apply prod".
9. Bash: `set -euo pipefail`, shellcheck-clean, idempotent. Python Lambdas: 3.12, Powertools, type hints,
   pytest with moto/Stubber. Frontend: plan.md §6 spec, no new UI libraries without asking.
10. Verify any AWS API, price or free-tier rule you are unsure about against current AWS docs.
11. Small PRs (< ~400 lines), one concern each, with a verification step. When done: what changed,
    how you verified it, cost impact, what's next.

## Commands
- Infra:   make up ENV=dev | make down ENV=dev | cd infra/envs/<env> && terraform plan
- Monitor: cd observability && docker compose up -d   (Grafana on http://localhost:3000)
- UI:      cd dashboard/web && npm i && npm run dev
- API:     cd dashboard/api && pytest
- Lint:    pre-commit run --all-files
```

### 9.2 Phase kickoff prompt

```text
We are starting Phase <N> (<name>) from plan.md §7.
1. Re-read the plan.md sections for this phase and the current repo state.
2. Give me a checklist of small PRs (title, files, verification step, cost impact).
3. Flag anything in plan.md that is wrong, risky, outdated, or that could cost money.
4. Implement the first PR only, run all linters/tests, and stop for my review.
Cloud parts: senior cloud engineer standard. DevOps parts: senior DevOps engineer standard. Budget: $0.
```

### 9.3 Review prompt

```text
Review the current diff as a team lead plus senior cloud and DevOps engineers.
Check: free-tier compliance and cost (run infracost if infra changed), security (IAM scope, secrets,
SG exposure), AWS API correctness, idempotency, rollback safety, tests, and adherence to plan.md.
Output: blocking issues, non-blocking suggestions, go/no-go.
```

### 9.4 Debug prompt

```text
<paste error / failing CodeDeploy event / plan output>
Diagnose the root cause before proposing a fix. Show the evidence (logs, API output, docs),
give the minimal fix, how to verify it, how to roll it back, and whether it changes cost.
```

---

## 10. Tooling: skills, MCP servers and CLIs (all free)

**Claude Code skills/plugins (from GitHub)**

| What | Why | Install |
|---|---|---|
| `hashicorp/agent-skills` (official) | Terraform style guide, module generation, testing | `claude plugin marketplace add hashicorp/agent-skills` → `claude plugin install terraform@hashicorp` |
| `antonbabenko/terraform-skill` | Module, testing and CI patterns from the terraform-aws-modules maintainer | `/plugin marketplace add antonbabenko/agent-plugins` → `/plugin install terraform-skill@antonbabenko` |
| `anthropics/skills` → `frontend-design`, `webapp-testing` | Building and Playwright-testing the OpsDeck UI | `/plugin marketplace add anthropics/skills` → `/plugin install example-skills@anthropic-agent-skills` |

**MCP servers (`awslabs/mcp`, official AWS):** `aws-documentation-mcp-server` (current docs), `aws-pricing-mcp-server` (check a resource's price *before* creating it), `aws-iac-mcp-server` (IaC guidance), `cloudwatch-mcp-server` (debugging). Example: `claude mcp add aws-pricing -- uvx awslabs.aws-pricing-mcp-server@latest`. Use a **read-only** AWS profile. Skip `billing-cost-management-mcp-server` for routine use, because its Cost Explorer calls cost $0.01 each.

**CLIs:** `terraform` ≥ 1.10 (or `tfenv`), AWS CLI v2 + Session Manager plugin, `tflint`, `trivy`, `checkov`, `infracost`, `gitleaks`, `pre-commit`, `shellcheck`, `k6`, Docker (for the monitoring stack), Node.js 22 LTS, Python 3.12 + `uv`.

---

## 11. Risks & mitigations

| Risk | Mitigation |
|---|---|
| Forgotten resources burn credits / bill a legacy account | Zero-spend budget, free-tier alerts, TTL tags + nightly janitor, cost pill in UI, `make nuke` runbook |
| Exceeding 750 instance-hours (legacy) | 1 always-on instance; dev/staging TTL 4 h; scaling demos ≤ 30 min; stop prod for a day if the Free Tier API forecast > 100% |
| Free-plan account closes at 6 months | Snapshot mode + GitHub Pages + demo video; all infra reproducible from Terraform in a new account |
| No ALB means scaled-out instances don't share real user traffic | Documented trade-off; k6 client-side round-robin; optional 1 h `enable_alb` demo on free-plan accounts |
| Exporter ports exposed | SG restricted to `admin_cidr`; janitor flags any 0.0.0.0/0 on non-80 ports |
| Dashboard actions misused | Cognito operator login, server-side authz, typed confirmation on prod, audit log, IAM tag conditions |

## 12. Open decisions (defaults chosen, change if needed)

1. **Account type:** unknown. The plan covers both, so confirm in Billing (§1).
2. **Region:** default `ap-south-1`, set via `var.aws_region`.
3. **Grafana Cloud:** optional; default is local-only Prometheus/Grafana.
4. **Domain/HTTPS:** none (a domain costs money). GitHub Pages gives HTTPS for the UI; the app is served over HTTP on the instance IP.
5. **Target repo:** build in `AWS-Devops-Project` (make it public for free Actions minutes and Pages); `AWS-Devops` stays as the reference base.
