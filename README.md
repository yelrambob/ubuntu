# ubuntu

Personal dotfiles and scripts for a home Linux setup — shell aliases/functions,
a `.bashrc`, and a MagicMirror kiosk installer.

## Server setup: logins and keys you need

`full_server_setup.sh` sets up the whole server in one go (tools, SSH,
Tailscale, firewall, Docker, **gluetun VPN + qBittorrent**, Plex, Pi-hole).
**All** your passwords, keys and usernames go in **one file, `~/server.env`**
on the server, never in this repo:

```sh
cd ~/ubuntu && pullgit                    # get the latest scripts
cp server.env.example ~/server.env
chmod 600 ~/server.env
nano ~/server.env                         # fill in the items below
sudo bash full_server_setup.sh --check    # checks your settings, changes nothing
sudo bash full_server_setup.sh            # does everything
```

| In `~/server.env` | What it is | Where to get it | Needed? |
|---|---|---|---|
| `SSH_PUBLIC_KEYS` | Your SSH **public** key (one line starting `ssh-ed25519 …`) so you can log in without a password | On the computer you SSH *from*: `cat ~/.ssh/id_ed25519.pub` (none yet? run `ssh-keygen -t ed25519` first). **Never** the private key (the file without `.pub`) | Recommended |
| `GITHUB_KEYS_USER` | Instead of / as well as the above: your GitHub username, to pull the public keys you've added to GitHub | github.com → Settings → SSH and GPG keys | Optional |
| `SSH_PASSWORD_LOGIN` | `0` = keys only (password logins off). Only applied if a key got installed, so you can't lock yourself out | — | Optional |
| `TS_AUTHKEY` | Tailscale auth key, so the server joins your Tailscale without opening a link | https://login.tailscale.com/admin/settings/keys → Generate auth key | Optional (else it prints a link) |
| `VPN_SERVICE_PROVIDER` | Your VPN company's name as gluetun spells it (`protonvpn`, `mullvad`, `nordvpn`, `surfshark`, `private internet access`, …) | [gluetun provider list](https://github.com/qdm12/gluetun-wiki/tree/main/setup/providers) | **Yes** (for gluetun) |
| `WIREGUARD_PRIVATE_KEY`, `WIREGUARD_ADDRESSES` | From a **WireGuard** config file made on your VPN provider's website: the `PrivateKey =` and `Address =` lines | VPN provider website → WireGuard / manual setup → download a config | **Yes** if `VPN_TYPE='wireguard'` |
| `OPENVPN_USER`, `OPENVPN_PASSWORD` | The provider's **OpenVPN/manual** username and password (usually *not* your website login) | VPN provider website → OpenVPN / manual setup | **Yes** if `VPN_TYPE='openvpn'` |
| `PLEX_CLAIM` | Links Plex to your Plex account on first start. **Expires in 4 minutes** — get it right before running | https://www.plex.tv/claim | First Plex setup only |
| `PIHOLE_PASSWORD` | Password you choose for the Pi-hole admin page | You make it up | If `ENABLE_PIHOLE=1` |
| `SERVER_USER`, `TZ`, `MEDIA_DIR` | Your login user, time zone, and media drive (default `/mnt/10_tbdrive`) | — | Check them |

Put each value in `'single quotes'`. Turn pieces on/off with the `ENABLE_…`
lines. To change a login later, edit `~/server.env` and run the script again.

**Other logins (not in `server.env`):**

| Where | What | Where to get it |
|---|---|---|
| `~/.bash_secrets` (`GMAIL_USER`, `GMAIL_APP_PASSWORD`, `MAIL_TRUSTED_SENDER`) | Gmail login for `email`/`emn`/`getmail` — an **app password**, not your Gmail password | https://myaccount.google.com/apppasswords (see [`.bash_email`](#bash_email)) |
| GitHub, for `pushgit` | When git asks for a password while pushing, paste a **personal access token** (GitHub no longer accepts your account password there) | github.com → Settings → Developer settings → Personal access tokens |

## Installing the shell files

**Fresh machine, quickest way:** open `get_pullgit.sh`, copy the whole file,
and paste it into a terminal. It installs git, clones this repo to `~/ubuntu`,
installs the shell files below, and loads them so `pullgit` and your aliases
work right away. After that, `cd ~/ubuntu && pullgit` updates everything.


The `.bash*` files must end up in your **home folder** (`~/.bashrc`,
`~/.bash_aliases`, ...) — `.bashrc` loads its companion files from there (or,
as a fallback, from the same folder it lives in). Easiest way, as your normal
user (not sudo):

```sh
curl -fsSL https://raw.githubusercontent.com/yelrambob/ubuntu/main/install_dotfiles.sh | bash
source ~/.bashrc
```

That clones the repo to `~/ubuntu` (or uses the clone you run it from),
backs up any existing files to `*.bak-<timestamp>`, and symlinks the repo's
files into `~` so a `git pull` updates your shell. `--copy` copies instead.

## Files

### `.bashrc`

Standard Debian-derived interactive-shell config (history settings, prompt,
`ls`/`grep` color aliases, completion). It sources `~/.bash_secrets`,
`~/.bash_aliases`, `~/.bash_email`, and `~/.bash_functions` if present, loads
`nvm`, and sets a custom colored prompt that shows your public IP (`get_ip`)
alongside the current directory.

### `.bash_aliases`

Shortcuts and helper functions for managing this machine's services.

**Aliases:**

| Alias | What it does |
|---|---|
| `mm` / `mmmodule` / `mmconfig` / `checkconfig` | Jump to/edit/validate the MagicMirror install |
| `plex_start` / `plex_stop` | Start/stop the Plex docker stack |
| `pihole_start` / `pihole_stop` | Start/stop the Pi-hole docker stack |
| `aptup` | `apt update && apt upgrade -y` |
| `makealias` / `updatealias` | Edit / reload `~/.bash_aliases` |
| `battery` | Show battery state and charge percentage |
| `seemonitor` / `checkmonitor` / `checkdisplay` | Inspect connected displays |
| `entervenv` | Activate the `/srv/schedule` Python virtualenv |
| `checkvpn` | Check the qBittorrent container's VPN-exposed IP |
| `dockerports` / `dockerlist` / `dc` | List running containers and their ports |
| `backupnow` / `restorenow` | Create/list Snapper snapshots |
| `mntfile` / `mnt` / `tbdrive` / `tbplex` | Edit fstab, mount, and jump to mounted drives |
| `cleanup` | Clean the zypper package cache and vacuum old journal logs |
| `updatelog` | Tail recent `packagekit` update activity from the journal |

**Functions** (each supports `-h`/`--help` for usage):

| Function | What it does |
|---|---|
| `gitone <path>...` | `git add` the given path(s), commit with an auto message, and push |
| `dockerup <stack>` | `cd $DOCKER_BASE/<stack> && docker compose up -d` |
| `dockerdown <stack>` | `cd $DOCKER_BASE/<stack> && docker compose down` |
| `dockerlogs <stack>` | `cd $DOCKER_BASE/<stack> && docker compose logs -f` |
| `dockerupdate <stack>` | Pull latest images and recreate the stack |
| `dockershell <name>` | Exec a shell into the first running container matching `<name>` |
| `dockercomp <stack>` | Open a stack's `docker-compose.yml` in nano (sudo) |

`$DOCKER_BASE` defaults to `~/docker`.

### `.bash_email`

Send and receive files by email through Gmail. All three support `-h`/`--help`.

| Function | What it does |
|---|---|
| `email <file> [subject] [recipient]` | Email `<file>` as a real MIME attachment via Gmail SMTP (needs only `curl` and `base64`, both standard) |
| `emn <n> [subject] [recipient]` | Same as `email`, but `<n>` is an item number from the last `lsn` listing |
| `getmail` | Check the inbox (IMAP) for unread mail from `$MAIL_TRUSTED_SENDER`, save any attachments to `$MAIL_INBOX_DIR` (default `~/incoming`), then remove those messages from the inbox — needs the `munpack` command (`sudo apt install mpack`) |

`email`/`emn`/`getmail` read credentials from `$GMAIL_USER` and
`$GMAIL_APP_PASSWORD` (a Google Account
[app password](https://myaccount.google.com/apppasswords), not your login
password) — nothing is hardcoded in this repo. `getmail` additionally
requires `$MAIL_TRUSTED_SENDER` (only mail from this address is ever
processed) and IMAP enabled on the Gmail account (Settings → Forwarding and
POP/IMAP → Enable IMAP). Set these up locally:

```sh
cp .bash_secrets.example ~/.bash_secrets
chmod 600 ~/.bash_secrets
nano ~/.bash_secrets   # fill in GMAIL_USER / GMAIL_APP_PASSWORD / MAIL_TRUSTED_SENDER
```

`~/.bash_secrets` is gitignored and sourced automatically by `.bashrc` —
never commit real credentials to this repo. Note: on Gmail, "removing" a
message from the inbox via IMAP archives it (drops the Inbox label) rather
than permanently erasing it — it still exists in All Mail.

### `.bash_functions`

Numbered file-navigation helpers plus lightweight git shortcuts, meant to be
sourced from `.bashrc`. Every command below (except `lsn`) operates on the
numbers printed by the last `lsn` — re-run `lsn` after the working directory
changes. All support `-h`/`--help` for usage.

| Function | What it does |
|---|---|
| `lsn` | List everything in the current directory (hidden files too), numbered |
| `cdn <n>` | `cd` into item `<n>` (auto re-lists) |
| `nanon <n>...` | Open item(s) `<n>` in `nano with line numbers` (uses `sudo` only when needed) |
| `catn <n>...` | Print item(s) `<n>` |
| `bashn <n> [args...]` | Run item `<n>` with `bash`, passing any extra args to the script |
| `sour <n>...` | Print the resolved path(s) of item(s) `<n>` (for `$(sour N)`) |
| `mvn <n>... <dest>` | Move item(s) `<n>` into/to `<dest>` (auto re-lists). `<dest>` may be a path or `-<n2>` to target another lsn item's resolved path, e.g. `mvn 13 -15` |
| `cpn <n>... <dest>` | Copy item(s) `<n>` into/to `<dest>` (auto re-lists) |
| `rmx <n>...` | Remove item(s) `<n>`, with a confirmation prompt (auto re-lists) |
| `pullgit [<n>\|<name>]` | Clone/update a `yelrambob/<name>` repo, keeping untracked files (no arg = update the current directory) |
| `pushgit [<n>\|<dir>] [message]` | Stage, commit, and push a repo; warns on and excludes files that look like secrets (e.g. `credentials.json`, `.env`, `*.pem`) |

### `mm_kiosk_install.sh`

Installer for a Raspberry Pi (Pi OS Lite) that turns it into a MagicMirror
kiosk display. Run with `-h`/`--help` to see a summary without making changes.
It installs X11/openbox/Chromium, enables console auto-login, writes a kiosk
launcher script and `.xinitrc`/`.bash_profile` to auto-start Chromium in
kiosk mode against a MagicMirror server, disables screen blanking, sets
`gpu_mem`, enables the `watchdog` service, then reboots.

Run it with:

```sh
curl -fsSL https://raw.githubusercontent.com/yelrambob/ubuntu/main/mm_kiosk_install.sh | bash
```

See the `installation steps` file for the manual, step-by-step equivalent of
what this script automates.

### `nice_dcv_ec2_install.sh`

Turns a headless Ubuntu EC2 instance into a full desktop reachable from a
plain web browser — no VPN, SSH client, or RDP/VNC client needed. Installs a
minimal GNOME desktop + GDM3, then installs and configures
[NICE DCV](https://aws.amazon.com/hpc/dcv/) (AWS's remote-display protocol,
free to use on EC2) with an automatic console session and its built-in
HTML5 web client on port 8443.

Run with `-h`/`--help` to see a summary without making changes.

```sh
curl -fsSL https://raw.githubusercontent.com/yelrambob/ubuntu/main/nice_dcv_ec2_install.sh | sudo bash
```

If SSH is off-limits (e.g. a locked-down corporate network), get a shell on
the instance instead via **AWS Systems Manager Session Manager**: EC2
console → select the instance → Connect → "Session Manager" tab → Connect.
That's a browser-based shell with no inbound ports and no SSH keys — run the
script there.

After it finishes and reboots, open inbound TCP 8443 on the instance's
security group (scoped to your own IP, not `0.0.0.0/0`) and browse to
`https://<instance-public-ip>:8443`.

### `full_server_setup.sh`

The all-in-one server setup (see [the top of this README](#server-setup-logins-and-keys-you-need)
for the logins it needs). Reads `~/server.env` and:

1. runs `server_setup.sh` (tools, SSH, Tailscale, firewall, fail2ban, auto-updates, Docker, no sleep)
2. installs the shell files for your user (`install_dotfiles.sh`)
3. adds your SSH public key(s); optionally turns off password logins
4. writes and starts the docker stacks:
   - `~/docker/media-stack`: **gluetun** + **qBittorrent** (container `qbittorrent-vpn`, so `checkvpn` works), plus Prowlarr/Sonarr/Radarr with `ENABLE_ARR=1`. Only these containers use the VPN, and if the VPN drops they lose internet rather than using your real IP
   - `~/plex`: Plex (matches `plex_start`/`plex_stop`)
   - `~/pihole`: Pi-hole (matches `pihole_start`/`pihole_stop`)
5. checks that qBittorrent's traffic really leaves through the VPN

Logins go into `gluetun.env` / `plex.env` / `pihole.env` next to each
`docker-compose.yml` (only you can read them). A stack that already has a
`docker-compose.yml` is left alone (just started) unless you pass
`--overwrite`, which saves the old one as `.bak-<date>`. Other options:
`--check`, `--skip-base`, `--no-start`. Safe to re-run.

### `server_setup.sh`

Sets up an Ubuntu / Ubuntu MATE box as an always-on home server: common CLI
tools, OpenSSH, **Tailscale**, UFW firewall (SSH + your LAN + Tailscale
allowed, everything else blocked), fail2ban, automatic security updates,
Docker, and no sleep/suspend (including laptop lid close). Safe to re-run.

```sh
curl -fsSL https://raw.githubusercontent.com/yelrambob/ubuntu/main/server_setup.sh | sudo bash
# with options:
curl -fsSL https://raw.githubusercontent.com/yelrambob/ubuntu/main/server_setup.sh | sudo bash -s -- --subnet --exit-node
```

Options: `--subnet` (reach your whole LAN over Tailscale), `--exit-node`,
`--tailscale-ssh`, `--cockpit` (web admin on :9090), `--no-docker`. Set
`TS_AUTHKEY=tskey-...` to log in to Tailscale without opening a URL.

### `vpn_setup.sh`

Routes the whole server's internet traffic through a VPN provider, using the
WireGuard `.conf` (recommended) or OpenVPN `.ovpn` file you download from
them, and starts it at boot. **The server stays reachable at its local IP
(LAN) and over Tailscale while the VPN is on** — the script adds a routing
rule that keeps LAN traffic off the tunnel. `--killswitch` (WireGuard) blocks
internet traffic if the VPN drops, while LAN/Tailscale keep working.

```sh
sudo bash vpn_setup.sh ~/Downloads/provider.conf --killswitch
sudo bash vpn_setup.sh --status     # also: --off, --on, --remove
```

What stops working: reaching the server through your home *public* IP with
router port-forwarding (replies leave via the VPN). Use Tailscale for that.

### `wake_ordered_app.py`

Wakes up the Streamlit app at https://ordered.streamlit.app/ when it's gone
to sleep from inactivity, by opening the page (headless Chromium via
Playwright) and clicking the "Yes, get this app back up!" button. If the app
is already running, it exits without doing anything.

Setup:

```sh
pip install playwright
playwright install --with-deps chromium
```

Run it directly with `python3 wake_ordered_app.py`, or schedule it weekday
mornings with cron (`crontab -e`):

```
0 6 * * 1-5 /usr/bin/python3 /path/to/wake_ordered_app.py >> /var/log/wake_ordered_app.log 2>&1
```

### `installation steps`

Plain-text notes documenting the manual steps for setting up the MagicMirror
kiosk (the same steps `mm_kiosk_install.sh` automates), for reference or
troubleshooting.

### `.config.js`

MagicMirror module/layout configuration.
