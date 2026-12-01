# Homelab

A homelab that runs on a Proxmox LXC server and a Raspberry Pi replica
at each site. Docker Compose runs DNS (AdGuard Home over Unbound), a
Caddy reverse proxy, home automation and a handful of other self-hosted
services, and each host picks its role with a compose profile: `serv`
on the server, `replica` on a Pi. Tailscale runs on the hosts
themselves, outside the stack, for remote access.

## Project Structure

```
homelab/
├── docker-compose.yml                  # Main orchestration file with profile support
├── .env.example                        # Template for environment variables
├── .gitignore                          # Git exclusions
├── README.md                           # This file
│
├── services/                           # Individual service definitions
│   ├── adguard.compose.yml             # DNS ad-blocking & filtering
│   ├── atuin.compose.yml               # Shell history sync server
│   ├── caddy.compose.yml               # Reverse proxy with automatic HTTPS
│   ├── diun.compose.yml                # Image update notifier (no auto-updates)
│   ├── diun.md                         # Diun setup & how to act on a notification
│   ├── docker-socket-proxy.compose.yml # Read-only Docker API for Diun and Dozzle
│   ├── dozzle.compose.yml              # Live container log viewer
│   ├── homeassistant.compose.yml       # Home automation platform
│   ├── homeassistant.md                # HA reverse proxy configuration
│   ├── matter.compose.yml              # Matter controller (disabled)
│   ├── mealie.compose.yml              # Recipe manager, built locally
│   ├── mealie/
│   │   └── Dockerfile                  # Rebuild pinned to NumPy 1.x for this CPU
│   ├── mosquitto.compose.yml           # MQTT broker for IoT
│   ├── portainer.compose.yml           # Docker container management UI (disabled)
│   ├── scarlet.compose.yml             # Discord bot and its Lavalink audio server
│   ├── scarlet.md                      # Scarlet first-run setup
│   ├── tailscale.md                    # Tailscale host install and per-site flags
│   ├── unbound.compose.yml             # Recursive DNS resolver
│   ├── uptime-kuma.compose.yml         # Uptime monitoring & status page
│   └── vaultwarden.compose.yml         # Bitwarden-compatible password manager
│
├── configs/                            # Service configuration files
│   ├── caddy/
│   │   └── Caddyfile                   # Reverse proxy & internal TLS config
│   ├── diun/
│   │   └── watch.yml                   # Images watched outside the Docker provider
│   ├── mosquitto/
│   │   └── mosquitto.conf              # MQTT broker configuration
│   ├── scarlet/
│   │   ├── application.yml             # Lavalink configuration
│   │   └── personality.md              # The bot's personality prompt
│   └── unbound/
│       └── unbound.conf                # DNS resolver configuration
│
├── web/                                # Static websites served by Caddy
│   └── lab.lan/                        # Homelab dashboard
│       ├── index.html                  # Main page
│       ├── app.js                      # Vue 3 application
│       ├── services.json               # Service links configuration
│       ├── services-table.json         # Ports and addresses table
│       └── styles.css                  # Modern responsive styling
│
├── backup/                             # Nightly restic backups
│   ├── README.md                       # Backup design, restore steps
│   ├── lib.sh                          # Shared paths, container set, restic invocations
│   ├── backup.sh                       # Nightly job (systemd timer)
│   └── backup-cli.sh                   # Manual ops: snapshots, restore prep, dry runs
│
└── scripts/                            # Maintenance scripts
    ├── check-updates.sh                # What needs updating, from Diun's database
    ├── migrate-to-local.sh             # One-shot: move state off NFS onto $DATA
    ├── MIGRATION.md                    # Runbook for the NFS to local storage cutover
    └── update.sh                       # Update all services
```

## Storage Model

All stateful service data lives on the **local disk** under `DATA=/var/lib/homelab`, never on the NFS mount. SQLite databases and NFS locking don't mix (the old
`${BASE}`-on-NFS layout kept corrupting mealie). Instead, the important data is
snapshotted nightly with restic to a local repo, then copied to the NAS -
see [backup/README.md](backup/README.md). Migrating an existing deployment off
the old NFS layout is automated by `scripts/migrate-to-local.sh`.

## Deployment Profiles

This homelab uses Docker Compose profiles to support different deployment scenarios:

### Available Profiles

Each host names its profile once, as `COMPOSE_PROFILES` in its `.env`,
so plain `docker compose up -d` and `scripts/update.sh` act on the right
set without a `--profile` flag.

- **`serv`** - Full server deployment (skypaw, Proxmox LXC)
  - Includes all core services
  - Stateful data under `${DATA}` on the local disk
  - Source of truth for everything the replicas carry

- **`replica`** - Raspberry Pi at each site (home, parents', office)
  - AdGuard + Unbound, serving that site's LAN and the tailnet
  - Caddy + Vaultwarden as a warm standby of the vault
  - Receives `adguard/conf`, `caddy/data` and `vaultwarden` from skypaw
    nightly via `backup/replicate.sh`; never edited in place
  - Same `${DATA}` path as the server (local disk, or tmpfs on a Pi that
    should hold nothing at rest)


## Services Overview

### Core Infrastructure
- **Caddy** - Modern reverse proxy with automatic internal TLS certificates
  - Serves homelab dashboard at https://lab.lan
  - Reverse proxies for AdGuard, Home Assistant, TrueNAS, and Proxmox
  - Automatic certificate management

- **Tailscale** - Zero-config VPN, installed on the host rather than in
  the stack
  - Tailscale SSH is the channel skypaw pushes replica data over
  - See [services/tailscale.md](services/tailscale.md) for the per-site flags

### DNS & Security
- **AdGuard Home** - Network-wide ad blocking and DNS filtering
  - Custom upstream DNS via Unbound
  - Web interface at https://adguard.lan

- **Unbound** - Validating, recursive DNS resolver
  - DNSSEC validation
  - Privacy-focused configuration
  - Serves as upstream for AdGuard

### Home Automation & IoT
- **Home Assistant** - Local-first home automation
  - Network mode: host (for device discovery)
  - Reverse proxied at https://home.lan
  - See [services/homeassistant.md](services/homeassistant.md) for proxy configuration

- **Mosquitto** - Lightweight MQTT broker
  - Supports WebSockets (port 9001)
  - Anonymous access enabled (configure as needed)

### Utilities
- **Atuin** - Shell history sync server
  - SQLite-backed sync for shell history across machines
  - Optionally supports PostgreSQL backend for higher concurrency (set `ATUIN_DB_URI` to a Postgres connection string)
  - API server on port 8888
  - Disable open registration after account creation

- **Vaultwarden** - Self-hosted password manager (Bitwarden-compatible)
  - Full Bitwarden client compatibility (browser, mobile, desktop)
  - SQLite-backed, lightweight
  - Web vault UI included
  - Disable signups after account creation

### Management & Monitoring
- **Diun** - Image update notifier
  - Checks every 6 hours, notifies on Discord
  - **Never updates anything**; you apply updates with `./scripts/update.sh`
  - Replaced Watchtower after an unattended update broke mealie for three
    months (see [services/diun.md](services/diun.md))
- **Dozzle** - Live container logs at https://dozzle.lan
  - Reads through the socket proxy, so it can stream but never control
  - Login required: logs can carry tokens (see `services/dozzle.compose.yml`)
- **Uptime Kuma** - Uptime monitoring and status page at https://status.lan
  - Reads Docker through a read-only socket proxy

- **Portainer** - Web-based Docker management
  - Container deployment and monitoring
  - Full Docker engine access

### Optional Services
- **Samba** - Network file sharing (currently disabled)
  - SMB/CIFS file server
  - User-based authentication

## Service Status

Track the working status of each service:

### Core Services
- ~~ **Samba** - Network file sharing~~
- [x] **Tailscale** - VPN access (host package on every box)
- [x] **AdGuard** - DNS ad blocking
- [x] **Unbound** - DNS resolver
- [x] **Caddy** - Reverse proxy & HTTPS

### IoT & Home Automation
- [x] **Home Assistant** - Home automation
- [x] **Mosquitto** - MQTT broker

### Utilities
- [x] **Atuin** - Shell history sync
- [x] **Vaultwarden** - Password manager

### Infrastructure
- ~~**Portainer** - Container management~~
- [x] **Diun** - Update notifications (no auto-updates)

## Quick Start

### 1. Clone and Configure

```bash
git clone <your-repo-url> homelab
cd homelab
cp .env.example .env
sudo mkdir -p /var/lib/homelab   # $DATA - local home for all stateful service data
```

### 2. Edit Environment Variables

```bash
nano .env
```

Required variables:
- `TZ` - Your timezone (e.g., `Europe/London`)
- `DATA` - Local path for stateful service data (default `/var/lib/homelab`; same on server and Pi, never an NFS mount)
- `PUID`/`PGID` - User/group IDs for file permissions
- `COMPOSE_PROFILES` - `serv` on the server, `replica` on a Pi

### 3. Deploy Services

With `COMPOSE_PROFILES` set in `.env`, on any host:
```bash
docker compose up -d
```

To act on a subset, name the services rather than reaching for a
profile:
```bash
docker compose restart adguard unbound caddy
docker compose up -d scarlet lavalink
```

## Web Dashboard

Access the homelab dashboard at https://lab.lan (after configuring Caddy and adding the internal CA certificate to your devices).

Features:
- Quick links to all services
- Certificate download button
- Responsive design with dark mode support
- Built with Vue 3

Services are configured in [`web/lab.lan/services.json`](web/lab.lan/services.json).

## Network Architecture

```
Internet
    ↓
Tailscale VPN (100.x.x.x)
    ↓
┌─────────────────────────────────────┐
│  Proxmox Host (192.168.0.10)        │
│  ├─ LXC Container (Homelab)         │
│  │  ├─ Caddy :80, :443              │
│  │  ├─ AdGuard :53                  │
│  │  ├─ Unbound :66                  │
│  │  └─ Mosquitto :1883, :9001       │
│  │                                  │
│  └─ Other VMs/LXCs                  │
├─────────────────────────────────────┤
│  TrueNAS (192.168.0.11)             │
│  Home Assistant (192.168.0.12)      │
└─────────────────────────────────────┘
```

## Service Domains

All services use internal TLS via Caddy:
- **Dashboard**: https://lab.lan
- **AdGuard**: https://adguard.lan
- **Home Assistant**: https://home.lan
- **Mealie**: https://mealie.lan
- **Vaultwarden**: https://vault.lan
- **Atuin**: https://atuin.lan
- **Dozzle**: https://dozzle.lan
- **Uptime Kuma**: https://status.lan
- **Proxmox**: https://pve.lan
- **TrueNAS**: https://truenas.lan

## Port Reference

| Service | Host Port | Container Port | Protocol | Notes |
|---|---|---|---|---|
| Caddy | 80, 443 | 80, 443 | TCP | Reverse proxy & TLS termination |
| AdGuard | 53 | 53 | TCP/UDP | DNS |
| Unbound | 66 | 53 | TCP/UDP | Upstream recursive DNS |
| Mosquitto | 1883, 9001 | 1883, 9001 | TCP | MQTT & WebSocket |
| Mealie | 9000 | 9000 | TCP | Recipe manager |
| Atuin | 8888 | 8888 | TCP | Shell history sync API |
| Vaultwarden | 8080 | 80 | TCP | Password manager & web vault |
| Home Assistant | 8123 | — | TCP | Host networking |
| Diun | — | — | — | No published ports |
| Dozzle | — | 8080 | TCP | Via Caddy only |
| Uptime Kuma | — | 3001 | TCP | Via Caddy only |
| Socket proxy | — | 2375 | TCP | Internal to homelab_socket_proxy only |

## Maintenance

### Backups
Nightly restic snapshots at 04:00 to a local repo, copied best-effort to the
NAS. Setup, manual operations, and restore recipes are all in
[backup/README.md](backup/README.md). Day to day:
```bash
sudo backup/backup-cli.sh snapshots   # list snapshots
sudo backup/backup-cli.sh backup      # ad-hoc snapshot (tagged manual, never auto-pruned)
```

### Updates
Nothing updates itself. Diun notifies you on Discord when a new image is
published; you decide when to act.

See what's actually outstanding:
```bash
./scripts/check-updates.sh
```
Compares what's running against what Diun has found. The same list appears
on the lab.lan dashboard, refreshed daily at 06:00 by `homelab-updates.timer`.

Apply them:
```bash
./scripts/update.sh
```
Pulls latest images and restarts services.

Mealie is the exception: it's built locally for this host's CPU, so it needs
its pinned tag bumped and a rebuild. See [services/diun.md](services/diun.md).

### Reload Caddy
After editing the Caddyfile, reload without downtime:
```bash
docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
```

## Tailscale

Runs as a host package on every box. Install, per-site flags, the skypaw
migration off the old container and the forwarding sysctls are in
[services/tailscale.md](services/tailscale.md).

## Health Checks

Most services include health checks for monitoring:
- **AdGuard**: HTTP check on localhost
- **Unbound**: DNS query test
- **Caddy**: Configuration validation
- **Home Assistant**: HTTP endpoint check
- **Atuin**: HTTP check on `/healthz`
- **Vaultwarden**: HTTP check on `/alive` (verifies database)

View health status:
```bash
docker compose ps
```

## Security Notes

- All web services use internal TLS certificates via Caddy
- Tailscale provides encrypted VPN access
- AdGuard filters DNS queries and blocks ads/trackers
- DNSSEC validation enabled in Unbound
- Home Assistant configured to trust reverse proxy
- Vaultwarden signups disabled after initial setup
- Atuin open registration disabled after initial setup

## Troubleshooting

### View logs
```bash
docker compose logs -f <service-name>
```

### Restart a service
```bash
docker compose restart <service-name>
```

### Check health status
```bash
docker compose ps
docker inspect <container-name> | grep -A 10 Health
```

### Common Issues

**Tailscale not connecting:**
- `tailscale status --peers=false` on the host; see [services/tailscale.md](services/tailscale.md)

**DNS not resolving:**
- Ensure AdGuard upstream is set to `unbound:53`
- Check Unbound is healthy: `docker compose ps unbound`
- Ensure rewrites are correct in AdGuard settings pointing to LXC

**Certificate errors:**
- Download and install Caddy's internal CA certificate from https://lab.lan

