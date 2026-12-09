#!/bin/bash
# Environment configuration loader. CodeDeploy hook: AfterInstall (runorder 2).
#
# 1. Works out which environment this instance belongs to, from (in order):
#    the first argument, $OPSDECK_ENV, or the instance's own `Environment` tag
#    (instance metadata tags are enabled by the Terraform launch template).
# 2. Loads non-secret settings from /opt/opsdeck/config/<env>.env.
# 3. Loads secrets from SSM Parameter Store (SecureString, path /opsdeck/<env>/app/)
#    into /opt/opsdeck/run/secrets.env (root-only, mode 600). Secrets are never
#    stored in the repository (plan.md audit finding A1).
# 4. Renders the per-environment Nginx settings.
#
# Usage: load_environment_config.sh [dev|staging|prod]

set -euo pipefail
IFS=$'\n\t'

readonly OPSDECK_HOME="${OPSDECK_HOME:-/opt/opsdeck}"
readonly CONFIG_DIR="${OPSDECK_HOME}/config"
readonly RUN_DIR="${OPSDECK_HOME}/run"
readonly NGINX_CONF_DIR="${NGINX_CONF_DIR:-/etc/nginx/conf.d}"
readonly NGINX_OPSDECK_DIR="${NGINX_OPSDECK_DIR:-/etc/nginx/opsdeck}"
readonly LOG_FILE="${LOG_FILE:-/var/log/opsdeck/environment-config.log}"
readonly IMDS="http://169.254.169.254/latest"

log() {
    local level="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" | tee -a "$LOG_FILE" >&2
}

normalise_env() {
    case "$1" in
        dev|development) echo "dev" ;;
        staging|stage|preprod) echo "staging" ;;
        prod|production) echo "prod" ;;
        *) return 1 ;;
    esac
}

imds_token() {
    curl -sf -X PUT "${IMDS}/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 60" --connect-timeout 2 || true
}

detect_env() {
    local requested="${1:-${OPSDECK_ENV:-}}"
    if [[ -z "$requested" ]]; then
        local token
        token="$(imds_token)"
        if [[ -n "$token" ]]; then
            requested="$(curl -sf -H "X-aws-ec2-metadata-token: ${token}" \
                "${IMDS}/meta-data/tags/instance/Environment" --connect-timeout 2 || true)"
        fi
    fi
    if [[ -z "$requested" ]]; then
        log ERROR "Cannot determine environment: pass dev|staging|prod, set OPSDECK_ENV, or tag the instance with Environment"
        exit 1
    fi
    if ! ENV_NAME="$(normalise_env "$requested")"; then
        log ERROR "Invalid environment '${requested}'. Valid: dev, staging, prod"
        exit 1
    fi
    readonly ENV_NAME
}

load_settings() {
    local env_file="${CONFIG_DIR}/${ENV_NAME}.env"
    if [[ ! -f "$env_file" ]]; then
        log ERROR "Environment file not found: ${env_file}"
        exit 1
    fi
    log INFO "Loading settings from ${env_file}"
    set -a
    # shellcheck source=/dev/null
    source "$env_file"
    set +a
}

load_secrets() {
    local path="/opsdeck/${ENV_NAME}/app/"
    local out="${RUN_DIR}/secrets.env"
    install -d -m 700 "$RUN_DIR"

    if ! command -v aws >/dev/null 2>&1; then
        log WARNING "aws CLI not found on instance; skipping SSM secrets"
        return 0
    fi

    log INFO "Reading SecureString parameters under ${path}"
    local tmp
    tmp="$(mktemp "${RUN_DIR}/secrets.XXXXXX")"
    chmod 600 "$tmp"
    # Output: one "NAME<TAB>VALUE" line per parameter. Names become upper-case env vars.
    if aws ssm get-parameters-by-path --path "$path" --with-decryption --recursive \
        --query 'Parameters[].[Name,Value]' --output text >"${tmp}.raw" 2>>"$LOG_FILE"; then
        while IFS=$'\t' read -r name value; do
            [[ -z "$name" ]] && continue
            local key
            key="$(basename "$name" | tr '[:lower:]-' '[:upper:]_')"
            printf '%s=%q\n' "$key" "$value" >>"$tmp"
        done <"${tmp}.raw"
        rm -f "${tmp}.raw"
        mv -f "$tmp" "$out"
        log INFO "Wrote $(wc -l <"$out") secret(s) to ${out} (values not logged)"
    else
        rm -f "$tmp" "${tmp}.raw"
        log WARNING "Could not read ${path} from SSM (no parameters yet, or no permission). Continuing without secrets."
    fi
}

render_nginx() {
    if [[ ! -d "$NGINX_CONF_DIR" ]]; then
        log WARNING "${NGINX_CONF_DIR} not found; skipping Nginx rendering"
        return 0
    fi
    install -d -m 755 "$NGINX_OPSDECK_DIR"

    local rate="${RATE_LIMIT_REQUESTS_PER_SECOND:-10}"
    local keepalive="${NGINX_KEEPALIVE_TIMEOUT:-30}"
    [[ "$rate" =~ ^[0-9]+$ ]] || { log ERROR "RATE_LIMIT_REQUESTS_PER_SECOND must be an integer"; exit 1; }
    [[ "$keepalive" =~ ^[0-9]+$ ]] || { log ERROR "NGINX_KEEPALIVE_TIMEOUT must be an integer"; exit 1; }

    # http context: the rate-limit zone (always defined so app.conf stays valid).
    cat >"${NGINX_CONF_DIR}/environment.conf" <<EOF
# Rendered by load_environment_config.sh for env=${ENV_NAME}. Do not edit.
limit_req_zone \$binary_remote_addr zone=req_limit:10m rate=${rate}r/s;
EOF

    # server context: keepalive, rate limiting on/off, error log level.
    local log_level
    case "${APP_LOG_LEVEL:-error}" in
        debug|info|notice|error) log_level="${APP_LOG_LEVEL}" ;;
        warn|warning) log_level="warn" ;;
        *) log_level="error" ;;
    esac
    {
        echo "# Rendered by load_environment_config.sh for env=${ENV_NAME}. Do not edit."
        echo "keepalive_timeout ${keepalive};"
        echo "error_log /var/log/nginx/error.log ${log_level};"
        if [[ "${RATE_LIMITING_ENABLED:-false}" == "true" ]]; then
            echo "limit_req zone=req_limit burst=$((rate * 2)) nodelay;"
        fi
    } >"${NGINX_OPSDECK_DIR}/env-server.inc"

    chmod 644 "${NGINX_CONF_DIR}/environment.conf" "${NGINX_OPSDECK_DIR}/env-server.inc"
    echo "$ENV_NAME" >"${OPSDECK_HOME}/ENVIRONMENT"
    log INFO "Rendered Nginx settings: rate=${rate}r/s limiting=${RATE_LIMITING_ENABLED:-false} keepalive=${keepalive}s log=${log_level}"
}

main() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        echo "Usage: $0 [dev|staging|prod]"
        exit 0
    fi
    mkdir -p "$(dirname "$LOG_FILE")"
    log INFO "=== ENVIRONMENT CONFIG LOADER STARTED ==="
    detect_env "${1:-}"
    log INFO "Environment: ${ENV_NAME}"
    load_settings
    load_secrets
    render_nginx
    log INFO "=== ENVIRONMENT CONFIG LOADER COMPLETED ==="
}

main "$@"
