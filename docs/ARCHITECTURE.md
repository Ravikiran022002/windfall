# Windfall — technical architecture

> Internal build documentation. Do not submit. Spoiler level: **names components, not
> the solution.** The attack chain is in `design/BLUEPRINT.md` (spoilers).

## Component view

```
                    attacker (HTB VPN / local host-only net)
                               │
                ┌──────────────┴──────────────┐
          tcp/22 │                       tcp/80 │
                 ▼                              ▼
          ┌────────────┐              ┌──────────────────┐
          │  OpenSSH   │              │     HAProxy      │  other Host / bare IP: 301 → http://sluice.htb/
          │ key-only,  │              │  vhost windfall  │  sluice.htb: reverse proxy,
          │ no root    │              │  .htb            │  forwards the path untouched (stock HAProxy)
          └────────────┘              └────────┬─────────┘
                                               │ 127.0.0.1:8000
                                               ▼
                                     ┌──────────────────┐   user: windmill (nologin)
                                     │  Windmill 1.603.0│   systemd-hardened, MemoryMax 1200M
                                     │  standalone      │   server + 1 worker in one process
                                     │  (native binary) │   PrivateTmp → /tmp/windmill/logs
                                     └────────┬─────────┘
                                              │ 127.0.0.1:5432 (scram, password in /etc/windmill.env)
                                              ▼
                                     ┌──────────────────┐   user: postgres, data dir 700
                                     │  PostgreSQL 16   │
                                     └──────────────────┘

   (optional, OFF by default: root-only pagecache-heal.timer — see config.env)
```

## Hosts, accounts, files

| Item | Value |
|---|---|
| OS / kernel | Ubuntu 24.04 · `6.8.0-111-generic`, sole installed kernel, held |
| Network | ifupdown, `eth0` DHCP (`net.ifnames=0`), netplan/cloud-init/snapd removed |
| Listeners | `0.0.0.0:22` sshd · `0.0.0.0:80` HAProxy · `127.0.0.1:8000` Windmill · `127.0.0.1:5432` PostgreSQL |
| `root` | password set at build, no SSH login |
| `developer` | `/bin/bash`, SSH key-only, no sudo, no privileged groups, owns `/srv/workspace` |
| `windmill` | system account, `/usr/sbin/nologin`, home `/home/windmill` 750 |
| Flags | `/home/developer/user.txt` `root:developer 640` · `/root/root.txt` `root:root 640` |
| Windmill config | `/etc/windmill.env` `root:windmill 640` (DATABASE_URL, no SUPERADMIN_SECRET) |
| Windmill app admin | `admin@sluice.htb`, random password (recorded off-box only); vendor default account deleted |

## Automation

| What | Runs as | Schedule | Purpose |
|---|---|---|---|
| Windmill schedule `f/ops/workspace_backup` | `windmill` | 03:00 UTC daily | Scenario realism: tars `/srv/workspace` into Windmill's private `/tmp`, keeps 7 days |
| `pagecache-heal.timer` | `root` | every 60 s | **Not installed** (`ENABLE_PAGECACHE_HEAL=0`). HTB now gives each player a dedicated instance, so the shared-instance problem it solved is gone; kept as opt-in |

No cron jobs, no custom firewall rules, no Docker.

## Build pipeline

```
00-kernel.sh   (pass 1) install + pin target kernel → reboot → (pass 2) purge others
01-provision.sh hold kernel/kmod, full userspace upgrade, users, key, flags, PG, Windmill, HAProxy (heal timer only if ENABLE_PAGECACHE_HEAL=1)
02-seed-windmill.sh  workspace content via API; retires vendor default admin (fails if it cannot)
   ── author solves the box by hand ──
03-harden.sh   close unintended paths, sshd, cloud-init, eth0/ifupdown, history → reboot
verify.sh      ~75 checks through the player-facing interfaces; exit 1 on any FAIL
04-finalize.sh remove creds, logs, this repo; power off → export
```

Configuration lives in one file: `build/config.env`.

## Design invariants (what verify.sh enforces)

1. Only 22 and 80 reachable; everything else on loopback.
2. The web foothold yields file **read** as `windmill`, never a flag directly, never a secret that grants app admin.
3. No sudo, SUID, capability, cron, group or writable-service path from `developer` to root other than the intended one.
4. The intended root step cannot be silently patched away (kernel, kmod, unattended-upgrades).
5. The image contains no build tooling, credentials, history or logs.
