#!/usr/bin/env bash
# The production image. GitHub builds it once per commit on main (.github/workflows/images.yml) and keeps it on ghcr.io,
# public like this repo. Baltimore (auto-deploy.sh) and Bangor (deploy/standby/tesla/bangor-app.sh in the zen-coffee repo) both get
# it with this.
#   deploy/images.sh have <commit>   succeeds if tesla-tracker:prod here is GitHub's build of that commit
#   deploy/images.sh pull <commit>   makes it so; fails, changing nothing, if GitHub hasn't published it yet
set -euo pipefail
cmd=${1:-} commit=${2:-}
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "usage: $0 have|pull <full commit id>" >&2; exit 2; }
remote=ghcr.io/joshuabglickman/tesla-tracker:$commit
case "$cmd" in
    have)
        built=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' \
            tesla-tracker:prod 2>/dev/null) || exit 1
        [[ $built == "$commit" ]] ;;
    pull)
        docker pull -q "$remote" >/dev/null
        docker tag "$remote" tesla-tracker:prod
        docker rmi "$remote" >/dev/null ;; # without its own tag, it can be cleaned up after the next deploy
    *) echo "usage: $0 have|pull <full commit id>" >&2; exit 2 ;;
esac
