#!/bin/bash
# Store an application secret in SSM Parameter Store (SecureString, standard tier).
# Standard-tier parameters and the AWS-managed aws/ssm key are free.
# Secret values are read from stdin so they never land in shell history.
#
# Usage: printf '%s' "$VALUE" | scripts/put-secret.sh <dev|staging|prod> <name>
#   e.g. scripts/put-secret.sh prod db_password   (then type the value, Ctrl-D)
#
# No AWS CLI? Create the same parameter in the console instead:
#   Systems Manager > Parameter Store > Create parameter
#   Name: /opsdeck/<env>/app/<name>   Tier: Standard   Type: SecureString   KMS key: alias/aws/ssm

set -euo pipefail

env_name="${1:?usage: put-secret.sh <dev|staging|prod> <name>}"
name="${2:?usage: put-secret.sh <dev|staging|prod> <name>}"

case "$env_name" in dev|staging|prod) ;; *) echo "env must be dev, staging or prod" >&2; exit 1 ;; esac
[[ "$name" =~ ^[a-z0-9_]+$ ]] || { echo "name must match [a-z0-9_]+" >&2; exit 1; }

value="$(cat)"
[[ -n "$value" ]] || { echo "empty value on stdin" >&2; exit 1; }

aws ssm put-parameter \
    --name "/opsdeck/${env_name}/app/${name}" \
    --type SecureString \
    --tier Standard \
    --overwrite \
    --value "$value" >/dev/null

echo "Stored /opsdeck/${env_name}/app/${name} (SecureString, standard tier)"
