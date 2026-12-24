#!/usr/bin/env bash
# Deploys the latest commit on origin/main to production, if it isn't deployed yet.
# Run every minute as the shared `deploy` system user by the tesla-tracker-deploy systemd timer (see deploy/install.sh).
# Works in its own clone (/srv/deploy/tesla-tracker/checkout), never in anyone's working copy.
#
# The whole script is in a function so bash has read all of it before `git reset` can rewrite this file.
main() {
    set -euo pipefail

    # The folder holding this clone: /srv/deploy/tesla-tracker (or /srv/tesla-tracker before install.sh moves it).
    local state
    state=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
    export TESLA_TRACKER_HOME=$state
    local checkout="$state/checkout"
    local deployed_file="$state/deployed-commit"
    local failed_file="$state/failed-commit"

    # compose.prod.yaml runs the container as whoever runs this script (the deploy user).
    export TESLA_TRACKER_UID TESLA_TRACKER_GID
    TESLA_TRACKER_UID=$(id -u)
    TESLA_TRACKER_GID=$(id -g)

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

    if ! docker build -t tesla-tracker:prod "$checkout"; then
        echo "$target" > "$failed_file"
        echo "Build failed for ${target:0:12}; production keeps running the previous version." >&2
        return 1
    fi

    docker compose -p tesla-tracker-prod -f "$checkout/compose.prod.yaml" up -d --remove-orphans
    echo "$target" > "$deployed_file"
    rm -f "$failed_file"

    docker image prune -f >/dev/null || true

    echo "Deployed ${target:0:12}."
}
main "$@"
exit
