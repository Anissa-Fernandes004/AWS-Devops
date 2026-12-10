#!/bin/bash
# Deployment validation. Hook: ValidateService.
# A non-zero exit fails the deployment: ssm_deploy.sh reinstalls the previous
# release (or, with CodeDeploy, the deployment group's auto-rollback does).
#
# Checks: Nginx active, HTTP 200 with an <html> marker, security headers present,
# and /healthz reporting the sha of THIS bundle (proves the new files are live).

set -euo pipefail
IFS=$'\n\t'

readonly LOG_FILE="/var/log/opsdeck/deployment-validation.log"
readonly TARGET_URL="http://127.0.0.1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly BUNDLE_HEALTH="${SCRIPT_DIR}/../site/healthz.json"
readonly MAX_RETRIES=10
readonly RETRY_INTERVAL=3

log() {
    local level="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" | tee -a "$LOG_FILE" >&2
}

fail() {
    log ERROR "$*"
    exit 1
}

json_sha() {
    # Extract "sha":"..." without needing jq.
    sed -n 's/.*"sha"[[:space:]]*:[[:space:]]*"\([0-9a-zA-Z._-]*\)".*/\1/p' | head -n1
}

check_service() {
    systemctl is-active --quiet nginx || fail "Nginx service is not active"
    log INFO "Nginx service is active"
}

check_http() {
    local code=""
    for attempt in $(seq 1 "$MAX_RETRIES"); do
        code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 3 "${TARGET_URL}/" || echo 000)"
        if [[ "$code" == "200" ]]; then
            log INFO "HTTP 200 on attempt ${attempt}"
            break
        fi
        log WARNING "Attempt ${attempt}/${MAX_RETRIES}: HTTP ${code}"
        sleep "$RETRY_INTERVAL"
    done
    [[ "$code" == "200" ]] || fail "Site did not return HTTP 200 (last: ${code})"

    curl -s --connect-timeout 5 "${TARGET_URL}/" | grep -qi "<html" || fail "Response has no <html> marker"
    log INFO "HTML marker found"
}

check_headers() {
    # "nginx reload" is asynchronous: old workers keep answering with the old
    # config for a moment, so retry before declaring a header missing.
    local headers missing=""
    for attempt in $(seq 1 "$MAX_RETRIES"); do
        headers="$(curl -s -I --connect-timeout 5 "${TARGET_URL}/")"
        missing=""
        for h in X-Content-Type-Options X-Frame-Options Content-Security-Policy; do
            grep -qi "^${h}:" <<<"$headers" || missing="${missing} ${h}"
        done
        if [[ -z "$missing" ]]; then
            log INFO "Security headers present (attempt ${attempt})"
            return 0
        fi
        log WARNING "Attempt ${attempt}/${MAX_RETRIES}: missing${missing}"
        sleep "$RETRY_INTERVAL"
    done
    fail "Missing security header(s):${missing}"
}

check_healthz() {
    local expected actual
    if [[ ! -f "$BUNDLE_HEALTH" ]]; then
        log WARNING "Bundle has no site/healthz.json; skipping sha check"
        return 0
    fi
    expected="$(json_sha <"$BUNDLE_HEALTH")"
    [[ -n "$expected" ]] || fail "Could not read sha from bundle healthz.json"
    for _ in $(seq 1 "$MAX_RETRIES"); do
        actual="$(curl -s --connect-timeout 3 "${TARGET_URL}/healthz" | json_sha)"
        [[ "$actual" == "$expected" ]] && break
        sleep "$RETRY_INTERVAL"
    done
    [[ "$actual" == "$expected" ]] || fail "/healthz sha '${actual}' != bundle sha '${expected}'"
    log INFO "/healthz reports expected sha ${expected}"
}

main() {
    mkdir -p "$(dirname "$LOG_FILE")"
    log INFO "=== DEPLOYMENT VALIDATION STARTED ==="
    check_service
    check_http
    check_headers
    check_healthz
    log INFO "=== ALL DEPLOYMENT VALIDATION CHECKS PASSED ==="
}

main "$@"
