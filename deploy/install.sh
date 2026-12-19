#!/usr/bin/env bash
# One-time setup on the Linux server: makes the deploy clone, the config and data folders,
# and a systemd user timer that runs auto-deploy.sh every minute. Safe to run again.
set -euo pipefail

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
state="$HOME/.local/share/tesla-tracker"
checkout="$state/checkout"
config="$HOME/.config/tesla-tracker/application.properties"
units="$HOME/.config/systemd/user"

mkdir -p "$state/data" "$(dirname "$config")" "$units"

if [[ ! -d "$checkout/.git" ]]; then
    # Clone over HTTPS (the repo is public) so the timer doesn't need your SSH key or agent.
    url=$(git -C "$repo_dir" remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#')
    git clone --quiet "$url" "$checkout"
fi

if [[ ! -f "$config" ]]; then
    cp "$repo_dir/config/application.properties.example" "$config"
    echo "Created $config. Fill in tesla.client-id and tesla.client-secret."
fi
chmod 600 "$config"

cat > "$units/tesla-tracker-deploy.service" <<UNIT
[Unit]
Description=Deploy Tesla Miles from origin/main
After=network-online.target docker.service

[Service]
Type=oneshot
ExecStart=/usr/bin/env bash $checkout/deploy/auto-deploy.sh
UNIT

cat > "$units/tesla-tracker-deploy.timer" <<UNIT
[Unit]
Description=Check for new Tesla Miles commits every minute

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
UNIT

# Keep the timer running when you're not signed in.
loginctl enable-linger "$USER" || echo "Couldn't enable linger; the timer only runs while you're signed in."

systemctl --user daemon-reload
systemctl --user enable --now tesla-tracker-deploy.timer
echo "Auto-deploy is on. Logs: journalctl --user -u tesla-tracker-deploy -f"
