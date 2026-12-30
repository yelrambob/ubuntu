#!/bin/bash
# sudo bash ~/ubuntu/full_server_setup.sh            (reads ~/server.env)
# sudo bash ~/ubuntu/full_server_setup.sh --check    (check settings only)
#
############################################
# Full home-server setup, one script
############################################
# Reads your settings and logins from ~/server.env (copy server.env.example
# there and fill it in — see the top of the README), then:
#   1. runs server_setup.sh: tools, SSH, firewall, fail2ban, auto-updates,
#      Docker, Tailscale, never sleep
#   2. installs your shell files (.bashrc, aliases, lsn, pullgit, ...)
#   3. adds your SSH public key(s), optionally turns off password logins
#   4. writes and starts the docker stacks:
#        ~/docker/media-stack : gluetun (VPN) + qBittorrent (+ Prowlarr,
#                               Sonarr, Radarr if ENABLE_ARR=1), all
#                               going through the VPN
#        ~/plex               : Plex
#        ~/pihole             : Pi-hole
#   5. checks that qBittorrent's internet really goes through the VPN
# Safe to re-run. A stack that already has a docker-compose.yml is NOT
# overwritten (it's just started) unless you pass --overwrite, which keeps a
# .bak copy of the old file.

set -e

CHECK_ONLY=0; SKIP_BASE=0; OVERWRITE=0; NO_START=0; CONFIG=""

usage() {
  cat <<EOF
Usage: sudo bash full_server_setup.sh [options] [path/to/server.env]
  (no path)     use ~/server.env, creating it from the example if missing
  --check       check the settings file and show what would be done; change nothing
  --skip-base   skip server_setup.sh (tools, Tailscale, firewall, Docker)
  --overwrite   replace existing docker-compose.yml files (old ones kept as .bak-*)
  --no-start    write the docker files but don't start the containers
  -h, --help    show this help
EOF
}

for arg in "$@"; do
  case $arg in
    --check) CHECK_ONLY=1 ;;
    --skip-base) SKIP_BASE=1 ;;
    --overwrite) OVERWRITE=1 ;;
    --no-start) NO_START=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "Unknown option: $arg" >&2; usage; exit 1 ;;
    *) CONFIG=$arg ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  echo "Run this with sudo:  sudo bash $0 $*" >&2
  exit 1
fi

step() { echo; echo "==> $*"; }
warn() { echo "  ⚠️  $*" >&2; }
die()  { echo "❌ $*" >&2; exit 1; }

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")
RAW=https://raw.githubusercontent.com/yelrambob/ubuntu/main

# A companion script from this repo: next to this one, or downloaded.
repo_script() {
  if [[ -n $SCRIPT_DIR && -f $SCRIPT_DIR/$1 ]]; then
    echo "$SCRIPT_DIR/$1"
  else
    local tmp; tmp=$(mktemp --suffix=".$1")
    curl -fsSL "$RAW/$1" -o "$tmp" || die "Couldn't find or download $1"
    chmod 755 "$tmp"; echo "$tmp"
  fi
}

# ---- Find and load the settings file ---------------------------------------
CALLER=${SUDO_USER:-root}
CALLER_HOME=$(getent passwd "$CALLER" | cut -d: -f6)
if [[ -z $CONFIG ]]; then
  if [[ -f $CALLER_HOME/server.env ]]; then CONFIG=$CALLER_HOME/server.env
  elif [[ -n $SCRIPT_DIR && -f $SCRIPT_DIR/server.env ]]; then CONFIG=$SCRIPT_DIR/server.env
  else
    CONFIG=$CALLER_HOME/server.env
    cp "$(repo_script server.env.example)" "$CONFIG"
    chown "$CALLER": "$CONFIG"; chmod 600 "$CONFIG"
    echo "Created $CONFIG from the example."
    echo "Fill in your settings and logins, then run this again:"
    echo "  nano $CONFIG"
    echo "  sudo bash $0"
    exit 1
  fi
fi
[[ -f $CONFIG ]] || die "Settings file not found: $CONFIG"
chmod 600 "$CONFIG"   # it holds passwords
echo "Settings: $CONFIG"
# shellcheck disable=SC1090
source "$CONFIG"

SERVER_USER=${SERVER_USER:-$CALLER}
[[ $SERVER_USER != root ]] || die "Set SERVER_USER in $CONFIG to your normal login user (or run with sudo from that user)."
id "$SERVER_USER" >/dev/null 2>&1 || die "User '$SERVER_USER' doesn't exist on this machine."
USER_HOME=$(getent passwd "$SERVER_USER" | cut -d: -f6)
PUID=$(id -u "$SERVER_USER"); PGID=$(id -g "$SERVER_USER")
TZ=${TZ:-$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo Etc/UTC)}
DOCKER_BASE=${DOCKER_BASE:-$USER_HOME/docker}
MEDIA_DIR=${MEDIA_DIR:-$USER_HOME/media}
RUN_BASE_SETUP=${RUN_BASE_SETUP:-1}; (( SKIP_BASE )) && RUN_BASE_SETUP=0
INSTALL_DOTFILES=${INSTALL_DOTFILES:-1}
SSH_PASSWORD_LOGIN=${SSH_PASSWORD_LOGIN:-1}
ENABLE_GLUETUN=${ENABLE_GLUETUN:-1}; ENABLE_QBITTORRENT=${ENABLE_QBITTORRENT:-1}
ENABLE_ARR=${ENABLE_ARR:-0}; ENABLE_PLEX=${ENABLE_PLEX:-1}; ENABLE_PIHOLE=${ENABLE_PIHOLE:-0}
QBIT_WEBUI_PORT=${QBIT_WEBUI_PORT:-8080}; PIHOLE_WEB_PORT=${PIHOLE_WEB_PORT:-8081}
VPN_TYPE=${VPN_TYPE:-wireguard}

MEDIA_STACK=$DOCKER_BASE/media-stack
PLEX_STACK=$USER_HOME/plex        # matches the plex_start/plex_stop aliases
PIHOLE_STACK=$USER_HOME/pihole    # matches the pihole_start/pihole_stop aliases

# ---- Check the settings ----------------------------------------------------
problems=()
placeholder() { [[ ${!1} == *CHANGE_ME* ]] && problems+=("$1 still says CHANGE_ME"); return 0; }
need()        { [[ -n ${!1} ]] || problems+=("$1 is empty ($2)"); }

(( (ENABLE_QBITTORRENT || ENABLE_ARR) && !ENABLE_GLUETUN )) &&
  problems+=("qBittorrent/*arr run behind gluetun — set ENABLE_GLUETUN=1 (or turn them off)")
if (( ENABLE_GLUETUN )); then
  need VPN_SERVICE_PROVIDER "your VPN company, e.g. protonvpn"; placeholder VPN_SERVICE_PROVIDER
  case $VPN_TYPE in
    wireguard) need WIREGUARD_PRIVATE_KEY "PrivateKey line from the provider's WireGuard config" ;;
    openvpn)   need OPENVPN_USER "provider's OpenVPN username"; need OPENVPN_PASSWORD "provider's OpenVPN password" ;;
    *) problems+=("VPN_TYPE must be wireguard or openvpn") ;;
  esac
fi
if (( ENABLE_PIHOLE )); then need PIHOLE_PASSWORD "Pi-hole admin password"; placeholder PIHOLE_PASSWORD; fi

# SSH keys: keep real public-key lines, skip the example/placeholder.
SSH_KEYS=()
while IFS= read -r line; do
  line=$(sed 's/^[[:space:]]*//;s/[[:space:]]*$//' <<< "$line")
  [[ -z $line || $line == \#* || $line == *CHANGE_ME* ]] && continue
  [[ $line == *"PRIVATE KEY"* ]] && die "SSH_PUBLIC_KEYS contains a PRIVATE key. Remove it from $CONFIG now and use the .pub file instead."
  if [[ $line =~ ^(ssh-(ed25519|rsa|dss)|ecdsa-sha2-[a-z0-9]+|sk-[a-z0-9@.-]+)[[:space:]]+[A-Za-z0-9+/=]+ ]]; then
    SSH_KEYS+=("$line")
  else
    warn "Skipping SSH_PUBLIC_KEYS line that isn't a public key: ${line:0:40}..."
  fi
done <<< "$SSH_PUBLIC_KEYS"
if [[ -n $GITHUB_KEYS_USER ]]; then
  gh_keys=$(curl -fsSL -m 10 "https://github.com/$GITHUB_KEYS_USER.keys" || true)
  [[ -n $gh_keys ]] || warn "No SSH keys found at github.com/$GITHUB_KEYS_USER.keys"
  while IFS= read -r line; do [[ -n $line ]] && SSH_KEYS+=("$line"); done <<< "$gh_keys"
fi

if (( ${#problems[@]} )); then
  echo "Fix these in $CONFIG, then run again:" >&2
  printf '  - %s\n' "${problems[@]}" >&2
  exit 1
fi

on() { (( $1 )) && echo yes || echo no; }
echo
echo "Plan:"
echo "  user: $SERVER_USER (uid $PUID)   time zone: $TZ   media: $MEDIA_DIR"
echo "  base setup (server_setup.sh): $(on "$RUN_BASE_SETUP")   shell files: $(on "$INSTALL_DOTFILES")"
echo "  SSH keys to add: ${#SSH_KEYS[@]}   password logins: $( ((SSH_PASSWORD_LOGIN)) && echo kept on || echo turned off)"
echo "  gluetun: $(on "$ENABLE_GLUETUN") (${VPN_SERVICE_PROVIDER:-none}, $VPN_TYPE)   qBittorrent: $(on "$ENABLE_QBITTORRENT")   *arr: $(on "$ENABLE_ARR")"
echo "  Plex: $(on "$ENABLE_PLEX")   Pi-hole: $(on "$ENABLE_PIHOLE")"
[[ -d $MEDIA_DIR ]] || warn "$MEDIA_DIR doesn't exist yet (is the drive mounted?). It will be created as an empty folder."
if (( CHECK_ONLY )); then echo; echo "Settings look OK (--check: nothing changed)."; exit 0; fi

# ---- 1. Base server setup --------------------------------------------------
if (( RUN_BASE_SETUP )); then
  step "Running server_setup.sh"
  base_args=()
  (( ${TS_SUBNET:-0} ))    && base_args+=(--subnet)
  (( ${TS_EXIT_NODE:-0} )) && base_args+=(--exit-node)
  (( ${TS_SSH:-0} ))       && base_args+=(--tailscale-ssh)
  (( ${COCKPIT:-0} ))      && base_args+=(--cockpit)
  SUDO_USER=$SERVER_USER TS_AUTHKEY=$TS_AUTHKEY bash "$(repo_script server_setup.sh)" "${base_args[@]}"
fi

# ---- 2. Shell files --------------------------------------------------------
if (( INSTALL_DOTFILES )); then
  step "Installing shell files for $SERVER_USER"
  command -v git >/dev/null || apt-get install -y git
  if [[ -n $SCRIPT_DIR && -f $SCRIPT_DIR/install_dotfiles.sh && -f $SCRIPT_DIR/.bash_aliases ]] &&
     sudo -u "$SERVER_USER" test -r "$SCRIPT_DIR/.bash_aliases"; then
    sudo -u "$SERVER_USER" -H bash "$SCRIPT_DIR/install_dotfiles.sh"
  else
    sudo -u "$SERVER_USER" -H bash -c "curl -fsSL $RAW/install_dotfiles.sh | bash"
  fi
fi

# ---- 3. SSH keys -----------------------------------------------------------
step "SSH access"
ssh_dir=$USER_HOME/.ssh; auth=$ssh_dir/authorized_keys
install -d -m 700 -o "$SERVER_USER" -g "$PGID" "$ssh_dir"
touch "$auth"; added=0
for k in "${SSH_KEYS[@]}"; do
  body=$(awk '{print $2}' <<< "$k")
  grep -qF "$body" "$auth" || { echo "$k" >> "$auth"; added=$((added+1)); }
done
chown "$SERVER_USER:$PGID" "$auth"; chmod 600 "$auth"
total=$(grep -cE '^(ssh-|ecdsa-|sk-)' "$auth" || true)
echo "  added $added new key(s); $total key(s) in $auth"

keys_conf=/etc/ssh/sshd_config.d/01-keys-only.conf
if (( ! SSH_PASSWORD_LOGIN )); then
  if (( total > 0 )); then
    mkdir -p /etc/ssh/sshd_config.d
    printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\nPubkeyAuthentication yes\n' > "$keys_conf"
    echo "  password logins turned OFF (keys only)"
  else
    warn "SSH_PASSWORD_LOGIN=0 but no keys are installed — leaving password logins ON so you aren't locked out."
  fi
elif [[ -f $keys_conf ]]; then
  rm -f "$keys_conf"; echo "  password logins turned back ON"
fi
if command -v sshd >/dev/null; then
  if sshd -t; then systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
  else warn "SSH config test failed — not reloading SSH. Check: sudo sshd -t"; fi
fi

# ---- 4. Docker stacks ------------------------------------------------------
command -v docker >/dev/null || die "Docker isn't installed. Run without --skip-base, or set RUN_BASE_SETUP=1."
docker compose version >/dev/null 2>&1 || apt-get install -y docker-compose-v2 || apt-get install -y docker-compose-plugin

# LAN subnet, so VPN'd containers can still talk to your home network.
LAN_IF=$(ip -4 route show default | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
LAN_NET=$(ip -4 route show dev "$LAN_IF" proto kernel scope link 2>/dev/null | awk 'NR==1{print $1}')
LAN_IP=$(ip -4 -o addr show dev "$LAN_IF" 2>/dev/null | awk 'NR==1{split($4,a,"/"); print a[1]}')

# Write KEY='value' lines for the non-empty variables named (compose treats
# single-quoted values literally, so $ and symbols in passwords are safe).
env_lines() {
  local v
  for v in "$@"; do
    [[ -n ${!v} ]] || continue
    [[ ${!v} == *"'"* || ${!v} == *$'\n'* ]] && die "$v can't contain a ' or a line break."
    printf "%s='%s'\n" "$v" "${!v}"
  done
}

STARTED=()
# write_stack <dir> <compose-text> [<envfile> <env-text>]...
write_stack() {
  local dir=$1 compose=$2; shift 2
  install -d -o "$SERVER_USER" -g "$PGID" "$dir"
  local f=$dir/docker-compose.yml
  if [[ -f $f && $OVERWRITE -eq 0 ]]; then
    echo "  $f already exists — keeping it (use --overwrite to replace)"
  else
    if [[ -f $f ]]; then cp -p "$f" "$f.bak-$(date +%Y%m%d-%H%M%S)"; echo "  backed up old $f"; fi
    printf '%s\n' "$compose" > "$f"
    echo "  wrote $f"
  fi
  while (( $# >= 2 )); do
    # env files are always refreshed so changed logins in server.env apply
    printf '%s' "$2" > "$dir/$1"; chmod 600 "$dir/$1"
    shift 2
  done
  chown -R "$SERVER_USER:$PGID" "$dir" 2>/dev/null || true
}

start_stack() {
  local dir=$1
  (( NO_START )) && return 0
  echo "  starting $(basename "$dir") ..."
  if (cd "$dir" && docker compose pull -q && docker compose up -d --remove-orphans); then
    STARTED+=("$dir")
  else
    warn "$(basename "$dir") didn't start. If it says a container name is already in use, an old"
    warn "container with that name exists elsewhere: 'docker rm -f <name>' it, then run this again."
  fi
}

install -d -o "$SERVER_USER" -g "$PGID" "$DOCKER_BASE"
install -d -o "$SERVER_USER" -g "$PGID" "$MEDIA_DIR"

# --- media-stack: gluetun + qBittorrent (+ *arr) ---
if (( ENABLE_GLUETUN )); then
  step "media-stack (gluetun VPN + downloaders) in $MEDIA_STACK"
  install -d -o "$SERVER_USER" -g "$PGID" "$MEDIA_DIR/downloads"
  FIREWALL_OUTBOUND_SUBNETS="${LAN_NET:+$LAN_NET,}100.64.0.0/10"
  ports="      - \"${QBIT_WEBUI_PORT}:${QBIT_WEBUI_PORT}\"   # qBittorrent web UI"
  (( ENABLE_ARR )) && ports+=$'\n      - "9696:9696"   # Prowlarr\n      - "8989:8989"   # Sonarr\n      - "7878:7878"   # Radarr'
  (( ENABLE_QBITTORRENT || ENABLE_ARR )) || ports="      []"

  compose="# Written by full_server_setup.sh. Logins live in gluetun.env (from ~/server.env).
# Everything with network_mode: service:gluetun uses the VPN; if the VPN
# drops, those containers lose internet instead of leaking your real IP.
services:
  gluetun:
    image: qmcgaw/gluetun:latest
    container_name: gluetun
    cap_add:
      - NET_ADMIN
    devices:
      - /dev/net/tun:/dev/net/tun
    env_file: gluetun.env
    ports:
$ports
    volumes:
      - ./config/gluetun:/gluetun
    restart: unless-stopped
"
  if (( ENABLE_QBITTORRENT )); then compose+="
  qbittorrent:
    image: lscr.io/linuxserver/qbittorrent:latest
    container_name: qbittorrent-vpn   # the checkvpn alias uses this name
    network_mode: service:gluetun
    depends_on:
      gluetun:
        condition: service_healthy
    environment:
      - PUID=$PUID
      - PGID=$PGID
      - TZ=$TZ
      - WEBUI_PORT=$QBIT_WEBUI_PORT
    volumes:
      - ./config/qbittorrent:/config
      - \"$MEDIA_DIR:/data\"
    restart: unless-stopped
"; fi
  if (( ENABLE_ARR )); then
    for app in prowlarr sonarr radarr; do
      media_vol=""; [[ $app != prowlarr ]] && media_vol="      - \"$MEDIA_DIR:/data\""
      compose+="
  $app:
    image: lscr.io/linuxserver/$app:latest
    container_name: $app
    network_mode: service:gluetun
    depends_on:
      gluetun:
        condition: service_healthy
    environment:
      - PUID=$PUID
      - PGID=$PGID
      - TZ=$TZ
    volumes:
      - ./config/$app:/config
$media_vol
    restart: unless-stopped
"; done
  fi
  gluetun_env=$(env_lines VPN_SERVICE_PROVIDER VPN_TYPE \
    WIREGUARD_PRIVATE_KEY WIREGUARD_ADDRESSES WIREGUARD_PRESHARED_KEY \
    OPENVPN_USER OPENVPN_PASSWORD SERVER_COUNTRIES SERVER_CITIES \
    FIREWALL_OUTBOUND_SUBNETS TZ)
  write_stack "$MEDIA_STACK" "$compose" gluetun.env "# From ~/server.env — re-run full_server_setup.sh to update.
$gluetun_env
"
  start_stack "$MEDIA_STACK"
fi

# --- Plex ---
if (( ENABLE_PLEX )); then
  step "Plex in $PLEX_STACK"
  dri=""; [[ -d /dev/dri ]] && dri=$'    devices:\n      - /dev/dri:/dev/dri   # hardware transcoding'
  compose="# Written by full_server_setup.sh. Plex web: http://<server-ip>:32400/web
services:
  plex:
    image: lscr.io/linuxserver/plex:latest
    container_name: plex
    network_mode: host
    env_file: plex.env
    environment:
      - PUID=$PUID
      - PGID=$PGID
      - TZ=$TZ
      - VERSION=docker
$dri
    volumes:
      - ./config:/config
      - \"$MEDIA_DIR:/data\"
    restart: unless-stopped"
  write_stack "$PLEX_STACK" "$compose" plex.env "$(env_lines PLEX_CLAIM)
"
  start_stack "$PLEX_STACK"
fi

# --- Pi-hole ---
if (( ENABLE_PIHOLE )); then
  step "Pi-hole in $PIHOLE_STACK"
  # Ubuntu's own DNS helper sits on port 53; move it out of Pi-hole's way.
  if systemctl is-active -q systemd-resolved && ss -lnup 2>/dev/null | grep -q '127.0.0.53:53'; then
    mkdir -p /etc/systemd/resolved.conf.d
    printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/10-pihole.conf
    ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
    systemctl restart systemd-resolved
    echo "  freed port 53 (turned off systemd-resolved's stub listener)"
  fi
  FTLCONF_webserver_api_password=$PIHOLE_PASSWORD
  compose="# Written by full_server_setup.sh. Admin page: http://<server-ip>:$PIHOLE_WEB_PORT/admin
services:
  pihole:
    image: pihole/pihole:latest
    container_name: pihole
    ports:
      - \"53:53/tcp\"
      - \"53:53/udp\"
      - \"$PIHOLE_WEB_PORT:80/tcp\"
    env_file: pihole.env
    environment:
      - TZ=$TZ
      - FTLCONF_dns_listeningMode=all
    volumes:
      - ./etc-pihole:/etc/pihole
    restart: unless-stopped"
  write_stack "$PIHOLE_STACK" "$compose" pihole.env "$(env_lines FTLCONF_webserver_api_password)
"
  start_stack "$PIHOLE_STACK"
fi

# ---- 5. Check the VPN ------------------------------------------------------
VPN_RESULT="not checked"
if (( ENABLE_GLUETUN )) && [[ " ${STARTED[*]} " == *" $MEDIA_STACK "* ]]; then
  step "Checking that the VPN works"
  status=""
  for _ in $(seq 1 40); do
    status=$(docker inspect -f '{{.State.Health.Status}}' gluetun 2>/dev/null || true)
    [[ $status == healthy ]] && break
    sleep 3
  done
  if [[ $status == healthy ]]; then
    home_ip=$(curl -s -m 8 https://ifconfig.me || true)
    vpn_ip=$(docker exec gluetun wget -qO- -T 10 https://ifconfig.me 2>/dev/null || true)
    if [[ -n $vpn_ip && $vpn_ip != "$home_ip" ]]; then
      VPN_RESULT="✅ working — downloads leave from $vpn_ip (home IP is ${home_ip:-unknown})"
    else
      VPN_RESULT="⚠️  VPN IP ($vpn_ip) looks the same as home IP ($home_ip) — check: docker logs gluetun"
    fi
  else
    VPN_RESULT="❌ gluetun isn't connected (status: ${status:-missing}). See why: docker logs gluetun"
  fi
  echo "  $VPN_RESULT"
fi

# ---- Summary ---------------------------------------------------------------
ip=${LAN_IP:-<server-ip>}
echo
echo "================ Done ================"
echo " SSH:            ssh $SERVER_USER@$ip"
if (( ENABLE_GLUETUN )); then
  echo " VPN:            $VPN_RESULT"
  if (( ENABLE_QBITTORRENT )); then
    echo " qBittorrent:    http://$ip:$QBIT_WEBUI_PORT   (user: admin)"
    echo "                 first-time password: docker logs qbittorrent-vpn 2>&1 | grep -i password"
    echo "                 save downloads to /data/downloads (= $MEDIA_DIR/downloads)"
  fi
  (( ENABLE_ARR )) && echo " Prowlarr/Sonarr/Radarr: http://$ip:9696  :8989  :7878   (qBittorrent host: localhost)"
fi
(( ENABLE_PLEX ))   && echo " Plex:           http://$ip:32400/web   (media is under /data)"
(( ENABLE_PIHOLE )) && echo " Pi-hole:        http://$ip:$PIHOLE_WEB_PORT/admin   (set your router's DNS to $ip)"
(( NO_START ))      && echo " --no-start: files written, nothing started. Start with: dockerup media-stack / plex_start / pihole_start"
echo " Change a setting or login: edit $CONFIG and run this again."
