#!/usr/bin/env bash
# Backs up production's MongoDB to /srv/tesla-tracker/backups, deleting this script's own backups once they are
# older than KEEP_DAYS (default 30). Run as the tesla-tracker user:
#   sudo -u tesla-tracker /srv/tesla-tracker/checkout/deploy/backup.sh
# Restore one with deploy/restore.sh.
set -euo pipefail
umask 077
dir=/srv/tesla-tracker/backups
mkdir -p "$dir"

out="$dir/tesla-miles-$(date -u +%Y%m%dT%H%M%SZ).archive.gz"
trap 'rm -f "$out.partial"' EXIT
docker exec tesla-tracker-prod-mongo-1 mongodump --quiet --db tesla-miles --archive --gzip > "$out.partial"
gzip -t "$out.partial"
mv "$out.partial" "$out"
find "$dir" -name 'tesla-miles-*.archive.gz' -mtime "+${KEEP_DAYS:-30}" -delete
echo "Saved $out ($(du -h "$out" | cut -f1))"
