#!/usr/bin/env bash
# One-time setup on the Linux server. Run with sudo:
#   sudo deploy/install.sh [folder]
# Given a folder holding the app's key pair (com.tesla.3p.public-key.pem and private-key.pem), and optionally an
# old H2 database (tesla-tracking.mv.db, imported into MongoDB on first start), those files are copied in before
# the first deploy, so prod keeps the key Tesla already knows. An application.properties in the folder (Tesla
# client ID and secret) becomes the config, unless one is already installed.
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

src=${1:-}
if [[ -n "$src" ]]; then
    pub=com.tesla.3p.public-key.pem
    priv=private-key.pem
    db=tesla-tracking.mv.db
    files=()
    if [[ -f "$src/$pub" && -f "$src/$priv" ]]; then
        files+=("$pub" "$priv")
    elif [[ -f "$src/$pub" || -f "$src/$priv" ]]; then
        echo "$src has only half of the key pair; it needs both $pub and $priv." >&2; exit 1
    fi
    [[ -f "$src/$db" ]] && files+=("$db")
    (( ${#files[@]} )) || { echo "$src has neither the key pair ($pub, $priv) nor $db." >&2; exit 1; }

    for f in "${files[@]}"; do
        if [[ -e "$root/data/$f" ]]; then
            echo "$root/data/$f already exists; not overwriting it. Remove it first if you mean to replace it." >&2
            exit 1
        fi
    done

    published="$repo_dir/docs/.well-known/appspecific/$pub"
    if [[ -f "$src/$pub" && -f "$published" ]] && ! cmp -s <(tr -d '\r' < "$src/$pub") <(tr -d '\r' < "$published"); then
        echo "Warning: $src/$pub doesn't match the key published in docs/. Tesla will reject the app until" >&2
        echo "         you copy it into docs/.well-known/appspecific/, push, and click Register again." >&2
    fi

    systemctl stop tesla-tracker-deploy.timer 2>/dev/null || true
    for f in "${files[@]}"; do
        install -o "$svc" -g "$svc" -m 600 "$src/$f" "$root/data/$f"
    done
    echo "Copied ${files[*]} from $src."
fi

if [[ ! -d "$root/checkout/.git" ]]; then
    # Clone over HTTPS (the repo is public), so no SSH key is needed.
    url=$(git -C "$repo_dir" remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#')
    sudo -u "$svc" git clone --quiet "$url" "$root/checkout"
fi

config="$root/config/application.properties"
if [[ ! -f "$config" && -n "$src" && -f "$src/application.properties" ]]; then
    install -o "$svc" -g "$svc" -m 600 "$src/application.properties" "$config"
    echo "Installed $config from $src."
elif [[ ! -f "$config" ]]; then
    install -o "$svc" -g "$svc" -m 600 "$repo_dir/config/application.properties.example" "$config"
    echo "Created $config. Fill in tesla.client-id and tesla.client-secret (sudo -u $svc nano $config)."
fi
chown "$svc:$svc" "$config"
chmod 600 "$config"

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
