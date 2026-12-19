#!/usr/bin/env bash
# One-time setup on the Linux server. Run with sudo:
#   sudo deploy/install.sh [path/to/backup/data]
# Given a backup of the app's data/ folder, it is copied in before the first deploy.
# Creates the tesla-tracker system user, /srv/tesla-tracker (config, data and the deploy clone),
# and a systemd timer that runs auto-deploy.sh every minute as that user. Safe to run again.
# None of it lives in a login account's home folder, so deleting a login user leaves it alone.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $0" >&2; exit 1; }

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
svc=tesla-tracker
root=/srv/tesla-tracker

if ! id "$svc" &>/dev/null; then
    useradd --system --home-dir "$root" --no-create-home --shell /usr/sbin/nologin "$svc"
fi
# Needed to build images and run the container.
usermod -aG docker "$svc"

install -d -o "$svc" -g "$svc" -m 750 "$root" "$root/data" "$root/config"

backup=${1:-}
if [[ -n "$backup" ]]; then
    [[ -f "$backup/tesla-tracking.mv.db" ]] || { echo "No tesla-tracking.mv.db in $backup" >&2; exit 1; }
    if [[ -n "$(ls -A "$root/data")" ]]; then
        echo "$root/data isn't empty; not overwriting it with $backup" >&2; exit 1
    fi
    systemctl stop tesla-tracker-deploy.timer 2>/dev/null || true
    cp -a "$backup/." "$root/data/"
    chown -R "$svc:$svc" "$root/data"
    chmod -R go-rwx "$root/data"
    echo "Restored data from $backup."
fi

if [[ ! -d "$root/checkout/.git" ]]; then
    # Clone over HTTPS (the repo is public), so no SSH key is needed.
    url=$(git -C "$repo_dir" remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#')
    sudo -u "$svc" git clone --quiet "$url" "$root/checkout"
fi

config="$root/config/application.properties"
if [[ ! -f "$config" ]]; then
    install -o "$svc" -g "$svc" -m 600 "$repo_dir/config/application.properties.example" "$config"
    echo "Created $config. Fill in tesla.client-id and tesla.client-secret (sudo -u $svc nano $config)."
fi

cat > /etc/systemd/system/tesla-tracker-deploy.service <<UNIT
[Unit]
Description=Deploy Tesla Miles from origin/main
After=network-online.target docker.service
Wants=network-online.target

[Service]
Type=oneshot
User=$svc
Group=$svc
Environment=HOME=$root
ExecStart=/usr/bin/env bash $root/checkout/deploy/auto-deploy.sh
UNIT

cat > /etc/systemd/system/tesla-tracker-deploy.timer <<UNIT
[Unit]
Description=Check for new Tesla Miles commits every minute

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now tesla-tracker-deploy.timer
echo "Auto-deploy is on. Logs: journalctl -u tesla-tracker-deploy -f"
