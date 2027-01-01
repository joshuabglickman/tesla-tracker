#!/usr/bin/env bash
# Deploys the latest commit on origin/main to production, if it isn't deployed yet and GitHub has built its image.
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
    local waiting_file="$state/waiting-for"
    local images="$checkout/deploy/images.sh"

    # compose.prod.yaml runs the container as whoever runs this script (the deploy user).
    export TESLA_TRACKER_UID TESLA_TRACKER_GID
    TESLA_TRACKER_UID=$(id -u)
    TESLA_TRACKER_GID=$(id -g)

    # The sign-in to ghcr.io that all apps share. This app's image is public, so it would also work without.
    export DOCKER_CONFIG=/srv/deploy/.docker

    exec 9>"$state/deploy.lock"
    flock -n 9 || { echo "Another deploy is running."; return 0; }

    git -C "$checkout" fetch --quiet origin main
    local target deployed problem
    target=$(git -C "$checkout" rev-parse origin/main)
    deployed=$(cat "$deployed_file" 2>/dev/null || true)

    # Nothing new.
    if [[ "$target" == "$deployed" && "${1:-}" != "--force" ]] && "$images" have "$target"; then return 0; fi

    git -C "$checkout" reset --quiet --hard "$target"

    # GitHub needs a few minutes to build a new commit, so this is normal at first. Say so once, not every minute.
    if ! "$images" have "$target" && ! problem=$("$images" pull "$target" 2>&1); then
        if [[ "$target $problem" != "$(cat "$waiting_file" 2>/dev/null || true)" ]]; then
            echo "No image for ${target:0:12} yet; production keeps running the previous version. $problem"
            echo "$target $problem" > "$waiting_file"
        fi
        return 0
    fi

    echo "Deploying $(git -C "$checkout" log -1 --format='%h %s' "$target")"
    docker compose -p tesla-tracker-prod -f "$checkout/compose.prod.yaml" up -d --remove-orphans
    echo "$target" > "$deployed_file"
    rm -f "$waiting_file" "$state/failed-commit"

    docker image prune -f >/dev/null || true

    echo "Deployed ${target:0:12}."
}
main "$@"
exit
