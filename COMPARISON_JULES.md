# Google Jules vs. Antigravity DevBox: Side-by-Side Comparison

Evidence-graded comparison between:
- **Google Jules Devbox** — [`sys-dissect/google-jules-sandbox-architecture`](https://github.com/sys-dissect/google-jules-sandbox-architecture) (commit `5b78e8b`, measured `2026-10` to `2026-11-07`, archived ahead of shutdown `2026-12-31`). Uses the Nov 7 corrected findings where prior docs conflicted (e.g., `GUEST_HOST_COMMS.md`, `CROSS_REPO_PROBES.md`).
- **Antigravity DevBox** — this repository (`data/phase1_baseline.json` through `data/phase9d_jules_parity.json`, measured `2026-12-20`).

Labels: `OBSERVED` (directly measured), `INFERRED` (deduced from observed artifacts), `NOT MEASURED`, `OUT OF SCOPE` (intentionally omitted to avoid probing harness/host internals, credentials, or metadata).

---

## 1. Platform, Virtualization & Kernel

| Dimension | Google Jules Devbox (`5b78e8b`) | Antigravity DevBox (This Repo) |
| :--- | :--- | :--- |
| **Measurement Date** | `2026-10` to `2026-11-07` (`OBSERVED`) | `2026-12-20` (`OBSERVED`) |
| **Hypervisor / VMM** | **AWS Firecracker** (`ACPI FIRECK` / `FCAT 20240119`) (`OBSERVED`) | **Cloud Hypervisor** (`DMI: Cloud Hypervisor / cloud-hypervisor`, `BIOS 0`) (`OBSERVED`) |
| **Guest Bus Model** | **`pci=off`**, 4 fixed **Virtio-MMIO** (`0xc0001000–0xc0004000`) (`OBSERVED`) | **Virtio-PCI**, 8 devices (`vendor 0x1af4`) (`OBSERVED`) |
| **Kernel** | `Linux 6.8.0 #1 SMP PREEMPT_DYNAMIC` (GCC `15.2.0`, built `2026-02-20`) (`OBSERVED`) | `Linux 6.18.65 #1-DevBox SMP PREEMPT_DYNAMIC` (GCC `16.2.0`, Binutils `2.46`, built `2026-11-23`) (`OBSERVED`) |
| **Kernel Builder** | `<redacted>@<host>.c.googlers.com` (`OBSERVED`) | `devbox@devbox` (`OBSERVED`) |
| **Loadable Modules** | `# CONFIG_MODULES is not set` (monolithic) (`OBSERVED`) | `# CONFIG_MODULES is not set` (monolithic) (`OBSERVED`) |
| **KASLR** | `# CONFIG_RANDOMIZE_BASE is not set` (`OBSERVED`) | `# CONFIG_RANDOMIZE_BASE is not set` (`OBSERVED`) |
| **OS Base** | Ubuntu 24.04 OCI-minimized (`20260210.1`) (`OBSERVED`) | Ubuntu 24.04.5 LTS (`noble`) (`OBSERVED`) |
| **Init / `systemd`** | `systemd 255` (`overlay-init` pivot_root) (`OBSERVED`) | `systemd 255 (255.4-1ubuntu8.18)` (`/sbin/init → systemd`) (`OBSERVED`) |
| **Clocksource** | `tsc` (`kvm-clock` available) (`OBSERVED`) | `tsc` (`kvm-clock`, `acpi_pm` available; switched `1.55 s` post-boot) (`OBSERVED`) |
| **Snapshot-Fork ACPI** | `FCVMGID:00` (`_SB.VGEN`, `VM_Gen_Counter`), `CONFIG_VMGENID=y`, 5× CRNG fork reseeds (`OBSERVED`) | `VMGENCTR:00` (`acpi:VMGENCTR:VM_GEN_COUNTER:`), `CONFIG_VMGENID=y`; fork reseed events `NOT MEASURED` |
| **Boot Trace Quirks** | None flagged in reviewed docs | `WARNING: CPU: 1 PID: 1 at fs/dax.c:461 dax_insert_entry+0x382/0x390` via `erofs_dax_fault` at `t=3.446 s` (`Not tainted`) (`OBSERVED`) |

---

## 2. CPU, Memory & Measured Compute

| Dimension | Google Jules Devbox | Antigravity DevBox |
| :--- | :--- | :--- |
| **vCPUs / Topology** | `4` vCPUs, 1 socket, `core_id 0–3`, SMT off (`OBSERVED`) | `4` vCPUs, 1 socket, `core_id 0–3`, `smt logical: 1` (`OBSERVED`) |
| **CPU Model / uArch** | `Intel(R) Xeon(R) Processor @ 2.30GHz` (`OBSERVED`) | `Intel(R) Xeon(R) CPU @ 2.00GHz` (Family `6`, Model `85`, Stepping `3` → *Skylake-SP*, `INFERRED`) |
| **Cache Descriptors** | `32K` L1d/i, `256K` L2 per core, `45 MiB` L3 (`OBSERVED`) | `32K` L1d/i & `1024K` L2 paired (`0-1`, `2-3`), `38.5 MiB` L3 (`0-3`) (`OBSERVED`) |
| **Actual Core Sharing** | 4 distinct cores (`OBSERVED` topology) | Bounce `220–241 ns` across all 6 pairs, flat ALU/L1d contention, `4.02×` 4T AVX-512 → **4 independent cores** (`OBSERVED`/`INFERRED`) |
| **Effective L3 Knee** | `NOT MEASURED` | `6–12 MiB` (DRAM `~99.5 ns` by `16 MiB` even at 100% 2 MiB THP via `smaps`) (`OBSERVED`) |
| **CPU Flags (SIMD / Virt)** | `avx`, `avx2`, `aes`, `bmi1/2`, `erms`; no `vmx`/`svm` (`OBSERVED`) | `avx`, `avx2`, `fma`, **`avx512f/dq/bw/vl/cd`**, `aes`; no `vmx`/`svm` (`OBSERVED`) |
| **RAM** | `8 GiB` (`OBSERVED`) | **`15.63 GiB`** (`16,788,353,024` B) (`OBSERVED`) |
| **Swap** | None noted | **`8.0 GiB`** (`/overlay/swapfile`, `prio -2`, no `zram`) (`OBSERVED`) |
| **Scalar / SIMD FP (1T → 4T)** | `NOT MEASURED` | Scalar `2.59` → AVX2 `20.68` / **`82.48`** → AVX-512 `35.05` / **`140.92 GFLOPS`** (`1.69×` AVX2 at 1T) (`OBSERVED`) |
| **`memcpy` BW (1T / 2T / 4T)** | `NOT MEASURED` | `8.02` / `14.55` / **`20.28 GiB/s`** (`256 MiB` × 8, 2× R+W) (`OBSERVED`) |
| **Syscall / IPC Latency (p50)** | `NOT MEASURED` | `getpid` `816 ns`, `clock_gettime` vDSO `50 ns` vs raw `872 ns`, `mmap+touch+munmap` `7,771 ns`, `pipe` `(0,0)` `5.56 µs` vs `(0,1)`/`(0,2)` `~38.1 µs` (`OBSERVED`) |

---

## 3. Virtio Bus & Storage Architecture

| Dimension | Google Jules Devbox | Antigravity DevBox |
| :--- | :--- | :--- |
| **Virtio Devices** | **4 MMIO:** `virtio_blk` (×2), `virtio_net`, `virtio_vsock` (`OBSERVED`) | **8 PCI:** `virtio_console`, `virtio_blk` (×1), `virtio_net`, `virtio_rng`, **`virtiofs`**, **`virtio_pmem`**, `virtio_vsock`, **`virtio_balloon`** (`OBSERVED`) |
| **Lower Rootfs (RO)** | `/dev/vda`: **`4.36 GiB` SquashFS 4.0** (`xz`, `330,916` inodes, epoch-0 timestamp) (`OBSERVED`) | **`/dev/pmem0`: `12 GiB` `erofs` (`nd_pmem` / `virtio-pmem`, `queue/dax=1`)** (`OBSERVED` in `dmesg` + `block_bus_meta`) |
| **Upper Scratch (RW)** | `/dev/vdb`: `100 GiB` `ext4` (`25,656,558` blocks, `1,314,816` reserved / `5.016 GiB`, `6,553,600` inodes; `2026-03-06` snapshot) (`OBSERVED`) | `/dev/vda`: **`100 GiB` `ext4`**, single queue `1/0/0` (**identical geometry**: `25,656,558` blocks, `1,314,816` reserved / `5.016 GiB`, `6,553,600` inodes) (`OBSERVED`) |
| **Host Share Mount** | None (`no 9P/virtiofs/NFS/FUSE`) (`OBSERVED`) | **`julesfs` (`virtiofs`)** at `/.vm/virtiofs` (`3.0T`, `No cache capability`; contents `OUT OF SCOPE`) (`OBSERVED`) |
| **Plugin / Extra Mounts** | None (`OBSERVED`) | `loop0` (`376M` `erofs` `/mnt/disks/gcloud`), `loop1` (`254M` `erofs` `/mnt/disks/antigravity_plugins`), attached at `t≈814 s`; `df -i` `u64` wrap (`OBSERVED`; contents `OUT OF SCOPE`) |
| **Docker / Containerd Backing** | On root overlayfs → **default `overlayfs` fails (`EINVAL`)**; works via `vfs` or `--root /rom/overlay/ctrd-root` (`OBSERVED`) | `/var/lib/docker` & `/var/lib/containerd` **bind-mounted directly on `/dev/vda` (`ext4`)** → **`docker run --rm alpine uname -a` succeeds (`exit_code=0`)** out of the box (`OBSERVED`) |
| **Root Disk Write / Read** | `NOT MEASURED` (structured) | Buffered `256 MiB` seq write `148.84–175.58 MiB/s` (`119.23–156.50` synced); `O_DIRECT` `128 MiB` **`253.54 MiB/s` W / `912.18 MiB/s` R** (`OBSERVED`) |
| **Rand 4K & Flush Latency** | `NOT MEASURED` | `O_DIRECT` read `QD=1`: `2,235` → **`QD=4`: `9,802`** → `QD=16`: `6,418 IOPS` (p99 `22.47 ms`); `pwrite+fdatasync` p50 `1.48 ms`, `mmap+msync` p50 `1.44 ms` (`OBSERVED`) |
| **OverlayFS Metadata** | `NOT MEASURED` | `create+64B` `16.5k/s`, `stat` `421k/s`, `unlink` `92.7k/s`, `create+fdatasync+unlink` `190/s` (`5.26 ms` avg) (`OBSERVED`) |
| **`tmpfs` Growing-`write()` Quirk** | `NOT MEASURED` | Fresh `write()` `153–201 MiB/s` vs overwrite **`4,232 MiB/s` (`21.1×`)** vs `posix_fallocate`+`write` **`0.047 s` (`17.9×`)** (`OBSERVED`) |
| **Disk-Full Reserve Bypass** | Proved `override_creds(&init_cred)` lets UID `1001` consume the 5% root reserve (`OBSERVED`) | `NOT MEASURED` (non-destructive `statvfs` only; same `5.12%` reserve & overlayfs design) |

---

## 4. Networking, DNS, TLS & Egress

| Dimension | Google Jules Devbox | Antigravity DevBox |
| :--- | :--- | :--- |
| **Primary NIC / Driver** | `eth0` (`virtio_net`, `virtio2`), MAC `06:00:c0:a8:00:02` (IP-encoded) (`OBSERVED`) | `enp0s3` (`virtio_net`, `virtio2`, renamed from `eth0` while UP), MAC `02:00:00:00:00:01` (`OBSERVED`) |
| **Subnet & Gateway** | Static boot `192.168.0.2/24` ↔ `192.168.0.1` (`OBSERVED`) | **`192.168.0.2/30`** ↔ `192.168.0.1` (`devbox-gateway.internal`) (`OBSERVED`) |
| **MTU / Qdisc** | `MTU 1500`, `pfifo_fast`, GSO/TSO/GRO `65536` (`OBSERVED`) | **`MTU 1460`** (DF-bit PMTU verified to `1.1.1.1`), `pfifo_fast` (despite `default_qdisc=fq_codel`) (`OBSERVED`) |
| **IPv6** | Metadata IPv6 unreachable; no default v6 noted | Link-local only (`fe80::ff:fe00:1/64`), outbound IPv6 fails `Errno 101` (`OBSERVED`) |
| **DNS & Synthetic VIPs** | `192.168.0.1:53` (`dnsmasq 2.91`); real public IPs (no `198.18/15`) (`OBSERVED`) | `192.168.0.1:53`; real public IPs across 5/5 hosts (no `198.18/15` or TEST-NET) (`OBSERVED`) |
| **Local Custom Root CA** | **None** (`no custom CA`) (`OBSERVED`) | **`/usr/local/share/ca-certificates/jules-rootCA.crt`** (`CN = Jules Sandbox Root CA`, EC P-384, `CA:TRUE`, 10y), baked into `ca-certificates.crt` (`121` certs) (`OBSERVED`) |
| **Public HTTPS TLS Chains** | Direct public CA (no MITM) (`OBSERVED`) | **8/8 public hosts direct TLS 1.3** (no MITM on general public egress) (`OBSERVED`) |
| **Outbound Egress** | Open NAT (`GCP us-central1`, `AS396982`); metadata `169.254.169.254` dropped (`OBSERVED`) | Open IPv4 (`TCP/80,443,53`, `UDP/53,123` all OK); metadata/gateway ports `OUT OF SCOPE` |
| **Loopback / WAN Speed** | `NOT MEASURED` | Loopback C `59.9 µs` p50 / `13.52 Gbps` (Py `54.3 µs` / `14.18 Gbps`); WAN `50 MiB` DL **`235.9 MB/s` e2e** (`2.92 Gbps` body), `10 MiB` UL **`58.1 MB/s` e2e** (`~465 Mbps`); NTP skew `-6.59 ms` (`OBSERVED`) |
| **Gateway `:8080` Git Proxy** | HTTP reverse proxy (`upload-pack` 200, `receive-pack` 401) (`OBSERVED`) | `OUT OF SCOPE` |

---

## 5. Security, Kernel Config, Cgroups & Container Posture

| Dimension | Google Jules Devbox | Antigravity DevBox |
| :--- | :--- | :--- |
| **`CONFIG_SECURITY` / `SECURITYFS`** | **Compiled out (`not set`)** (`OBSERVED`) | **Enabled (`=y`)** (`OBSERVED`) |
| **Active LSM** | **None** (`/sys/kernel/security` absent) (`OBSERVED`) | **`lockdown,capability`** (`APPARMOR` & `YAMA` compiled out) (`OBSERVED`) |
| **`CONFIG_SECCOMP`** | **Compiled out (`not set`)** (`OBSERVED`) | **Enabled (`=y`)** (`OBSERVED`; shell itself has `Seccomp: 0`, Docker uses `builtin`) |
| **`CONFIG_AUDIT` / `FTRACE` / `KEXEC`** | All `not set` (`OBSERVED`) | All `not set` (`OBSERVED`) |
| **`CONFIG_USERFAULTFD` / `LANDLOCK`** | Both `not set` (`ENOSYS`) (`OBSERVED`) | Both `not set` (`ENOSYS`) (`OBSERVED`) |
| **`CONFIG_SECRETMEM` / `IO_URING`** | Both `=y` (`OK` unprivileged) (`OBSERVED`) | Both `=y` (`OK` unprivileged; `features: 0x3ffff`) (`OBSERVED`) |
| **User / Privilege Model** | `jules` (UID `1001`), `CapEff 0`, full `CapBnd`, `NOPASSWD: ALL` (`OBSERVED`) | `antigravity` (UID `1001`), groups `sudo` (`27`), `docker` (`990`), `CapEff 0`, full `CapBnd` (41 caps), `NoNewPrivs 0` (`OBSERVED`) |
| **User Namespaces** | `unshare -Ur`, `-Urn`, mountns+tmpfs `OK` (`OBSERVED`) | `unshare -Ur`, `-Urn`, `-Urmp --fork` `OK`; plain `-n` `EPERM` (`OBSERVED`) |
| **eBPF / Sysctls** | `unprivileged_bpf_disabled=2`, `perf_event_paranoid=2`, `dmesg_restrict=0`, `kptr_restrict=1`, `randomize_va_space=2` (`OBSERVED`) | **Identical:** `unprivileged_bpf_disabled=2`, `perf_event_paranoid=2`, `dmesg_restrict=0`, `kptr_restrict=1`, `randomize_va_space=2` (`OBSERVED`) |
| **Guest Cgroup v2 Limits** | `user.slice` & `system.slice`: `memory.max = max`, `cpu.max = max` (`OBSERVED`) | **`0::/cmdlauncher.slice`**: `memory.max = 16,251,482,112` (**`~15.14 GiB`**), `cpu.max` / `memory.high` / `swap.max` / `pids.max` = `max` (`OBSERVED`) |
| **`/dev/kvm` (Nested KVM)** | Absent (`no vmx/svm`) (`OBSERVED`) | Absent (`no vmx/svm`) (`OBSERVED`) |
| **`/dev/fuse`, `/dev/net/tun`, `/dev/vsock`** | `tun` & `fuse` present, world-writable (`OBSERVED`) | All three present, `crw-rw-rw-` (`0666`) (`OBSERVED`) |
| **CPU Mitigations** | Not detailed in reviewed summary | `PTI`, `IBRS`, `BHI SW loop`, `l1tf`/`mds`/`retbleed` mitigated; **`mmio_stale_data` vulnerable** (`microcode 0x1`) (`OBSERVED`) |

---

## 6. Control Plane, Lifecycle & Toolchains

| Dimension | Google Jules Devbox | Antigravity DevBox |
| :--- | :--- | :--- |
| **Control Plane Transport** | TCP SSH `192.168.0.1 → :22` (`swebot@notty` + `tmux` FIFO + `inotifywait` + 2s `git diff`); VSOCK idle (`OBSERVED`) | `OUT OF SCOPE` (not probed) |
| **Pause / Resume Behavior** | Soft vCPU pause after `10–15 min` idle; warm snapshot-fork across tasks (`OBSERVED`) | Documented persistent VM across pauses; `VMGENCTR:00` present; cross-pause continuity `NOT MEASURED` |
| **Interactive Tunnel (`tailcat`)** | `tailcat v0.7.0` over DERP `:443` documented (`OBSERVED`) | `OUT OF SCOPE` (not tested/installed) |
| **Docker / Containerd Stack** | Docker `29.2.1` (default overlay fails) (`OBSERVED`) | Docker **`29.10.0`**, `containerd v2.4.2`, `runc 1.5.3` (OCI `1.3.0`), default overlayfs works (`OBSERVED`) |
| **Selected Toolchains** | Go `1.24.3`, Python `3.12.13`, Node `22.22.1`, Rust `1.94.0`, Chrome `145`, Playwright, Bun, Flutter, Android SDK (`OBSERVED`) | Go `1.24.3`, Python `3.12.16`, Node `22.23.5`, Rust **`1.100.0`**, Chrome **`158.0.8127.36`**, Playwright **`1.65.2`**, Bun `1.2.14`, `.NET 10.0.115`, Flutter **`3.50.0`**, `sdkmanager 19.0`, `uv 0.13.9`, `ruff 0.17.5` (`OBSERVED`) |

---

## Key Architectural Takeaways (`INFERRED` from `OBSERVED` Deltas)

1. **Direct generational evolution of the same `devbox` lineage:** Identical `ext4` scratch disk geometry (`25,656,558` blocks, `1,314,816` reserved, `6,553,600` inodes), `#1-DevBox` kernel naming, `julesfs` virtiofs label, `jules-rootCA.crt`, identical sysctl hardening tuple, matching `192.168.0.1`/`192.168.0.2` addressing, and upgraded copies of the exact same golden-image toolchain set (Chrome `145 → 158`, Rust `1.94 → 1.100`, Docker `29.2.1 → 29.10.0`).
2. **Hypervisor & storage stack modernized:** Firecracker (`pci=off`, 4 MMIO, SquashFS `4.36 GiB` + ext4, `6.8.0`) → **Cloud Hypervisor** (8 Virtio-PCI incl. `virtiofs`, `virtio_pmem`, `virtio_balloon`, `12 GiB` `erofs` DAX lower rootfs + ext4 + `8 GiB` swapfile, `6.18.65`).
3. **Two classic Jules pain points fixed out of the box:**
   - **Docker overlay-on-overlay `EINVAL` fixed** by bind-mounting `/var/lib/docker` & `/var/lib/containerd` directly to `/dev/vda`.
   - **Guest security framework enabled for container runtimes** (`CONFIG_SECURITY`, `SECURITYFS`, `LOCKDOWN_LSM`, and `SECCOMP` turned from `not set` to `=y`, while still leaving `APPARMOR`/`YAMA`/`LANDLOCK` off and `Seccomp: 0` on normal shell commands).
4. **New trade-offs / artifacts introduced on `6.18.65`:**
   - Boot-time `WARNING: at fs/dax.c:461 dax_insert_entry` from `erofs` + `fs-dax` (`virtio-pmem`).
   - Growing file-backed `tmpfs`/`overlayfs` `write()` stalls at `~153–201 MiB/s` (avoidable `17.9×` via `posix_fallocate` or `7.6×` via `ftruncate+mmap`).
   - `cmdlauncher.slice` now enforces a **`~15.14 GiB` cgroup v2 `memory.max`** cap (unlike Jules' unthrottled slices).
   - `jules-rootCA.crt` is now baked into the system CA bundle (`121` certs), though **8/8** general public HTTPS hosts remained un-intercepted.
