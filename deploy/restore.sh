#!/usr/bin/env bash
# Replaces production's MongoDB data with a backup made by deploy/backup.sh. The app is stopped meanwhile so it
# doesn't write halfway through, and started again afterwards. Run as the tesla-tracker user:
#   sudo -u tesla-tracker /srv/tesla-tracker/checkout/deploy/restore.sh /srv/tesla-tracker/backups/<file>
set -euo pipefail
file="${1:?usage: restore.sh /srv/tesla-tracker/backups/<file>.archive.gz}"
gzip -t "$file"
read -r -p "Replace everything in the tesla-miles database with $file? [y/N] " answer
[[ "$answer" == [yY] ]] || exit 1

docker stop tesla-tracker-prod-app-1 >/dev/null
trap 'docker start tesla-tracker-prod-app-1 >/dev/null' EXIT
docker exec -i tesla-tracker-prod-mongo-1 mongorestore --quiet --drop --nsInclude 'tesla-miles.*' --archive --gzip < "$file"
docker exec tesla-tracker-prod-mongo-1 mongosh --quiet tesla-miles --eval \
  'db.getCollectionNames().sort().forEach(c => print(c + ": " + db.getCollection(c).countDocuments()))'
