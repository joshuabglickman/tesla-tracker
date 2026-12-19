#!/usr/bin/env bash
# Deploys the latest commit on origin/main to production, if it isn't deployed yet.
# Run every minute by the tesla-tracker-deploy systemd user timer (see deploy/install.sh).
# Works in its own clone (~/.local/share/tesla-tracker/checkout), never in your working copy.
#
# The whole script is in a function so bash has read all of it before `git reset` can rewrite this file.
main() {
    set -euo pipefail

    local state="$HOME/.local/share/tesla-tracker"
    local checkout="$state/checkout"
    local deployed_file="$state/deployed-commit"
    local failed_file="$state/failed-commit"

    exec 9>"$state/deploy.lock"
    flock -n 9 || { echo "Another deploy is running."; return 0; }

    git -C "$checkout" fetch --quiet origin main
    local target deployed failed
    target=$(git -C "$checkout" rev-parse origin/main)
    deployed=$(cat "$deployed_file" 2>/dev/null || true)
    failed=$(cat "$failed_file" 2>/dev/null || true)

    # Nothing new, or this commit already failed to build (wait for the next one).
    if [[ "$target" == "$deployed" && "${1:-}" != "--force" ]]; then return 0; fi
    if [[ "$target" == "$failed" && "${1:-}" != "--force" ]]; then return 0; fi

    echo "Deploying $(git -C "$checkout" log -1 --format='%h %s' "$target")"
    git -C "$checkout" reset --quiet --hard "$target"

    if ! docker build -t tesla-tracker:prod -t "tesla-tracker:${target:0:12}" "$checkout"; then
        echo "$target" > "$failed_file"
        echo "Build failed for ${target:0:12}; production keeps running the previous version." >&2
        return 1
    fi

    docker compose -p tesla-tracker-prod -f "$checkout/compose.prod.yaml" up -d --remove-orphans
    echo "$target" > "$deployed_file"
    rm -f "$failed_file"

    # Keep the 3 most recent commit-tagged images for rollback.
    docker images tesla-tracker --format '{{.Tag}}' | grep -Ev '^(prod|<none>)$' | tail -n +4 \
        | xargs -r -I{} docker rmi "tesla-tracker:{}" >/dev/null || true
    docker image prune -f >/dev/null || true

    echo "Deployed ${target:0:12}."
}
main "$@"
exit
