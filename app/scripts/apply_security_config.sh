#!/bin/bash
# Apply Nginx security and site configuration. CodeDeploy hook: AfterInstall (runorder 3).
# Installs security.conf (http context) and app.conf (server blocks) from
# /opt/opsdeck/nginx, fixes web-root ownership and validates with `nginx -t`.

set -euo pipefail
IFS=$'\n\t'

readonly OPSDECK_HOME="${OPSDECK_HOME:-/opt/opsdeck}"
readonly SRC_DIR="${OPSDECK_HOME}/nginx"
readonly NGINX_CONF_DIR="/etc/nginx/conf.d"
readonly NGINX_OPSDECK_DIR="/etc/nginx/opsdeck"
readonly WEB_ROOT="/var/www/html"
readonly LOG_FILE="/var/log/opsdeck/apply-security-config.log"

log() {
    local level="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" | tee -a "$LOG_FILE" >&2
}

install_conf() {
    local src="$1" dest="$2"
    if [[ ! -f "$src" ]]; then
        log ERROR "Missing ${src}"
        exit 1
    fi
    install -m 644 "$src" "$dest"
    log INFO "Installed ${dest}"
}

web_user() {
    # Amazon Linux 2023 / RHEL: nginx. Debian/Ubuntu: www-data.
    if id nginx >/dev/null 2>&1; then echo nginx
    elif id www-data >/dev/null 2>&1; then echo www-data
    else echo root
    fi
}

main() {
    mkdir -p "$(dirname "$LOG_FILE")" "$NGINX_CONF_DIR" "$NGINX_OPSDECK_DIR"
    log INFO "=== APPLY SECURITY CONFIGURATION STARTED ==="

    install_conf "${SRC_DIR}/security.conf" "${NGINX_CONF_DIR}/security.conf"
    install_conf "${SRC_DIR}/app.conf" "${NGINX_CONF_DIR}/app.conf"

    # env-server.inc is rendered by load_environment_config.sh. Make sure it
    # exists so `nginx -t` never fails on a missing include.
    [[ -f "${NGINX_OPSDECK_DIR}/env-server.inc" ]] || echo "# placeholder" >"${NGINX_OPSDECK_DIR}/env-server.inc"
    [[ -f "${NGINX_CONF_DIR}/environment.conf" ]] || \
        echo 'limit_req_zone $binary_remote_addr zone=req_limit:10m rate=10r/s;' >"${NGINX_CONF_DIR}/environment.conf"

    local user
    user="$(web_user)"
    if [[ -d "$WEB_ROOT" ]]; then
        chown -R "${user}:${user}" "$WEB_ROOT"
        find "$WEB_ROOT" -type d -exec chmod 755 {} +
        find "$WEB_ROOT" -type f -exec chmod 644 {} +
        log INFO "Web root ownership set to ${user}"
    fi

    if command -v nginx >/dev/null 2>&1; then
        nginx -t 2>&1 | tee -a "$LOG_FILE"
        log INFO "nginx -t passed"
    fi
    log INFO "=== APPLY SECURITY CONFIGURATION COMPLETED ==="
}

main "$@"
