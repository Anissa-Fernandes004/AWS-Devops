# Runbooks

## Deploy
Push to `main`. `deploy.yml` builds `<sha>.zip` once, uploads it to S3 and deploys it to dev, then staging (if they are up), then waits
for a reviewer on the `production` environment before prod. Watch it in OpsDeck under Deployments.

## Roll back
- Automatic: a failed `ValidateService` hook (wrong `/healthz` sha, missing headers, no HTTP 200) makes `ssm_deploy.sh` reinstall the
  previous release on that instance and fail the workflow (with `deploy_engine = "codedeploy"`, CodeDeploy redeploys the last good
  revision, also on a firing prod alarm).
- Manual: in OpsDeck, Releases, copy the short sha of a good release. Run the **Rollback** workflow with that sha and the environment.

## Spin an environment up or down
Run the **Terraform** workflow with `env=staging` (or `dev`) and `action=apply` or `destroy`. The janitor destroys dev and staging every
night at 00:00 IST in any case. Locally: `make up ENV=staging` / `make down ENV=staging`.

## Scaling demo (about 30 minutes, 1 to 1.5 extra instance-hours)
1. In prod, CPU: run `stress-ng --cpu 0 --timeout 600s` through SSM Session Manager or Run Command on the instance.
2. Watch OpsDeck, Scaling: capacity goes 1 to 2 or 3, then back to 1 within about 15 minutes of the load stopping.
3. If it does not scale back, set the ASG desired capacity to 1 (Terraform workflow apply on prod resets it).

## Rotate a secret
`printf '%s' "$NEW_VALUE" | scripts/put-secret.sh prod db_password` (or edit the parameter in the console), then redeploy the
current release so `load_environment_config.sh` reads it.

## "I see a charge"
1. Check the janitor's latest run summary: it lists non-prod instances, loose volumes, EIPs, load balancers and NAT gateways.
2. Billing, Bills: find the service. The usual culprits are a forgotten `enable_alb = true`, a dev/staging env left up, or more than
   750 instance-hours in a month.
3. Destroy what is not needed with the Terraform workflow. Never delete Terraform-managed resources by hand.

## Destroy everything
Terraform workflow `destroy` for dev, staging, prod, then shared. Finally, locally in `infra/bootstrap`, remove `prevent_destroy`
from the state bucket and run `terraform destroy`. Record a snapshot first if the portfolio site should keep showing data.
