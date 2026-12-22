# Guest Binaries Appendix (static analysis, 2026-12-20)

Extracted by the operator from the guest and analyzed statically. No binary was executed during analysis.

| File | Size | SHA-256 |
| :--- | ---: | :--- |
| `/usr/local/bin/cmdlauncher` | 83,232 | `379ef13ed475a0783241a93b3dd12556683bb97cc0b3dca5e1a67573d3ef0ce0` |
| `agy-browser-companion-wrapper` | 1,649 | `ac1a809958260cfd1431f835632b72fe428c17e04cd83c9b9ae59596488dbd0f` |
| `gcloud-wrapper` | 6,555 | `10aff1544b9d796eccf1f78f1a1eb788592c7d8174b98e1c575b12828a3b9019` |
| `/opt/environment_summary.sh` | 3,847 | `ff6cec1738ec2d1130bf2df0a34f887fb88be10830d6497455052f9d7a31cccb` |

## cmdlauncher
Statically linked, not stripped, musl libc. Usage: `cmdlauncher [-u user] [-g group] [-w dir] [-e KEY=VAL] [-t timeout_ms] command [args...]`. Enrolls itself in `/sys/fs/cgroup/cmdlauncher.slice/cgroup.procs`, loads environment from `CMDLAUNCHER_ENV_FILE` or `/etc/environment`, applies setgroups/setregid/setreuid, chdir, then execvp. No network or IPC strings. This is the mechanism behind the `cmdlauncher.slice` memory ceiling.

## agy-browser-companion-wrapper
Binds browser preview `0.0.0.0:18090`, peer-allowlisted to gateway `192.168.0.1`, view-only by default (`--preview_allow_takeover` defaults false). Origins file validated: root-owned, no symlinks, strict mode allowlist.

## gcloud-wrapper
Consumer-auth guard, sentinel-gated (`/etc/antigravity/gcloud-auth-guard.enabled`). Blocks manual `auth login`, service-account activation, credential-file override, direct access-token env, and flags-file. Accepts only Antigravity-managed token files under `/opt/antigravity/tokens/<plugin>/access_token` with plugin-ID allowlist. Terminal gcloud auth is deliberately brokered through plugins.

## Terminal follow-up checks — OBSERVED (operator terminal check, unscripted — no raw artifact in data/raw/)
- Passwordless sudo verified: `sudo -n true` rc=0.
- `jules-rootCA.crt`: EC P-384, CA:TRUE, Certificate/CRL Sign, **no nameConstraints extension**; SHA-256 `08:DD:25:66:3A:10:57:5E:CD:E8:2A:14:E1:E9:49:A3:45:29:CE:54:A9:15:C3:10:D7:51:65:CA:78:1B:69:03`.
- CA wired into SDK runtimes via env names: `AWS_CA_BUNDLE`, `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `SSL_CERT_FILE`, `GRPC_DEFAULT_SSL_ROOTS_FILE_PATH`, `PIP_CERT`.
- Listening TCP (sudo ss): only systemd-resolved stubs `127.0.0.53/54:53`. No harness TCP listener visible in guest.
- `perf_event_open` with valid attr: `EACCES` (`perf_event_paranoid=2` enforced).
- PSI not compiled in: no `/proc/pressure/*`.
- Balloon never inflated: `nr_balloon_pages 0`, inflate/deflate 0.
- CPU steal negligible idle and under 4-core load (+9 ticks/10s).
- Region not measured in-guest: timezone `Etc/UTC`, no region artifact observed.
- Kernel builder string is `devbox@devbox` (GCC 16.2.0); the Jules-image builder identifier does not appear in this image's kernel or in `/opt`, `/usr/local`, `/etc` (grep, operator terminal check).
- Terminal access path: host → vsock port 10022 → `/.vm/bin/vsock-ssh-listener` → per-connection `/.vm/bin/dropbear -i` (inetd mode, host key `/.vm/etc/host_key`, `-s` no password auth, `-vv` via kernel cmdline `jules.dropbear-flags=-vv`). No guest TCP listener; `SSH_CONNECTION` is synthetic loopback. Static IP and `console=hvc0` are baked into kernel cmdline.
- Cross-session check 2026-12-22 (fresh boot 03:44 UTC, via operator terminal): `jules-rootCA.crt` regenerated per session (new SHA-256 fingerprint, validity from provisioning time; differs from 2026-12-20 session). Same shape: 4 vCPU, 15 GiB RAM, 8 GiB swap, identical cmdline, passwordless sudo.
- Boot 5.935s total (3.204s kernel + 2.730s userspace). tmpfs 7.9G each on `/run`, `/.vm`, `/dev/shm`, `/var/lib/systemd`. No `docker0` until Docker starts; `enp0s3` MTU 1460. Egress colo ORD (Cloudflare trace, egress characterization only). `vda` ext4 100G at `/overlay`, `pmem0` erofs 12G, erofs loop mounts for gcloud/antigravity_plugins.
- Docker 29.10.0 overlayfs; `docker0` MTU 1500 vs `enp0s3` MTU 1460 (mismatch confirmed, classic silent-stall risk inside containers).
- `open_by_handle_at` with valid struct: `EPERM` as user, `ESTALE` as root. Phase 9d syscall caveats fully closed.
- Pause/resume reproduced 2026-12-22: `uptime -s` shifted 03:44:49 -> 04:11:21 UTC (+26m32s) with identical `boot_id`; uptime 1:23 vs 1:50 wall. dmesg: `random: crng reseeded due to virtual machine fork` at 6541s. VM fork/resume with CRNG reseed confirmed.
