#!/usr/bin/env bash
# Backs up production's MongoDB to /srv/deploy/tesla-tracker/backups, deleting this script's own backups once they
# are older than KEEP_DAYS (default 30). Only for the app's own MongoDB container; the
# shared replica set has its own nightly backups. Run as the deploy user:
#   sudo -u deploy /srv/deploy/tesla-tracker/checkout/deploy/backup.sh
# Restore one with deploy/restore.sh.
set -euo pipefail
umask 077
if docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' tesla-tracker-prod-app-1 2>/dev/null | grep -q '^MONGODB_URI=.*replicaSet='; then
    echo "The app now uses the shared replica set. Use deploy/mongo/backup.sh in the zen-coffee repo instead." >&2
    exit 1
fi
dir=/srv/deploy/tesla-tracker/backups
mkdir -p "$dir"

out="$dir/tesla-miles-$(date -u +%Y%m%dT%H%M%SZ).archive.gz"
trap 'rm -f "$out.partial"' EXIT
docker exec tesla-tracker-prod-mongo-1 mongodump --quiet --db tesla-miles --archive --gzip > "$out.partial"
gzip -t "$out.partial"
mv "$out.partial" "$out"
find "$dir" -name 'tesla-miles-*.archive.gz' -mtime "+${KEEP_DAYS:-30}" -delete
echo "Saved $out ($(du -h "$out" | cut -f1))"
