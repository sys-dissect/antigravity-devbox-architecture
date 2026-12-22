# Phase 12 — Cross-session and pause/resume verification (2026-12-22)

Operator terminal checks on a fresh session (boot 2026-12-22 03:44 UTC), unscripted, no raw artifact in data/raw/.

- Cross-session check 2026-12-22 (fresh boot 03:44 UTC, via operator terminal): `jules-rootCA.crt` regenerated per session (new SHA-256 fingerprint, validity from provisioning time; differs from 2026-12-20 session). Same shape: 4 vCPU, 15 GiB RAM, 8 GiB swap, identical cmdline, passwordless sudo.
- Boot 5.935s total (3.204s kernel + 2.730s userspace). tmpfs 7.9G each on `/run`, `/.vm`, `/dev/shm`, `/var/lib/systemd`. No `docker0` until Docker starts; `enp0s3` MTU 1460. Egress colo ORD (Cloudflare trace, egress characterization only). `vda` ext4 100G at `/overlay`, `pmem0` erofs 12G, erofs loop mounts for gcloud/antigravity_plugins.
- Docker 29.10.0 overlayfs; `docker0` MTU 1500 vs `enp0s3` MTU 1460 (mismatch confirmed, classic silent-stall risk inside containers).
- `open_by_handle_at` with valid struct: `EPERM` as user, `ESTALE` as root. Phase 9d syscall caveats fully closed.
- Pause/resume reproduced 2026-12-22: `uptime -s` shifted 03:44:49 -> 04:11:21 UTC (+26m32s) with identical `boot_id`; uptime 1:23 vs 1:50 wall. dmesg: `random: crng reseeded due to virtual machine fork` at 6541s. VM fork/resume with CRNG reseed confirmed.
