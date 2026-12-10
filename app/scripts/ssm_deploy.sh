#!/bin/bash
# In-place deploy driven by SSM Run Command (used when CodeDeploy is not
# available, e.g. on an AWS Free plan account). It runs the same hooks in the
# same order as appspec.yml, and if any hook fails it reinstalls the previous
# release and exits non-zero, so the workflow marks the deploy as rolled back.
#
# Usage (as root): ssm_deploy.sh <bundle_dir> <sha>
#   bundle_dir: the unpacked app/ bundle (contains site/, nginx/, config/, scripts/)
#
# Releases are kept under /opt/opsdeck/releases/<sha>; /opt/opsdeck/current
# holds the sha that last passed validation.

set -euo pipefail
IFS=$'\n\t'

readonly RELEASES_DIR="/opt/opsdeck/releases"
readonly CURRENT_FILE="/opt/opsdeck/current"
readonly KEEP_RELEASES=5

log() { echo "[$(date -u +%H:%M:%S)] $*"; }

run_hooks() {
    local dir="$1"
    local hook
    for hook in validate_environment backup_current_deployment; do
        log "BeforeInstall: ${hook}.sh"
        bash "${dir}/scripts/${hook}.sh"
    done

    log "Install: copying files (appspec.yml 'files' section)"
    mkdir -p /var/www/html /opt/opsdeck/nginx /opt/opsdeck/config /opt/opsdeck/scripts
    cp -rT "${dir}/site" /var/www/html
    cp -rT "${dir}/nginx" /opt/opsdeck/nginx
    cp -rT "${dir}/config" /opt/opsdeck/config
    cp -rT "${dir}/scripts" /opt/opsdeck/scripts

    # appspec.yml 'permissions' section. nginx may not exist yet on a fresh
    # host; install_nginx.sh creates it, so chown again after it runs.
    find /opt/opsdeck/nginx /opt/opsdeck/config /opt/opsdeck/scripts -type f -exec chmod 640 {} +
    chmod 750 /opt/opsdeck/scripts/*.sh

    for hook in install_nginx load_environment_config apply_security_config; do
        log "AfterInstall: ${hook}.sh"
        bash "${dir}/scripts/${hook}.sh"
    done
    chown -R nginx:nginx /var/www/html
    find /var/www/html -type d -exec chmod 755 {} +
    find /var/www/html -type f -exec chmod 644 {} +

    log "ApplicationStart: start_nginx.sh"
    bash "${dir}/scripts/start_nginx.sh"

    # Hooks run from the release dir, like CodeDeploy runs them from its
    # archive, so validate_deployment.sh finds ../site/healthz.json.
    log "ValidateService: validate_deployment.sh"
    bash "${dir}/scripts/validate_deployment.sh"
}

prune_releases() {
    local keep
    keep=$(cat "$CURRENT_FILE" 2>/dev/null || true)
    find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' | sort -rn |
        tail -n +"$((KEEP_RELEASES + 1))" | cut -d' ' -f2 | while read -r old; do
            [[ "$old" == "$keep" ]] || rm -rf "${RELEASES_DIR:?}/${old}"
        done
}

main() {
    local bundle="$1" sha="$2"
    [[ "$sha" =~ ^[0-9a-f]{7}$ ]] || { log "bad sha: $sha"; exit 2; }
    [[ $EUID -eq 0 ]] || { log "must run as root"; exit 2; }

    mkdir -p "$RELEASES_DIR"
    rm -rf "${RELEASES_DIR:?}/${sha}"
    cp -a "$bundle" "${RELEASES_DIR}/${sha}"

    local previous
    previous=$(cat "$CURRENT_FILE" 2>/dev/null || true)
    log "Deploying ${sha} (previous: ${previous:-none})"

    if (run_hooks "${RELEASES_DIR}/${sha}"); then
        echo "$sha" > "$CURRENT_FILE"
        prune_releases
        log "DEPLOY_RESULT=Succeeded sha=${sha}"
        return 0
    fi

    log "Deploy of ${sha} failed"
    if [[ -n "$previous" && "$previous" != "$sha" && -d "${RELEASES_DIR}/${previous}" ]]; then
        log "Rolling back to ${previous}"
        if (run_hooks "${RELEASES_DIR}/${previous}"); then
            log "DEPLOY_RESULT=RolledBack sha=${sha} restored=${previous}"
        else
            log "DEPLOY_RESULT=RollbackFailed sha=${sha} previous=${previous}"
        fi
    else
        log "DEPLOY_RESULT=Failed sha=${sha} (no previous release to restore)"
    fi
    exit 1
}

main "$@"
