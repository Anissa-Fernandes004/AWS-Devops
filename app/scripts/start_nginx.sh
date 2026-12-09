#!/bin/bash
# Start or reload Nginx. CodeDeploy hook: ApplicationStart.
# Zero-downtime (plan.md audit A5): if Nginx is already running it is reloaded,
# never stopped, so in-flight requests are served by the old workers.

set -euo pipefail
IFS=$'\n\t'

readonly LOG_FILE="/var/log/opsdeck/nginx-start.log"

log() {
    local level="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" | tee -a "$LOG_FILE" >&2
}

main() {
    mkdir -p "$(dirname "$LOG_FILE")"
    log INFO "=== NGINX START STARTED ==="

    nginx -t 2>&1 | tee -a "$LOG_FILE"

    if systemctl is-active --quiet nginx; then
        log INFO "Nginx is running: reloading configuration"
        systemctl reload nginx
    else
        log INFO "Nginx is not running: enabling and starting"
        systemctl enable --now nginx
    fi

    for attempt in 1 2 3 4 5; do
        if curl -sf -o /dev/null --connect-timeout 2 http://127.0.0.1/; then
            log INFO "Nginx answers on :80 (attempt ${attempt})"
            log INFO "=== NGINX START COMPLETED ==="
            exit 0
        fi
        sleep 2
    done

    log ERROR "Nginx did not answer on :80"
    systemctl status nginx --no-pager | tee -a "$LOG_FILE" || true
    exit 1
}

main "$@"
