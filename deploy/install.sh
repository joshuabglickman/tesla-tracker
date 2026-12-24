#!/usr/bin/env bash
# One-time setup on the Linux server. Run with sudo:
#   sudo deploy/install.sh [folder]
# Given a folder holding the app's key pair (com.tesla.3p.public-key.pem and private-key.pem), and optionally an
# old H2 database (tesla-tracking.mv.db, imported into MongoDB on first start), those files are copied in before
# the first deploy, so prod keeps the key Tesla already knows. An application.properties in the folder (Tesla
# client ID and secret) becomes the config, unless one is already installed.
# Uses the `deploy` system user shared by every app on this server and /srv/deploy/tesla-tracker (config, data and
# the deploy clone). An earlier install in /srv/tesla-tracker is moved over: its files are copied, and the old folder
# is kept. If the app doesn't come up from the new folder, the old setup is put back. Sets up
# a systemd timer that runs auto-deploy.sh every minute as that user. Safe to run again.
# None of it lives in a login account's home folder, so deleting a login user leaves it alone.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo: sudo $0" >&2; exit 1; }

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
svc=deploy
base=/srv/deploy
root=$base/tesla-tracker
old=/srv/tesla-tracker
unit=/etc/systemd/system/tesla-tracker-deploy.service

if ! id "$svc" &>/dev/null; then
    useradd --system --home-dir "$base" --no-create-home --shell /usr/sbin/nologin "$svc"
fi
# Needed to build images and run the container.
usermod -aG docker "$svc"

install -d -o "$svc" -g "$svc" -m 750 "$base" "$root" "$root/data" "$root/config"

moving=
if [[ -f "$old/config/application.properties" && ! -f "$root/config/application.properties" ]]; then
    [[ -z "${1:-}" ]] || { echo "Move the existing install first: run this again without a folder." >&2; exit 1; }
    moving=yes
    saved_unit=$(mktemp); cp "$unit" "$saved_unit"
    put_back() {
        local rc=$?
        trap - EXIT
        set +e
        if (( rc != 0 )); then
            echo "The move failed; putting the old setup back." >&2
            systemctl stop tesla-tracker-deploy.timer tesla-tracker-deploy.service
            cp "$saved_unit" "$unit"; systemctl daemon-reload
            rm -f "$root/config/application.properties"
            (cd / && sudo -u tesla-tracker env HOME="$old" bash "$old/checkout/deploy/auto-deploy.sh" --force) >&2
            systemctl start tesla-tracker-deploy.timer
        fi
        rm -f "$saved_unit"
        exit "$rc"
    }
    trap put_back EXIT
    systemctl stop tesla-tracker-deploy.timer
    while [[ "$(systemctl is-active tesla-tracker-deploy.service)" == activating ]]; do sleep 1; done
    docker stop tesla-tracker-prod-app-1 >/dev/null
    cp -a "$old/data/." "$root/data/"
    if [[ -d "$old/backups" ]]; then cp -a "$old/backups" "$root/"; chown -R "$svc:$svc" "$root/backups"; fi
    chown -R "$svc:$svc" "$root/data"
    install -o "$svc" -g "$svc" -m 600 "$old/config/application.properties" "$root/config/application.properties"
    echo "Copied the settings and data from $old."
fi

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
    (cd / && sudo -u "$svc" env HOME="$root" git clone --quiet "$url" "$root/checkout")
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
if [[ -n "$moving" ]]; then
    (cd / && sudo -u "$svc" env HOME="$root" bash "$root/checkout/deploy/auto-deploy.sh" --force)
    for i in $(seq 45); do
        curl -fs -o /dev/null -m 3 http://127.0.0.1:8081/ && break
        (( i < 45 )) || { echo "The app isn't answering on port 8081." >&2; exit 1; }
        sleep 2
    done
    echo "Running from $root. The old folder $old is no longer used; delete it once you're happy."
fi
systemctl enable --now tesla-tracker-deploy.timer
echo "Auto-deploy is on. Logs: journalctl -u tesla-tracker-deploy -f"
