# antigravity-devbox-architecture

Incremental empirical profile of the user-space runtime environment in the Antigravity remote workspace (`devbox`), measured `2026-12-20` across Phases 1–9d.

| Runtime | Hypervisor / Bus | CPU / RAM / Swap | Kernel | Egress / TLS | Docker `overlayfs` | Measured |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Antigravity DevBox | **Cloud Hypervisor (KVM)**, 8 Virtio-PCI | 4 vCPU (*Skylake-SP*, AVX-512), `15.6 GiB` + `8 GiB` swap | `Linux 6.18.65 #1-DevBox` (Ubuntu 24.04.5) | Open IPv4 (`MTU 1460`, no v6); 8/8 public TLS 1.3 direct | **Works out of the box** (`runc 1.5.3`) | `2026-12-20` |

> **Scope:** Standard, read-only user-space system inspection and reproducible measurements. This repository intentionally does **not** dump full environment variables, credentials/tokens, PID 1/harness internals, or contents of `/.vm/virtiofs` or `/mnt/disks/*`. See [`METHODOLOGY.md`](METHODOLOGY.md) for provenance grading, exclusions, and caveats.

## Key Findings (TL;DR)

- Cloud Hypervisor (KVM) with 8 Virtio-PCI devices, 4 vCPU Skylake-SP (AVX-512), 15.6 GiB RAM + 8 GiB swap.
- Immutable `pmem0` `erofs` DAX lower rootfs; benign boot `dax_insert_entry` `WARN_ON` on `6.18.65`.
- `cmdlauncher.slice` cgroup v2 memory cap (~15.14 GiB), enforced by the static musl `cmdlauncher` wrapper enrolling itself before exec.
- Open IPv4 egress (no IPv6); 8/8 direct public TLS 1.3 chains despite `jules-rootCA.crt` (EC P-384, no `nameConstraints`) in the system bundle.
- Docker `overlayfs` (`runc 1.5.3`) works out of the box; unprivileged `user_ns` works.
- Plugin-brokered `gcloud-wrapper` auth guard blocks terminal login; `agy-browser-companion-wrapper` preview is gateway-peer-allowlisted and view-only by default.
- Guest is wide open by design (passwordless sudo, docker group, no seccomp/AppArmor, KASLR off); the VM boundary is the security boundary.
- Phase 12 (2026-12-22): `jules-rootCA.crt` regenerated per session; VM fork/resume reproduced (`uptime -s` +26m32s, identical `boot_id`, `crng reseeded due to virtual machine fork`); boot 5.935s; `docker0` MTU 1500 vs `enp0s3` 1460 mismatch. Detail: [`PHASE12.md`](PHASE12.md).

## Documentation Index

- [`COMPARISON_JULES.md`](COMPARISON_JULES.md) — Full side-by-side delta vs. `sys-dissect/google-jules-sandbox-architecture` (`5b78e8b`)
- [`COMPARISON_TOOLCHAINS.md`](COMPARISON_TOOLCHAINS.md) — Exact version-by-version diff of `/opt/environment_summary.sh` toolchains vs. Jules
- [`COMPARISON_MATRIX.md`](COMPARISON_MATRIX.md) — Cross-platform matrix vs. all 8 `sys-dissect` sibling teardowns
- [`PHASE12.md`](PHASE12.md) — Cross-session CA regeneration, fork/resume CRNG, docker MTU
- [`DEFENSIVE_REVIEW.md`](DEFENSIVE_REVIEW.md) — Evidence-graded defensive posture review and inner-container hardening recipe
- [`BINARIES.md`](BINARIES.md) — Static analysis of guest binaries (cmdlauncher, wrappers) and operator terminal follow-up checks
- [`METHODOLOGY.md`](METHODOLOGY.md) — Provenance rules, limitations, negative results, and scrubbing policy
- [`CITATION.cff`](CITATION.cff) · [`LICENSE`](LICENSE) (MIT) · [`scripts/check_scrub.sh`](scripts/check_scrub.sh)

## Repository Layout

```text
antigravity-devbox-architecture/
├── README.md
├── COMPARISON_JULES.md             # Full side-by-side delta vs. google-jules-sandbox-architecture
├── COMPARISON_TOOLCHAINS.md        # Version-by-version toolchain diff vs. Jules
├── COMPARISON_MATRIX.md            # Cross-platform matrix vs. sys-dissect siblings
├── PHASE12.md                      # Cross-session and pause/resume verification
├── BINARIES.md                     # Guest binaries appendix & operator follow-up checks
├── DEFENSIVE_REVIEW.md             # Defensive posture review & hardening recipe
├── METHODOLOGY.md                  # Provenance grading, exclusions, caveats & scrubbing
├── CITATION.cff
├── LICENSE                         # MIT
├── scripts/
│   ├── check_scrub.sh              # Pre-publish secret/token scrub verifier
│   ├── collect.sh                  # Phase 1 baseline collector (raw snapshots + JSON)
│   ├── phase2_networking.sh        # Phase 2 networking snapshot + loopback benchmark
│   ├── phase3_compute_syscall.c    # Phase 3 C microbenchmark & CPUID probe source
│   ├── phase3_compute_syscall.sh   # Phase 3 collector (compiles/runs probe + raw sysfs)
│   ├── phase4_storage_io.c         # Phase 4 C storage I/O microbenchmark probe source
│   ├── phase4_storage_io.sh        # Phase 4 collector (metadata + queue sysfs + I/O)
│   ├── phase5_confinement.sh       # Phase 5 self-confinement, cgroup v2 & Docker info
│   ├── phase6_net_tls.sh           # Phase 6 DNS, TLS chains, egress matrix & WAN sample
│   ├── phase7_cpu_topology.c       # Phase 7 C probe (bounce, contention, THP, pinned IPC)
│   ├── phase7_cpu_topology.sh      # Phase 7 collector (compiles/runs probe)
│   ├── phase8_storage_deep.c       # Phase 8 C probe (write sweep, QD scaling, tmpfs, meta)
│   ├── phase8_storage_deep.sh      # Phase 8 collector (bus metadata + dirty sysctl + probe)
│   ├── phase9_loopback.c           # Phase 9 C loopback TCP RTT & throughput probe
│   ├── phase9_net_kernel_deep.sh   # Phase 9 NIC/PMTU/WAN/CA/kernel-config/NTP/dmesg collector
│   ├── phase9b_quirks.c            # Phase 9b C probe (tmpfs fresh vs overwrite, anon mmap)
│   ├── phase9b_quirks.sh           # Phase 9b collector (dmesg WARNING, swap, meminfo, probe)
│   ├── phase9c_final_probes.c      # Phase 9c C probe (AVX2/AVX-512, fallocate, THP, io_uring)
│   ├── phase9c_final_probes.sh     # Phase 9c collector (C probes, user_ns, WAN upload)
│   └── phase9d_jules_parity.sh     # Phase 9d safe Jules-parity checks + docker run smoke
└── data/
    ├── phase1_baseline.json        # Structured Phase 1 output
    ├── phase2_networking.json      # Structured Phase 2 output
    ├── phase3_compute_syscall.json # Structured Phase 3 output
    ├── phase4_storage_io.json      # Structured Phase 4 output
    ├── phase5_confinement.json     # Structured Phase 5 output
    ├── phase6_net_tls.json         # Structured Phase 6 output
    ├── phase7_cpu_topology.json    # Structured Phase 7 output
    ├── phase8_storage_deep.json    # Structured Phase 8 output
    ├── phase9_net_kernel_deep.json # Structured Phase 9 output
    ├── phase9b_quirks.json         # Structured Phase 9b output
    ├── phase9c_final_probes.json   # Structured Phase 9c output
    ├── phase9d_jules_parity.json   # Structured Phase 9d output
    └── raw/                        # Raw command outputs used to build JSON
        ├── df_b.txt
        ├── df_h.txt
        ├── environment_summary.txt # Raw /opt/environment_summary.sh output
        ├── free_b.txt
        ├── free_h.txt
        ├── hostname.txt
        ├── id.txt
        ├── lsblk.txt
        ├── lscpu.txt
        ├── nproc.txt
        ├── os-release.txt
        ├── toolchains.tsv
        ├── uname.txt
        ├── phase2/                 # Raw Phase 2 networking outputs
        ├── phase3/                 # Raw Phase 3 CPU/cache/CPUID/syscall outputs
        ├── phase4/                 # Raw Phase 4 storage/overlayfs/I/O outputs
        ├── phase5/                 # Raw Phase 5 confinement/cgroup/Docker outputs
        ├── phase6/                 # Raw Phase 6 DNS/TLS/egress/WAN outputs
        ├── phase7/                 # Raw Phase 7 topology/THP/IPC outputs
        ├── phase8/                 # Raw Phase 8 bus/dirty/QD/tmpfs/metadata outputs
        ├── phase9/                 # Raw Phase 9 NIC/PMTU/CA/config/NTP/dmesg outputs
        ├── phase9b/                # Raw Phase 9b erofs trace, swap, meminfo, tmpfs probe
        ├── phase9c/                # Raw Phase 9c SIMD, fallocate, THP, io_uring, upload
        └── phase9d/                # Raw Phase 9d virtio/ACPI, syscalls, tools, docker run
```

## Reproduce Phase 1

```bash
./scripts/collect.sh
```

`scripts/collect.sh` runs read-only system commands, writes raw outputs to `data/raw/`, and builds `data/phase1_baseline.json` using Python 3 standard library only.

## Phase 1: Baseline Environment Snapshot

Collected at: `2026-12-20T18:12:31.475316+00:00` (see [`data/phase1_baseline.json`](data/phase1_baseline.json)).

### System & Kernel

| Field | Value |
| :--- | :--- |
| Hostname | `devbox` |
| Kernel (`uname -a`) | `Linux devbox 6.18.65 #1-DevBox SMP PREEMPT_DYNAMIC @1795419406 x86_64 x86_64 x86_64 GNU/Linux` |
| OS | `Ubuntu 24.04.5 LTS (Noble Numbat)` (`noble`) |
| User / Groups | `uid=1001(antigravity) gid=1001(antigravity) groups=1001(antigravity),27(sudo),990(docker)` |

### CPU & Virtualization (`lscpu`)

| Field | Value |
| :--- | :--- |
| Architecture | `x86_64` |
| Model Name | `Intel(R) Xeon(R) CPU @ 2.00GHz` (`GenuineIntel`) |
| Topology | 4 vCPUs (`0-3`), 1 socket × 4 cores × 1 thread/core, 1 NUMA node |
| Virtualization | KVM (`full`) |
| Caches | L1d `64 KiB (2 instances)`, L1i `64 KiB (2 instances)`, L2 `2 MiB (2 instances)`, L3 `38.5 MiB (1 instance)` |
| CPU Flags | 92 total; notable SIMD/crypto: `sse4_2`, `avx`, `avx2`, `fma`, `aes`, `avx512f`, `avx512dq`, `avx512bw`, `avx512vl` |

*Observation to examine in a later phase:* `lscpu` reports 4 vCPUs with `1` thread per core, while L1d/L1i/L2 cache entries each report `2 instances`.

### Memory (`free -b`)

| Pool | Total | Used | Free | Available |
| :--- | ---: | ---: | ---: | ---: |
| RAM | `16,788,353,024` B (~15.6 GiB) | `576,557,056` B (~549.9 MiB) | `16,359,096,320` B (~15.2 GiB) | `16,211,795,968` B (~15.1 GiB) |
| Swap | `8,589,930,496` B (~8.0 GiB) | `0` B | `8,589,930,496` B (~8.0 GiB) | — |

### Storage & Mounts (`df -B1` / `lsblk`)

| Mount / Source | Filesystem | Size | Used | Available | Use% |
| :--- | :--- | ---: | ---: | ---: | ---: |
| `/overlay` (`/dev/vda`) | `ext4` (100G virtio disk) | `105,089,261,568` B | `8,610,631,680` B | `91,093,143,552` B | 9% |
| `/` (`overlay`) | `overlay` | `105,089,261,568` B | `8,610,631,680` B | `91,093,143,552` B | 9% |
| `/.vm/virtiofs` (`julesfs`) | virtiofs | `3,242,484,854,784` B | `67,811,319,808` B | `3,174,656,757,760` B | 3% |
| `/mnt/disks/gcloud` (`/dev/loop0`) | `erofs` (376M loop) | `393,199,616` B | `393,199,616` B | `0` B | 100% |
| `/mnt/disks/antigravity_plugins` (`/dev/loop1`) | `erofs` (254M loop) | `264,626,176` B | `264,626,176` B | `0` B | 100% |

Additional unmounted block device reported by [`lsblk.txt`](data/raw/lsblk.txt):
- `pmem0` — `12G` `erofs` disk (no mountpoint listed by `lsblk`).

### Preinstalled Toolchains (`data/raw/toolchains.tsv`)

| Tool | Version String |
| :--- | :--- |
| `git` | `git version 2.56.1` |
| `curl` | `curl 8.5.0 (x86_64-pc-linux-gnu)` (OpenSSL 3.0.13, brotli, zstd, libssh, nghttp2) |
| `rg` | `ripgrep 14.1.0` |
| `jq` | `jq-1.7` |
| `tmux` | `tmux 3.4` |
| `python3` | `Python 3.12.16` |
| `pip3` | `pip 26.3` (`/opt/pyenv/versions/3.12.16/lib/python3.12/site-packages/pip`) |
| `node` | `v22.23.5` |
| `npm` | `12.2.2` |
| `pnpm` | `12.21.0` |
| `yarn` | `1.22.22` |
| `go` | `go version go1.24.3 linux/amd64` |
| `rustc` | `rustc 1.100.0 (0ef1bc386 2026-11-09)` |
| `cargo` | `cargo 1.100.0 (3acc79c0c 2026-11-05)` |
| `java` | `openjdk version "21.0.13.0.3" 2026-10-24` |
| `javac` | `javac 21.0.13.0.3` |
| `gcc` | `gcc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0` |
| `g++` | `g++ (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0` |
| `make` | `GNU Make 4.3` |
| `cmake` | `cmake version 3.28.3` |
| `docker` | `Docker version 29.10.0, build fdd4b8e` |

## Phase 2: Networking Snapshot & Loopback Microbenchmark

Collected at: `2026-12-20T18:29:52.729365+00:00` (see [`data/phase2_networking.json`](data/phase2_networking.json) and `data/raw/phase2/`).

Reproduce:

```bash
./scripts/phase2_networking.sh
```

> **Scope:** Captures standard user-space interface, route, resolver, aggregate socket, and sysctl state, a single HTTPS status/timing check to `https://example.com`, and a self-contained `127.0.0.1` TCP benchmark. Does **not** probe metadata endpoints, host/harness services, proxy internals, or environment variables.

### Interfaces & Addressing (`ip -j addr show`)

| Interface | State | MTU | Qdisc | Link Type | Addresses |
| :--- | :--- | ---: | :--- | :--- | :--- |
| `lo` | `UNKNOWN` | `65536` | `noqueue` | `loopback` | `127.0.0.1/8`, `::1/128` |
| `enp0s3` | `UP` | `1460` | `pfifo_fast` | `ether` | `192.168.0.2/30`, `fe80::ff:fe00:1/64` |
| `sit0` | `DOWN` | `1480` | `noop` | `sit` | — |

### Routing, DNS & Aggregate Sockets

- **IPv4 default route:** `default via 192.168.0.1 dev enp0s3` (`192.168.0.0/30` on-link, `prefsrc 192.168.0.2`)
- **IPv6 routes:** link-local (`fe80::/64`) and multicast (`ff00::/8`) only; no global IPv6 default route
- **DNS (`/etc/resolv.conf`):** `nameserver 192.168.0.1`
- **Notable `/etc/hosts` entries:** `192.168.0.1 devbox-gateway.internal`, `192.168.0.2 devbox`
- **Aggregate sockets (`ss -s`):** `Total: 74`, `TCP: 2` (`estab 0`), `UDP: 2`, `INET: 4`, `RAW: 0`, `FRAG: 0`

### Selected Kernel Networking Sysctls

| Key | Value |
| :--- | :--- |
| `net.ipv4.tcp_congestion_control` | `cubic` (`available: reno cubic`) |
| `net.core.default_qdisc` | `fq_codel` |
| `net.ipv4.ip_forward` | `0` |
| `net.ipv4.ip_local_port_range` | `32768 60999` |
| `net.ipv4.tcp_fastopen` | `1` |
| `net.core.somaxconn` | `4096` |
| `net.ipv4.tcp_rmem` | `4096 131072 33554432` |
| `net.ipv4.tcp_wmem` | `4096 16384 4194304` |
| `net.core.rmem_default` / `rmem_max` | `212992` / `4194304` |
| `net.core.wmem_default` / `wmem_max` | `212992` / `4194304` |

*Observations:*
- `enp0s3` uses `MTU 1460` (common on tunneled/cloud VPC paths) and `pfifo_fast`, while `net.core.default_qdisc` is `fq_codel` (typical when the primary NIC is brought up before sysctl defaults are applied or overridden at link setup).
- Point-to-point `/30` subnet (`192.168.0.2/30` ↔ gateway `192.168.0.1`) serves both default routing and DNS.

### Single Outbound HTTPS Check (`https://example.com`)

| Metric | Value |
| :--- | :--- |
| HTTP Status / Version | `200` / HTTP/`2` |
| TLS Verify Result | `0` (verified) |
| Remote Endpoint | `104.20.23.154:443` |
| DNS Lookup (`time_namelookup`) | `9.52 ms` |
| TCP Connect (`time_connect`) | `15.77 ms` (+`6.25 ms`) |
| TLS Handshake (`time_appconnect`) | `69.08 ms` (+`53.30 ms`) |
| TTFB (`time_starttransfer`) | `77.79 ms` |
| Total (`time_total`) | `78.02 ms` |

### Loopback TCP Microbenchmark (`127.0.0.1`, Python 3 stdlib)

| Test | Parameters | Result |
| :--- | :--- | :--- |
| 1-byte echo RTT (`TCP_NODELAY`) | 1,000 samples (20 warm-up) | min `37.41 µs`, p50 `54.33 µs`, p95 `89.97 µs`, p99 `132.91 µs`, max `238.03 µs`, mean `59.31 µs` |
| Unidirectional TCP stream | 512 MiB in 64 KiB chunks | `0.3029 s` → `1.65 GiB/s` (`14.18 Gbps`) |

## Phase 3: Compute, Cache Topology, CPUID & Syscall Microbenchmarks

Collected at: `2026-12-20T18:38:24.319097+00:00` (see [`data/phase3_compute_syscall.json`](data/phase3_compute_syscall.json), [`scripts/phase3_compute_syscall.c`](scripts/phase3_compute_syscall.c), and `data/raw/phase3/`).

Reproduce:

```bash
./scripts/phase3_compute_syscall.sh
```

`gcc -O2 -pthread -Wall -Wextra` compiled with zero warnings (`data/raw/phase3/probe_compile.err` is empty).

### Hypervisor & CPU Identity (`OBSERVED`)

| Source | Field | Value |
| :--- | :--- | :--- |
| DMI (`/sys/devices/virtual/dmi/id/`) | `sys_vendor` / `product_name` | `Cloud Hypervisor` / `cloud-hypervisor` |
| DMI | `bios_vendor` / `bios_version` | `cloud-hypervisor` / `0` |
| `/sys/hypervisor` | Presence | `not present` |
| `/sys/devices/system/cpu/cpu0/cpufreq` | Presence | `not exposed` |
| CPUID leaf `0x40000000` | `eax` / signature | `0x40000010` / `KVMKVMKVM` (`hypervisor_bit: 1`) |
| CPUID leaf `0x40000001` | `eax` | `0x100fefb` |
| CPUID leaf `1` | Vendor / Family / Model / Stepping | `GenuineIntel` / `6` / `85` (`0x55`) / `3` |
| CPUID brand string | Brand | `Intel(R) Xeon(R) CPU @ 2.00GHz` |
| CPUID leaf `0x0b` | SMT / Core logical counts | `shift 0, logical 1` / `shift 2, logical 4` |
| `/proc/cpuinfo` (`cpu0`) | `microcode` / `cpu MHz` / `cache size` | `0x1` / `1999.999` / `39424 KB` |

*Inferred:* Family `6`, Model `85`, Stepping `3` corresponds to Intel Skylake-SP exposed under **Cloud Hypervisor + KVM** (in contrast to Firecracker in `google-jules-sandbox-architecture`).

### Cache & Core Topology (`data/raw/phase3/cache_topology.tsv`, `cpu_topology.tsv`)

- **OBSERVED:** `cpu_topology.tsv` lists 4 distinct `core_id`s (`0–3`), each with a singleton `thread_siblings_list` (`0`, `1`, `2`, `3`).
- **OBSERVED:** `cache_topology.tsv` groups caches into **two pairs**:
  - `cpu0, cpu1` share `32K` L1d (8-way), `32K` L1i (8-way), and `1024K` L2 (16-way), `64B` line.
  - `cpu2, cpu3` share `32K` L1d (8-way), `32K` L1i (8-way), and `1024K` L2 (16-way), `64B` line.
  - `cpu0–3` share `39424K` (`38.5 MiB`) L3 (11-way).
- **INFERRED:** This resolves the Phase 1 `lscpu` discrepancy (`1` thread/core vs `2` L1/L2 instances) — cache descriptors reflect 2-way sharing per pair (`0-1`, `2-3`) while the virtualized thread/APIC topology presents 4 separate cores.

### Key CPU Vulnerability Mitigations (`data/raw/phase3/vulnerabilities.tsv`)

| Mitigation | Status |
| :--- | :--- |
| `meltdown` | `Mitigation: PTI` |
| `spectre_v1` | `Mitigation: usercopy/swapgs barriers and __user pointer sanitization` |
| `spectre_v2` | `Mitigation: IBRS; IBPB: conditional; STIBP: disabled; RSB filling; PBRSB-eIBRS: Not affected; BHI: SW loop, KVM: SW loop` |
| `l1tf` / `mds` / `retbleed` / `tsx_async_abort` | Mitigated (`PTE Inversion` / `Clear CPU buffers` / `IBRS`) |
| `mmio_stale_data` | `Vulnerable: Clear CPU buffers attempted, no microcode; SMT Host state unknown` |
| `spec_store_bypass` | `Mitigation: Speculative Store Bypass disabled via prctl` |

### Syscall & IPC Latency (`scripts/phase3_compute_syscall.c`)

| Benchmark | Iterations | min | p50 | p95 | p99 | max | mean |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `syscall(SYS_getpid)` | 100,000 | `802 ns` | `816 ns` | `907 ns` | `953 ns` | `126,128 ns` | `875.75 ns` |
| `clock_gettime` (vDSO) | 100,000 | `48 ns` | `50 ns` | `50 ns` | `50 ns` | `36,981 ns` | `51.47 ns` |
| `syscall(SYS_clock_gettime)` | 100,000 | `845 ns` | `872 ns` | `973 ns` | `1,051 ns` | `182,700 ns` | `940.75 ns` |
| `mmap` + touch + `munmap` (4 KiB) | 20,000 | `7,289 ns` | `7,771 ns` | `13,742 ns` | `34,363 ns` | `2,296,164 ns` | `9,073.14 ns` |
| `pipe` 1-byte ping-pong RTT | 20,000 | `5,827 ns` | `38,910 ns` | `59,044 ns` | `88,535 ns` | `340,652 ns` | `41,504.46 ns` |

*Notes:* vDSO `clock_gettime` (`50 ns` p50) is **~17.4×** faster than raw `syscall(SYS_clock_gettime)` (`872 ns` p50). Active PTI + IBRS/BHI software mitigations account for the elevated native KVM syscall floor (`816 ns`), which remains distinguishable from gVisor Sentry `getpid` overhead (`~1,206 ns` in `gemini-notebook-sandbox-architecture`).

### Cache Pointer-Chase Latency Ladder (64 B stride)

| Working Set | Iterations | ns / access |
| ---: | ---: | ---: |
| `16 KiB` | 20,000,000 | `1.94` |
| `32 KiB` | 20,000,000 | `1.94` |
| `48 KiB` | 20,000,000 | `5.40` |
| `64 KiB` | 20,000,000 | `5.40` |
| `128 KiB` | 20,000,000 | `5.39` |
| `256 KiB` | 20,000,000 | `5.43` |
| `512 KiB` | 20,000,000 | `7.43` |
| `1,024 KiB` | 20,000,000 | `15.50` |
| `2,048 KiB` | 20,000,000 | `25.47` |
| `4,096 KiB` | 20,000,000 | `27.85` |
| `8,192 KiB` | 20,000,000 | `99.05` |
| `16,384 KiB` | 5,000,000 | `106.39` |
| `32,768 KiB` | 5,000,000 | `110.40` |
| `65,536 KiB` | 5,000,000 | `117.37` |

*Observations:* Sharp L1d cliff between `32 KiB` (`1.94 ns`) and `48 KiB` (`5.40 ns`) matches the `32K` L1d descriptor. Latency steps up again at `512 KiB`–`1 MiB` (`7.43 → 15.50 ns`) and `2–4 MiB` (`25.47–27.85 ns`), then jumps to `99.05 ns` at `8 MiB` — well below the advertised `38.5 MiB` L3 (consistent with DTLB pressure at 4 KiB pages and/or shared host L3 contention; `INFERRED`).

### Multi-Thread FP Scaling & Memory Copy Bandwidth

| Benchmark | 1 thread | 2 threads | 4 threads |
| :--- | ---: | ---: | ---: |
| FP loop (`150M` iters/thread, `8` ops/iter) | `2.27 GFLOPS` (`0.5288 s`) | `5.12 GFLOPS` (`0.4686 s`, `2.56`/thr) | `10.13 GFLOPS` (`0.4738 s`, `2.53`/thr) |
| `memcpy` bandwidth (`256 MiB` × 8 reps, 2× R+W) | `8.02 GiB/s` (`0.4989 s`) | `14.55 GiB/s` (`0.2750 s`) | `20.28 GiB/s` (`0.1972 s`) |

## Phase 4: Storage, OverlayFS & I/O Characterization

Collected at: `2026-12-20T18:40:11.883379+00:00` (see [`data/phase4_storage_io.json`](data/phase4_storage_io.json), [`scripts/phase4_storage_io.c`](scripts/phase4_storage_io.c), and `data/raw/phase4/`).

Reproduce:

```bash
./scripts/phase4_storage_io.sh
```

> **Scope:** Captures read-only filesystem/mount metadata (`findmnt -T`, `stat -f`, `df -i`), block queue sysfs attributes, and self-cleaning I/O benchmarks inside the repo directory on `/` (`overlay`). Does **not** traverse `/.vm/virtiofs` or `/mnt/disks/*`.

*Build note:* One benign `-Wunused-result` warning on the warm-up `pwrite` call is preserved verbatim in `data/raw/phase4/probe_compile.err`.

### Mount & OverlayFS Topology (`findmnt`, `df -i`)

| Queried Path | Source | FSType | Options / Inodes |
| :--- | :--- | :--- | :--- |
| `/` , `/home/antigravity` , `/tmp` | `overlay` | `overlay` | `rw,relatime,lowerdir=/mnt/lower,upperdir=/mnt/overlay/upper,workdir=/mnt/overlay/work,uuid=on` (`458 / 6,553,600` inodes, 1%) |
| `/overlay` | `/dev/vda` | `ext4` | `rw,relatime,discard` (`458 / 6,553,600` inodes, 1%) |
| `/dev/shm` | `tmpfs` | `tmpfs` | `rw,nosuid,nodev,relatime` |
| `/.vm/virtiofs` | `julesfs` | `virtiofs` | `rw,nosuid,nodev,relatime` (`100,383 / 200,270,880` inodes, 1%) |

### Block Device Queue Attributes (`data/raw/phase4/block_queue.tsv`)

| Device | `ro` | `rotational` | Scheduler | `nr_requests` | Logical / Physical | `discard_max_bytes` | Write Cache |
| :--- | :---: | :---: | :--- | ---: | :--- | ---: | :--- |
| `vda` | `0` | `1` | `[none]` | `128` | `512` / `512` | `2,199,023,255,040` | `write back` |
| `pmem0` | `0` | `0` | *(none)* | *(none)* | `512` / `4096` | `0` | `write back` |
| `loop0` | `1` | `0` | `[none]` | `128` | `512` / `512` | `4,294,966,784` | `write through` |
| `loop1` | `1` | `0` | `[none]` | `128` | `512` / `512` | `4,294,966,784` | `write through` |

Registered filesystems subset (`/proc/filesystems`): `ext4`, `fuseblk`, `fuse`, `fusectl`, `virtiofs`, `overlay`, `erofs`.

### I/O Benchmarks on `/` OverlayFS (temp file in repo dir, unlinked on exit)

| Test | Parameters | Result |
| :--- | :--- | :--- |
| Sequential write (buffered) | 256 MiB, 1 MiB blocks | write-only `148.84 MiB/s` (`1.7199 s`), `fdatasync` `0.4271 s` → **`119.23 MiB/s`** synced |
| Sequential read (page cache) | 256 MiB, 1 MiB blocks | **`5,768.31 MiB/s`** (`0.0444 s`) |
| `O_DIRECT` support | 128 MiB, 1 MiB aligned | **Supported** through overlayfs → ext4 |
| `O_DIRECT` sequential write | 128 MiB, 1 MiB blocks | **`253.54 MiB/s`** (`0.5048 s`) |
| `O_DIRECT` sequential read | 128 MiB, 1 MiB blocks | **`912.18 MiB/s`** (`0.1403 s`) |
| Random 4 KiB `O_DIRECT` read (QD=1) | 2,000 ops over 128 MiB | **`1,851 IOPS`**; min `299.37 µs`, p50 **`452.79 µs`**, p95 `735.12 µs`, p99 `1,520.47 µs`, mean `540.24 µs` |
| Random 4 KiB `pwrite` + `fdatasync` | 1,000 ops over 64 MiB | min `1,098.48 µs`, p50 **`1,476.32 µs`**, p95 `1,990.60 µs`, p99 `3,707.86 µs`, mean `1,577.16 µs` |
| `mmap` dirty 4 KiB + `msync(MS_SYNC)` | 1,000 ops over 16 MiB | min `639.39 µs`, p50 **`1,438.21 µs`**, p95 `1,741.30 µs`, p99 `2,368.07 µs`, mean `1,470.55 µs` |

*Observations:*
- `O_DIRECT` passes through overlayfs to `/dev/vda` (`ext4`), delivering **`253.54 MiB/s` write / `912.18 MiB/s` read** — faster sequential writes than buffered `148.84 MiB/s`.
- Both `pwrite+fdatasync` (`1.48 ms` p50) and `mmap+msync` (`1.44 ms` p50) exhibit consistent ~`1.4–1.5 ms` flush latency, matching a real `ext4` + virtual block flush path (distinct from the `56.3 µs` `9P` Gofer `msync` in `gemini-notebook-sandbox-architecture`).

## Phase 5: Self-Confinement, Cgroup v2 & Container Runtime Posture

Collected at: `2026-12-20T18:41:56.286255+00:00` (see [`data/phase5_confinement.json`](data/phase5_confinement.json) and `data/raw/phase5/`).

Reproduce:

```bash
./scripts/phase5_confinement.sh
```

> **Scope:** Read-only self-inspection (`/proc/self/status`, `/proc/self/ns`, `/proc/self/cgroup`, `/sys/kernel/security/lsm`, `ulimit -a`, selected sysctls, allowlisted `docker info` fields) plus a `ptrace(PTRACE_ATTACH)` check against a **child process spawned by the script itself**. Does **not** inspect PID 1, harness processes, `/proc/cmdline`, proxies, or env vars.

### Process Security & LSM Posture (`OBSERVED`)

| Field | Value |
| :--- | :--- |
| `Uid` / `Gid` / `Groups` | `1001` / `1001` / `27` (`sudo`), `990` (`docker`), `1001` (`antigravity`) |
| `CapInh` / `CapPrm` / `CapEff` / `CapAmb` | `0000000000000000` (none held by unprivileged command) |
| `CapBnd` | `000001ffffffffff` (all 41 Linux capabilities in bounding set) |
| `NoNewPrivs` | `0` |
| `Seccomp` / `Seccomp_filters` | `0` / `0` (disabled) |
| `/sys/kernel/security/lsm` | `lockdown,capability` (no AppArmor, SELinux, or Yama) |
| Own-child `ptrace(PTRACE_ATTACH)` | `attach_ok: true` (`errno: 0`) |
| `Speculation_Store_Bypass` / `IndirectBranch` | `thread vulnerable` / `conditional enabled` |

*Note:* `data/raw/phase5/proc_self_ns.txt` shows standard root-like namespaces (`cgroup`, `ipc`, `mnt`, `net`, `pid`, `time`, `user`, `uts`), and `ulimit -n` is `1024`, `ulimit -l` is `8192 KiB`, `ulimit -c` is `0`, `ulimit -u` is `63996`.

### Cgroup v2 Limits (`0::/cmdlauncher.slice`)

| File | Value |
| :--- | :--- |
| `cgroup.controllers` | `cpuset cpu io memory hugetlb pids` |
| `cgroup.subtree_control` | `cpuset cpu io memory pids` |
| `/cmdlauncher.slice/cpu.max` | `max 100000` (uncapped) |
| `/cmdlauncher.slice/memory.max` | `16251482112` (~`15.14 GiB`, vs `16,788,353,024` B VM total — ~`512 MiB` reserved headroom) |
| `/cmdlauncher.slice/memory.high` | `max` |
| `/cmdlauncher.slice/memory.swap.max` | `max` |
| `/cmdlauncher.slice/pids.max` | `max` |

### Selected Kernel Hardening & Memory Sysctls

| Key | Value |
| :--- | :--- |
| `kernel.yama.ptrace_scope` | `<unavailable>` (Yama LSM absent) |
| `kernel.unprivileged_userns_clone` | `<unavailable>` |
| `kernel.unprivileged_bpf_disabled` | `2` |
| `kernel.dmesg_restrict` | `0` |
| `kernel.kptr_restrict` | `1` |
| `kernel.perf_event_paranoid` | `2` |
| `kernel.randomize_va_space` | `2` |
| `kernel.core_pattern` | `core` |
| `fs.protected_hardlinks` / `symlinks` / `fifos` / `regular` | `1` / `1` / `1` / `2` |
| `fs.suid_dumpable` | `0` |
| `user.max_user_namespaces` | `63996` |
| `vm.swappiness` / `vm.overcommit_memory` | `10` / `0` |
| THP `enabled` / `defrag` | `[madvise]` / `[madvise]` |

### Docker Daemon Posture (`docker info`, allowlisted fields)

| Field | Value |
| :--- | :--- |
| `server_version` | `29.10.0` (reachable without `sudo` via group `990`/`docker`) |
| `driver` | `overlayfs` |
| `cgroup_driver` / `cgroup_version` | `systemd` / `2` |
| `default_runtime` | `runc` |
| `security_options` | `["name=seccomp,profile=builtin", "name=cgroupns"]` |
| `ncpu` / `mem_total_bytes` | `4` / `16,788,353,024` |

*Inferred:* Inside the guest, confinement is intentionally lightweight (`CapBnd` full 41 bits, `Seccomp: 0`, `NoNewPrivs: 0`, no AppArmor/SELinux/Yama, live Docker daemon) — relying on the **Cloud Hypervisor + KVM VM boundary** (Phase 3) and the `~15.14 GiB` `cmdlauncher.slice` memory ceiling for isolation.

## Phase 6: Extended Networking, DNS, TLS Chains & Egress Matrix

Collected at: `2026-12-20T18:43:23.910241+00:00` (see [`data/phase6_net_tls.json`](data/phase6_net_tls.json) and `data/raw/phase6/`).

Reproduce:

```bash
./scripts/phase6_net_tls.sh
```

> **Scope:** Tests documented public endpoints only (`example.com`, `github.com`, `api.github.com`, `pypi.org`, `cloudflare.com`, `1.1.1.1`, `time.cloudflare.com`, `speed.cloudflare.com`) plus directory listing of `/usr/local/share/ca-certificates`. Does **not** probe internal/gateway/metadata endpoints or proxy credentials.

### Local Extra CA Store (`data/raw/phase6/local_ca_dir.txt`)

- **OBSERVED:** `/usr/local/share/ca-certificates/` contains `jules-rootCA.crt` (`664` bytes, timestamp `Dec 20 17:54`).

### DNS Resolution & Synthetic-IP Check (`data/raw/phase6/dns_results.json`)

| Host | Latency | IPv4 Count | IPv6 Count | Synthetic IPv4 (`198.18/15`, TEST-NET)? |
| :--- | ---: | ---: | ---: | :---: |
| `example.com` | `3.31 ms` | 2 (`104.20.23.154`, `172.66.147.243`) | 2 | `false` |
| `github.com` | `1.18 ms` | 1 (`57.155.223.240`) | 0 | `false` |
| `api.github.com` | `2.60 ms` | 1 (`20.205.243.168`) | 0 | `false` |
| `pypi.org` | `0.75 ms` | 4 (`151.101.{0,64,128,192}.223`) | 4 | `false` |
| `cloudflare.com` | `0.53 ms` | 2 (`104.16.132.229`, `104.16.133.229`) | 2 | `false` |

### TLS Certificate Chain Verification (`data/raw/phase6/tls_*.txt`)

| Host | TLS / Cipher | Handshake | Issuer (Observed) | Root / Chain | Verify |
| :--- | :--- | ---: | :--- | :--- | :--- |
| `example.com` | `TLSv1.3` / `TLS_AES_256_GCM_SHA384` | `11.60 ms` | `Cloudflare TLS Issuing ECC CA 3` (`SSL Corporation`) | `SSL.com TLS ECC Root CA 2022` | `0 (ok)` |
| `github.com` | `TLSv1.3` / `TLS_AES_128_GCM_SHA256` | `9.76 ms` | `Sectigo Public Server Authentication CA DV E36` | `Sectigo Public Server Authentication Root E46` | `0 (ok)` |
| `pypi.org` | `TLSv1.3` / `TLS_AES_128_GCM_SHA256` | `7.64 ms` | `GlobalSign Atlas R46 DV TLS CA 2026 Q4` | `GlobalSign Root R46` | `0 (ok)` |
| `cloudflare.com` | `TLSv1.3` / `TLS_AES_256_GCM_SHA384` | `9.49 ms` | `WE1` (`Google Trust Services`) | `GTS Root R4` | `0 (ok)` |

*Inferred:* Although `jules-rootCA.crt` is installed locally, general public HTTPS traffic to these 4 hosts was **not** TLS-intercepted or re-signed — all returned genuine public CA chains (contrasting with the always-MITM egress proxies measured in `meta-muse-sandbox-architecture`, `anthropic-claude-sandbox-architecture`, and `vercel-sandbox-architecture`).

### Public Port / Protocol Egress Matrix (`data/raw/phase6/egress_matrix.json`)

| Probe | Result | Latency | Notes |
| :--- | :---: | ---: | :--- |
| `TCP/443` `example.com` | `ok` | `3.04 ms` | — |
| `TCP/80` `example.com` | `ok` | `3.06 ms` | — |
| `UDP/53` `1.1.1.1` | `ok` | `2.91 ms` | `61` B DNS reply from `1.1.1.1` |
| `TCP/53` `1.1.1.1` | `ok` | `4.16 ms` | `61` B DNS reply |
| `UDP/123` `time.cloudflare.com` | `ok` | `5.62 ms` | `48` B NTP reply from `162.159.200.1` |
| `TCP/443` IPv6 `example.com` | `fail` | `0.13 ms` | `Errno 101: Network is unreachable` |

### Bounded WAN Download Sample (`10 MiB`, `speed.cloudflare.com`)

- `10,485,760` bytes, HTTP/`1.1 200`, `ssl_verify_result: 0`
- Timing: DNS `6.61 ms`, TCP `9.12 ms`, TLS `51.06 ms`, TTFB `75.68 ms`, total **`100.79 ms`**
- Average end-to-end rate (including handshake + TTFB): **`104,038,814 B/s` (`~99.2 MiB/s` / `~832 Mbps`)**
- Post-TTFB body phase (`25.11 ms` for `10 MiB`): single short-burst sample only (not sustained WAN capacity).

## Phase 7: Compute, Core-Pairing, L3-vs-TLB & Pinned IPC Deep-Dive

Collected at: `2026-12-20T18:48:59.187097+00:00` (see [`data/phase7_cpu_topology.json`](data/phase7_cpu_topology.json), [`scripts/phase7_cpu_topology.c`](scripts/phase7_cpu_topology.c), and `data/raw/phase7/`).

Reproduce:

```bash
./scripts/phase7_cpu_topology.sh
```

`gcc -O2 -pthread -Wall -Wextra` compiled with zero warnings (`probe_compile.err` empty).

### Cross-vCPU Cache-Line Bounce Matrix (200k bounces × 3 runs)

| Pair | Run 1 | Run 2 | Run 3 | Mean |
| :---: | ---: | ---: | ---: | ---: |
| `(0, 1)` | `239.90 ns` | `243.78 ns` | `240.72 ns` | **`241.47 ns`** |
| `(0, 2)` | `239.30 ns` | `231.32 ns` | `235.87 ns` | **`235.50 ns`** |
| `(0, 3)` | `231.68 ns` | `244.21 ns` | `244.16 ns` | **`240.02 ns`** |
| `(1, 2)` | `226.44 ns` | `240.84 ns` | `240.90 ns` | **`236.06 ns`** |
| `(1, 3)` | `232.10 ns` | `251.35 ns` | `218.47 ns` | **`233.97 ns`** |
| `(2, 3)` | `221.28 ns` | `219.35 ns` | `218.62 ns` | **`219.75 ns`** |

### Core Contention (ALU & L1d 16 KiB) and Warmed FP Scaling

| Test | `solo_0` | `(0, 1)` | `(0, 2)` | `(0, 3)` | `(2, 3)` |
| :--- | ---: | ---: | ---: | ---: | ---: |
| ALU loop (`150M` iters) | `0.2631 s` | `0.2632 / 0.2665 s` | `0.2644 / 0.2637 s` | `0.2628 / 0.2646 s` | `0.2660 / 0.2658 s` |
| L1d 16 KiB (`100M` iters) | `0.0964 s` | `0.0965 / 0.0986 s` | `0.0965 / 0.0978 s` | `0.0964 / 0.0970 s` | `0.1265 / 0.0975 s` |

- **Per-vCPU warmed FP (3 trials, GFLOPS):** `cpu0`: `2.60 / 2.59 / 2.59`, `cpu1`: `2.53 / 2.54 / 2.59`, `cpu2`: `2.60 / 2.60 / 2.58`, `cpu3`: `2.57 / 2.60 / 2.59`.
- **Warmed FP scaling (3 trials, GFLOPS):** `1t_cpu0`: `2.60 / 2.59 / 2.60`, `2t_cpu0_1`: `5.00 / 4.81 / 5.00`, `2t_cpu0_2`: `5.17 / 5.16 / 5.13`, `4t_all`: **`10.11 / 10.24 / 10.19`** (~`3.93×` single-thread).

*Resolution (Phase 1/3 anomaly):* Warm-up eliminated Phase 3's cold-start `2.27 GFLOPS` 1T dip. Uniform `~220–241 ns` bounce latency across all 6 pairs, zero ALU/L1d slowdown on `(0,1)`, and `3.93×` 4-thread FP scaling indicate **4 independent execution cores** rather than 2 SMT-paired cores (the `0-1`/`2-3` `shared_cpu_list` cache entries do not manifest strong SMT contention). Caveat: `2t_cpu0_1` trailed `2t_cpu0_2` by ~`4%` (`4.94` vs `5.15 GFLOPS` mean), and `pipe_0_1`/`eventfd_0_1` showed lower `min` than `(0,2)`.

### L3 Cliff vs. DTLB (`MADV_NOHUGEPAGE` vs. `MADV_HUGEPAGE`)

| Working Set | `MADV_NOHUGEPAGE` (ns) | `MADV_HUGEPAGE` (ns) |
| ---: | ---: | ---: |
| `2 MiB` | `26.20` | `25.85` |
| `4 MiB` | `26.92` | `26.57` |
| `6 MiB` | `26.51` | `26.43` |
| `8 MiB` | `39.15` | `32.30` |
| `12 MiB` | `68.34` | `67.22` |
| `16 MiB` | `99.21` | `99.55` |
| `24 MiB` | `106.38` | `104.59` |
| `32 MiB` | `113.46` | `104.76` |
| `48 MiB` | `110.82` | `112.56` |
| `64 MiB` | `115.22` | `112.61` |

*Resolution:* `MADV_HUGEPAGE` shaved only `~6.8 ns` at `8 MiB` (`39.15 → 32.30 ns`) and did **not** shift the `12–16 MiB` DRAM plateau (`67.22 → 99.55 ns`), indicating the knee well below the advertised `38.5 MiB` L3 is **not** purely DTLB-driven (consistent with a shared host physical L3; caveat: hugepage backing was advisory and not separately verified via `smaps`).

### Pinned `pipe` & `eventfd` Ping-Pong RTT (10,000 samples)

| Pair / Primitive | min | p50 | p95 | p99 | max | mean |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| `pipe` `(0, 0)` | `4,862 ns` | **`5,556 ns`** | `6,669 ns` | `7,909 ns` | `58,146 ns` | `5,855.17 ns` |
| `pipe` `(0, 1)` | `5,636 ns` | **`38,182 ns`** | `62,990 ns` | `121,833 ns` | `4,168,844 ns` | `44,925.23 ns` |
| `pipe` `(0, 2)` | `9,870 ns` | **`38,042 ns`** | `55,396 ns` | `84,893 ns` | `943,282 ns` | `40,455.13 ns` |
| `eventfd` `(0, 0)` | `4,639 ns` | **`5,320 ns`** | `6,381 ns` | `10,689 ns` | `209,940 ns` | `5,649.89 ns` |
| `eventfd` `(0, 1)` | `5,364 ns` | **`37,847 ns`** | `64,896 ns` | `128,967 ns` | `3,144,702 ns` | `43,288.64 ns` |
| `eventfd` `(0, 2)` | `9,349 ns` | **`37,809 ns`** | `59,752 ns` | `97,464 ns` | `1,805,932 ns` | `41,981.39 ns` |

*Resolution (Phase 3 anomaly):* Same-vCPU context switch is **`~5.3–5.6 µs` p50**, whereas cross-vCPU wakeup adds **`~32.5 µs`** (`~37.8–38.2 µs` p50) regardless of primitive (`pipe` vs `eventfd`) or pair (`0-1` vs `0-2`), consistent with KVM cross-vCPU wakeup / IPI latency (`INFERRED`).

## Phase 8: Storage Backing Attribution & I/O Deep-Dive

Collected at: `2026-12-20T18:51:11.463236+00:00` (see [`data/phase8_storage_deep.json`](data/phase8_storage_deep.json), [`scripts/phase8_storage_deep.c`](scripts/phase8_storage_deep.c), and `data/raw/phase8/`).

Reproduce:

```bash
./scripts/phase8_storage_deep.sh
```

`gcc -O2 -pthread -Wall -Wextra` compiled with zero warnings (`probe_compile.err` empty).

### Block Bus Attribution & Filtered Mounts (`data/raw/phase8/block_bus_meta.txt`, `proc_mounts_filtered.txt`)

- **`vda`:** `/sys/devices/pci0000:00/0000:00:02.0/virtio1`, `DRIVER=virtio_blk`, `queue/dax=0`.
- **`pmem0`:** `/sys/devices/pci0000:00/0000:00:06.0/virtio5/ndbus0/region0/namespace0.0`, `DEVTYPE=nd_namespace_io`, `DRIVER=nd_pmem`, **`queue/dax=1`** (`virtio-pmem`, with `btt0.0`, `dax0.0`, `pfn0.0` under `/sys/bus/nd/devices`).
- **`/mnt/lower`:** not accessible in this mount namespace (`mnt_lower_meta.txt`); `erofs` loop mounts (`loop0`, `loop1`) appear read-only with `cache_strategy=readaround`.
- **Direct `/dev/vda` (`ext4`) bind mounts:** `/overlay`, `/var/lib/docker`, `/var/lib/containerd`, and `/var/lib/disk-mounts` all mount `/dev/vda` directly (container storage bypasses root overlayfs).

### Buffered Write Sweep (`1 MiB` blocks) & `vm.dirty_*` Control

`vm.dirty_ratio = 20`, `vm.dirty_background_ratio = 10` (`dirty_bytes = 0`, `dirty_expire_centisecs = 3000`, `dirty_writeback_centisecs = 500`).

| Size | Write-only Time / Rate | `fdatasync` | Total Synced Rate |
| ---: | ---: | ---: | ---: |
| `16 MiB` | `0.0262 s` / **`610.67 MiB/s`** | `0.0139 s` | `399.48 MiB/s` |
| `64 MiB` | `0.3434 s` / **`186.37 MiB/s`** | `0.0239 s` | `174.25 MiB/s` |
| `256 MiB` | `1.4580 s` / **`175.58 MiB/s`** | `0.1778 s` | `156.50 MiB/s` |
| `512 MiB` | `2.9162 s` / **`175.57 MiB/s`** | `0.3848 s` | `155.10 MiB/s` |

- **`/dev/shm` (`tmpfs`) control (`128 MiB`):** seq write **`192.03 MiB/s`**, seq read **`4,432.02 MiB/s`**, `mmap+msync` 4 KiB p50 **`2.75 µs`** (p99 `4.36 µs`, `1,000` samples).

*Resolution (Phase 4 buffered-vs-`O_DIRECT` inversion):* With `dirty_background_ratio = 10` (~`1.5 GiB` threshold), `64–512 MiB` writes do **not** hit dirty-writeback throttling. Pure in-RAM `tmpfs` itself wrote at only `192.03 MiB/s` — matching buffered overlayfs `175.57 MiB/s` — indicating **fresh 4 KiB page-fault / zeroing overhead** dominates buffered sequential allocation, whereas `O_DIRECT` (`253.54 MiB/s` in Phase 4) bypasses page-cache allocation. Meanwhile, `fdatasync` of `512 MiB` took only `0.3848 s` (`~1.33 GiB/s` effective flush).

### `O_DIRECT` Random 4 KiB Read Queue-Depth Scaling (`128 MiB`)

| QD | Total Ops | Wall Time | IOPS | p50 | p99 | max |
| :---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `1` | 2,000 | `0.8949 s` | **`2,235`** | `402.13 µs` | `2,372.86 µs` | `4,498.05 µs` |
| `4` | 6,000 | `0.6121 s` | **`9,802`** | `354.54 µs` | `759.66 µs` | `3,239.13 µs` |
| `16` | 9,600 | `1.4958 s` | **`6,418`** | `640.88 µs` | `22,470.89 µs` | `105,215.98 µs` |

*Observation:* IOPS scales **`4.39×`** from `QD=1` (`2,235`) to `QD=4` (`9,802`), then drops at `QD=16` (`6,418`, p99 jumping `~30×` to `22.47 ms` — consistent with 16 threads contending on 4 vCPUs and/or virtio-blk queueing saturation).

### OverlayFS Metadata Ops/s (temp dir in repo, cleaned on exit)

| Operation | Count | Elapsed | Rate / Avg |
| :--- | ---: | ---: | ---: |
| `create` + 64 B `write` + `close` | 1,000 | `0.0606 s` | **`16,500 ops/s`** |
| `stat` | 1,000 | `0.0024 s` | **`421,037 ops/s`** |
| `unlink` | 1,000 | `0.0108 s` | **`92,727 ops/s`** |
| `create` + 64 B + `fdatasync` + `unlink` | 200 | `1.0526 s` | **`190.0 ops/s`** (`5.26 ms` avg) |

## Phase 9: Network, TLS, Kernel Config & Boot Hardware Deep-Dive

Collected at: `2026-12-20T18:53:13.649818+00:00` (see [`data/phase9_net_kernel_deep.json`](data/phase9_net_kernel_deep.json), [`scripts/phase9_loopback.c`](scripts/phase9_loopback.c), and `data/raw/phase9/`).

Reproduce:

```bash
./scripts/phase9_net_kernel_deep.sh
```

`gcc -O2 -pthread -Wall -Wextra` compiled with zero warnings (`probe_compile.err` empty).

### NIC Driver, Path MTU, C Loopback Baseline & `50 MiB` WAN Sample

- **`enp0s3` driver:** `virtio_net` (`MODALIAS=virtio:d00000001v00001AF4`, `tx_queue_len=1000`, `addr_assign_type=0`); `ethtool` is not installed.
- **Path MTU = `1460` verified:** `ping -M do -s 1432 1.1.1.1` (`1460` B IP) got `2/2` replies (`1.80–2.18 ms`, `ttl=60`). `1433` B (`1461` B IP) failed locally (`message too long, mtu=1460`). UDP DF probe matched (`1432` sent, `1433` `Errno 90`).
- **C loopback baseline (`10,000` samples, unpinned):**
  - 1-byte `TCP_NODELAY` echo RTT: min `39.18 µs`, p50 **`59.90 µs`**, p95 `89.17 µs`, p99 `126.52 µs`, mean `64.00 µs` — matching Phase 2's Python `54.33 µs` p50, showing **cross-vCPU KVM wakeup + TCP stack** (not Python overhead) dominates unpinned loopback RTT.
  - 512 MiB TCP stream (`64 KiB` chunks): `0.3176 s` → **`1.57 GiB/s` (`13.52 Gbps`)**.
- **`50 MiB` WAN download (`speed.cloudflare.com`, HTTP/1.1):**
  - `52,428,800` B in `0.2222 s` total (`DNS 5.6 ms`, `TCP 8.0 ms`, `TLS 47.4 ms`, `TTFB 78.5 ms`) → **`235.9 MB/s` (`~1.89 Gbps`)** end-to-end.
  - Post-TTFB body phase (`0.1437 s`): **`2,918.71 Mbps` (~`2.92 Gbps`)**.

### Local CA Metadata & 4 Additional Public Dev TLS Hosts

- **`/usr/local/share/ca-certificates/jules-rootCA.crt` (public X.509 only):**
  - Subject / Issuer: `CN = Jules Sandbox Root CA` (self-signed, `CA:TRUE`, `Certificate Sign, CRL Sign`)
  - Key: EC P-384 (`id-ecPublicKey`, 384-bit)
  - Validity: `Dec 20 16:54:17 2026 GMT` → `Dec 20 17:54:17 2036 GMT`
  - SHA-256: `08dd25663a10575ecde82a14e1e949a34529ce54a915c310d75165ca781b6903` — **`in_system_bundle: true`** (`121` certs in `/etc/ssl/certs/ca-certificates.crt`)
- **Additional dev registries (all direct public CA chains, TLS 1.3):**
  - `registry.npmjs.org` → `Google Trust Services` (`WE6`, `16.41 ms`)
  - `proxy.golang.org` → `Google Trust Services` (`WR2`, `13.46 ms`)
  - `crates.io` → `GlobalSign` (`Atlas R3 DV TLS CA 2025 Q4`, `13.81 ms`)
  - `www.googleapis.com` → `Google Trust Services` (`WR2`, `6.58 ms`)

*Summary across Phases 6 & 9:* **8/8** tested public HTTPS endpoints presented genuine public CA chains despite `jules-rootCA.crt` being trusted in the system bundle.

### Kernel Config (`/proc/config.gz`), Clocksource, NTP & Runtime Stack

- **Clocksource:** `tsc` (available: `tsc kvm-clock acpi_pm`). Uptime at capture: `3230.48 s`.
- **NTP skew vs `time.cloudflare.com` (`162.159.200.1`):** **`-6.587 ms`** (RTT `4.263 ms`).
- **Runtime versions:** `runc 1.5.3` (OCI spec `1.3.0`), `containerd v2.4.2`, `systemd 255 (255.4-1ubuntu8.18)`, `/sbin/init → systemd`.
- **`/proc/config.gz` (subset):** `CONFIG_VIRTIO_BLK=y`, `CONFIG_VIRTIO_NET=y`, `CONFIG_VIRTIO_PMEM=y`, `CONFIG_VIRTIO_FS=y`, `CONFIG_EROFS_FS=y`, `CONFIG_OVERLAY_FS=y`, `CONFIG_EXT4_FS=y`, `CONFIG_LIBNVDIMM=y`, `CONFIG_DEV_DAX=y`, `CONFIG_FS_DAX=y`, `CONFIG_SECCOMP=y`, `CONFIG_BPF_SYSCALL=y`, `CONFIG_USER_NS=y`, `CONFIG_KVM_GUEST=y`, `CONFIG_MITIGATION_IBRS_ENTRY=y`, `CONFIG_MITIGATION_CALL_DEPTH_TRACKING=y`, `CONFIG_SECURITY_LOCKDOWN_LSM=y`; **`# CONFIG_SECURITY_APPARMOR is not set`**, **`# CONFIG_SECURITY_YAMA is not set`** (confirming Phase 5).

### Filtered `dmesg` Hardware Init Highlights (`data/raw/phase9/dmesg_hw_filtered.txt`)

- Kernel build: `Linux version 6.18.65 (devbox@devbox) (gcc (GCC) 16.2.0, GNU ld (GNU Binutils) 2.46) #1-DevBox SMP PREEMPT_DYNAMIC`
- VMM / Clock: `DMI: Cloud Hypervisor cloud-hypervisor, BIOS 0`, `Hypervisor detected: KVM`; switched `kvm-clock` (`1.49 s`) → **`tsc`** (`1.55 s`).
- Storage & Net:
  - `virtiofs virtio4: virtio_fs_setup_dax: No cache capability`
  - **`virtio_blk virtio1: 1/0/0 default/read/poll queues`** (single queue — explains part of Phase 8's `QD=16` collapse!)
  - `nd_pmem namespace0.0: unable to guarantee persistence of writes`
  - **`erofs (device pmem0): mounted with root inode @ nid 36.`** (`3.12 s`) and `erofs_dax_fault` (`3.45 s`) — **directly confirms `pmem0` (`12G` `erofs` `virtio-pmem`) backs the hidden root lowerdir!**
  - `virtio_net virtio2 enp0s3: renamed from eth0 (while UP)` (`3.99 s`)
  - `erofs (device loop0)` and `erofs (device loop1)` mounted at `~814.3 s` uptime.

## Phase 9b: Quirk Checks (`dax_insert_entry` WARNING, Swap Backing & `tmpfs` First-Touch)

Collected at: `2026-12-20T18:56:08.387489+00:00` (see [`data/phase9b_quirks.json`](data/phase9b_quirks.json), [`scripts/phase9b_quirks.c`](scripts/phase9b_quirks.c), and `data/raw/phase9b/`).

Reproduce:

```bash
./scripts/phase9b_quirks.sh
```

`gcc -O2 -Wall -Wextra` compiled with zero warnings (`probe_compile.err` empty).

### 1. Boot `WARN_ON` on `erofs` + `fs-dax` (`dmesg_erofs_dax_trace.txt`)

- At `t=3.445532 s`, `PID 1 (init)` triggers:
  - **`WARNING: CPU: 1 PID: 1 at fs/dax.c:461 dax_insert_entry+0x382/0x390`** (`Not tainted 6.18.65 #1-DevBox PREEMPT(none)`)
  - Call trace: `dax_fault_iter` ← `dax_iomap_pte_fault` ← `dax_iomap_fault` ← **`erofs_dax_fault`** ← `__do_fault` ← `exc_page_fault`
  - Immediately followed by `systemd[1]` starting at `t=3.470771 s`.

### 2. Swap Backing Attribution (`swap_backing.txt`)

- **`/overlay/swapfile`** — `8G` (`8,388,604 KiB`), priority `-2`, `0 B` used, no `zram` devices.
- Boot `dmesg` line (`t=3.210386 s`): `Adding 8388604k swap on /mnt/overlay/swapfile. Priority:-2 extents:11 across:9093116k Dsc`.
- Accounts for nearly all of the `8.1G` baseline used space reported on `/overlay` in Phase 1.

### 3. `/dev/shm` (`tmpfs`) Fresh Write vs. Overwrite & Anonymous `mmap` (`128 MiB`)

| Test | Time | Rate / Cost |
| :--- | ---: | ---: |
| `tmpfs` `write()` Pass 1 (fresh allocation) | `0.6380 s` | **`200.63 MiB/s`** (~`19.5 µs` / 4 KiB page) |
| `tmpfs` `write()` Pass 2 (overwrite in-place) | `0.0302 s` | **`4,232.27 MiB/s`** (**`21.1×`** faster) |
| `tmpfs` `write()` Pass 3 (overwrite in-place) | `0.0305 s` | **`4,202.94 MiB/s`** |
| `tmpfs` `read()` (warm) | `0.0289 s` | **`4,433.93 MiB/s`** |
| Anon `mmap` 4 KiB stride first-touch | `0.0842 s` | **`1,519.37 MiB/s` eq.** (**`2.57 µs` / page**) |
| Anon `mmap` `memset` after touch | `0.0199 s` | **`6,444.94 MiB/s`** |
| Anon `mmap` cold `memset` Pass 1 | `0.0909 s` | **`1,408.47 MiB/s`** |
| Anon `mmap` cold `memset` Pass 2 | `0.0202 s` | **`6,340.60 MiB/s`** |

*Resolution:* Overwriting pre-allocated `tmpfs` pages jumped **`21.1×`** (`200.63 → 4,232.27 MiB/s`), and anonymous RAM cold allocation (`2.57 µs`/page, `1,408.47 MiB/s`) was **`7.0–7.6×` faster** than fresh `tmpfs` `write()` (`~19.5 µs`/page). That **rules out host EPT first-touch faulting** as the cause — the extra `~17 µs` per fresh 4 KiB page is specific to **file-backed / `shmem` new-folio `write()` allocation** in this runtime (`OBSERVED`, exact kernel path not profiled further).

## Phase 9c: AVX-512 Scaling, `tmpfs` `fallocate`, THP `smaps`, `io_uring` & WAN Upload

Collected at: `2026-12-20T19:02:44.740812+00:00` (see [`data/phase9c_final_probes.json`](data/phase9c_final_probes.json), [`scripts/phase9c_final_probes.c`](scripts/phase9c_final_probes.c), and `data/raw/phase9c/`).

Reproduce:

```bash
./scripts/phase9c_final_probes.sh
```

*Build note:* One benign `-Wunused-parameter` warning (`end` in `read_smaps_anon_huge`) is preserved verbatim in `data/raw/phase9c/probe_compile.err`.

### 1. Scalar vs. AVX2 vs. AVX-512 FMA Throughput (`100M` iters/thread)

| Variant | Threads | Wall Time | Aggregate GFLOPS | Per-Thread GFLOPS | Scaling |
| :--- | :---: | ---: | ---: | ---: | :--- |
| `scalar_1t` (SSE2) | 1 | `0.3083 s` | **`2.59`** | `2.59` | `1.00×` |
| `avx2_1t` (256-bit FMA) | 1 | `0.1547 s` | **`20.68`** | `20.68` | **`7.98×`** vs scalar |
| `avx512_1t` (512-bit FMA) | 1 | `0.1826 s` | **`35.05`** | `35.05` | **`1.69×`** vs AVX2 (~`15%` freq drop) |
| `avx2_4t` | 4 | `0.1552 s` | **`82.48`** | `20.62` | **`3.99×`** vs `avx2_1t` |
| `avx512_4t` | 4 | `0.1817 s` | **`140.92`** | `35.23` | **`4.02×`** vs `avx512_1t` |

*Resolution:* `avx512_1t` hitting `1.69×` AVX2 (not `2.00×`) matches Skylake-SP's AVX-512 frequency license step-down (~`0.85×` clock), while `4.02×` scaling at 4 threads under full 512-bit FMA saturation strongly confirms **4 physically independent cores** (no SMT contention).

### 2. `tmpfs` Growing `write()` vs. `ftruncate+mmap` vs. `posix_fallocate` (`128 MiB`)

| Path | Elapsed | Rate |
| :--- | ---: | ---: |
| `fresh_write` (`write()`, no prealloc) | `0.8356 s` | **`153.18 MiB/s`** |
| `ftruncate` + `mmap` cold `memcpy` | `0.1096 s` | **`1,168.30 MiB/s`** (**`7.6×`** faster) |
| `ftruncate` + `mmap` warm `memcpy` | `0.0216 s` | **`5,923.31 MiB/s`** |
| `posix_fallocate` (`rc=0`) | `0.0173 s` | — |
| `write()` after `posix_fallocate` | `0.0294 s` | **`4,360.67 MiB/s`** (`0.0467 s` combined → **`17.9×`** faster) |

*Resolution:* Pre-allocating with `posix_fallocate` eliminated the `~153–200 MiB/s` cliff completely (`0.8356 s → 0.0467 s`), isolating the Phase 8/9b bottleneck specifically to the **growing file-backed `write()` per-page allocation path** rather than `tmpfs` memory bandwidth or host EPT faulting.

### 3. `MADV_HUGEPAGE` Verification, `io_uring`, `user_ns` & `/overlay` Access

| Check | Result |
| :--- | :--- |
| `MADV_HUGEPAGE` (`32 MiB` aligned, `/proc/self/smaps`) | `madvise_rc=0`, `Size=32768 kB`, `Rss=32768 kB`, **`AnonHugePages=32768 kB` (100% 2 MiB THP)** |
| `io_uring_setup` (8 entries) | **`supported: true`**, `errno: 0`, `features: 0x3ffff` |
| Unprivileged `user_ns` (`unshare -Ur true`) | **`ok=true`** |
| `/overlay` direct write (`uid 1001`, non-sudo) | `drwxr-xr-x root:root`, **`writable_by_user=false`** |

*Closes Phase 7 caveat:* Confirming `100%` `AnonHugePages` backing validates that the `12–16 MiB` DRAM plateau (`99.55 ns`) is **not** DTLB-driven.

### 4. Bounded `10 MiB` WAN Upload (`speed.cloudflare.com/__up`)

- `10,485,760` bytes, HTTP/`1.1 200`, `ssl_verify_result: 0`
- Timing: DNS `10.16 ms`, TCP `12.50 ms`, TLS `51.27 ms`, TTFB `53.83 ms`, total **`180.54 ms`**
- Average end-to-end rate: **`58.08 MB/s` (`~464.6 Mbps`)**

## Phase 9d: Safe Jules-Parity Checks & Docker Smoke Test

Collected at: `2026-12-20T19:12:45Z` (see [`data/phase9d_jules_parity.json`](data/phase9d_jules_parity.json) and `data/raw/phase9d/`).

Reproduce:

```bash
./scripts/phase9d_jules_parity.sh
```

> **Scope:** Read-only `/proc/config.gz`, virtio/ACPI bus enumeration, `/dev` node permissions, unprivileged self-syscalls, `statvfs("/")`, `logind.conf`, extra toolchain versions, and `docker run --rm alpine uname -a` (image removed afterward). Does **not** inspect PID 1, harness IPC, `sudo` root caps, `vsock` CID 2, or metadata endpoints.

### 1. Virtio-PCI Device Map (8 devices, `vendor 0x1af4`) & ACPI `VMGENCTR`

| Device | Virtio ID | Driver |
| :--- | :---: | :--- |
| `virtio0` | `0x0003` | `virtio_console` |
| `virtio1` | `0x0002` | `virtio_blk` (`/dev/vda`) |
| `virtio2` | `0x0001` | `virtio_net` (`enp0s3`) |
| `virtio3` | `0x0004` | `virtio_rng` |
| `virtio4` | `0x001a` | `virtiofs` (`julesfs` at `/.vm/virtiofs`) |
| `virtio5` | `0x001b` | `virtio_pmem` (`pmem0` `12G` `erofs` DAX) |
| `virtio6` | `0x0013` | `vmw_vsock_virtio_transport` (`vsock`) |
| `virtio7` | `0x0005` | `virtio_balloon` |

- **ACPI snapshot-fork device:** `VMGENCTR:00` (`acpi:VMGENCTR:VM_GEN_COUNTER:`) is present alongside `CONFIG_VMGENID=y`.
- **`/dev` nodes:** `/dev/kvm` **absent** (`No such file or directory`); `/dev/fuse`, `/dev/net/tun`, and `/dev/vsock` are `crw-rw-rw-` (`0666`); `/dev/ttyS0` is `crw-rw---- root:dialout`.

### 2. Extended Kernel Config Parity (`data/raw/phase9d/kernel_config_parity.txt`)

- **Enabled (`=y`):** `CONFIG_SECURITY`, `CONFIG_SECURITYFS`, `CONFIG_SECURITY_LOCKDOWN_LSM`, `CONFIG_SECCOMP`, `CONFIG_VMGENID`, `CONFIG_SECRETMEM`, `CONFIG_IO_URING`, `CONFIG_MEMFD_CREATE`, `CONFIG_FUSE_FS`, `CONFIG_VIRTIO_CONSOLE`, `CONFIG_STACKPROTECTOR_STRONG`, `CONFIG_RANDOMIZE_KSTACK_OFFSET`, `CONFIG_STRICT_KERNEL_RWX`, `CONFIG_FORTIFY_SOURCE`, `CONFIG_BPF_UNPRIV_DEFAULT_OFF`.
- **Disabled (`not set`):** `CONFIG_MODULES` (monolithic), `CONFIG_RANDOMIZE_BASE` (KASLR off), `CONFIG_AUDIT`, `CONFIG_FTRACE`, `CONFIG_KEXEC`, `CONFIG_KEXEC_FILE`, `CONFIG_USERFAULTFD`, `CONFIG_SECURITY_APPARMOR`, `CONFIG_SECURITY_YAMA`, `CONFIG_SECURITY_LANDLOCK`, `CONFIG_HARDENED_USERCOPY`.

### 3. Unprivileged Syscall Matrix & User Namespaces

- **Syscalls (`uid 1001`):** `memfd_create` **`OK`**, `memfd_secret` **`OK`**, `userfaultfd` `ENOSYS`, `kexec_load` `ENOSYS`, `landlock_create_ruleset` `ENOSYS`, `bpf(BPF_MAP_CREATE)` `EPERM` (`unprivileged_bpf_disabled=2`). *(Note: `perf_event_open` and `open_by_handle_at` were called with `NULL` pointers and returned `EFAULT` prior to permission checks.)*
- **Namespaces:** `unshare -Ur id -u` → `0` (`OK`), `unshare -Urn true` (`OK`), `unshare -Urmp --fork true` (`OK`), plain `unshare -n true` (`Operation not permitted`).
- **Extra sysctls & `logind`:** `fs.epoll.max_user_watches=3646909`, `kernel.io_uring_disabled=0`, `/etc/systemd/logind.conf` has no active overrides (`[Login]` only).

### 4. `statvfs("/")`, Extra Toolchains & Docker `overlayfs` Smoke Test

- **`statvfs("/")` (non-destructive):** `f_blocks=25,656,558` (`97.872 GiB`), `f_bfree=23,547,690` (`89.827 GiB`), `f_bavail=22,232,874` (`84.812 GiB`), **`reserved_blocks=1,314,816`** (**`5.016 GiB`, `5.12%`**), `f_files=6,553,600` (`f_ffree=6,552,386`).
- **Extra toolchains (`extra_toolchains.tsv`):** `google-chrome 158.0.8127.36`, `playwright 1.65.2`, `clang`/`clang++ 18.1.3`, `ninja 1.11.1`, `bun 1.2.14`, `dotnet 10.0.115`, `php 8.3.6`, `ruby 3.2.3`, `flutter 3.50.0`, `uv 0.13.9`, `poetry 2.5.1`, `ruff 0.17.5`, `pytest 9.2.0`, `sdkmanager 19.0`, `adb 1.0.41`, `dockerd 29.10.0`.
- **Docker smoke test:** **`docker run --rm alpine uname -a` succeeded (`exit_code=0`) out of the box** using `overlayfs` directly on `/dev/vda` (`/var/lib/docker`, `/var/lib/containerd`) → `Linux 0e2f85889ccb 6.18.65 #1-DevBox SMP PREEMPT_DYNAMIC @1795419406 x86_64 Linux`.

## Phase 10: Synthesis, Comparisons & Publishing Prep

- [`COMPARISON_JULES.md`](COMPARISON_JULES.md) — Full 6-section comparison vs. `google-jules-sandbox-architecture` (`5b78e8b`)
- [`COMPARISON_TOOLCHAINS.md`](COMPARISON_TOOLCHAINS.md) — Exact `/opt/environment_summary.sh` diff (`2026-03` vs `2026-11`), backed by [`data/raw/environment_summary.txt`](data/raw/environment_summary.txt)
- [`COMPARISON_MATRIX.md`](COMPARISON_MATRIX.md) — Cross-platform matrix vs. all 8 `sys-dissect` sibling teardowns
- [`PHASE12.md`](PHASE12.md) — Cross-session CA regeneration, fork/resume CRNG, docker MTU
- [`DEFENSIVE_REVIEW.md`](DEFENSIVE_REVIEW.md) — Evidence-graded defensive review & inner-container hardening recipe
- [`METHODOLOGY.md`](METHODOLOGY.md) — Provenance rules, deliberate exclusions, limitations, and negative results
- [`CITATION.cff`](CITATION.cff), [`LICENSE`](LICENSE) (MIT), and [`scripts/check_scrub.sh`](scripts/check_scrub.sh)

### Remaining Optional / `NOT MEASURED` Items
- Cross-pause/resume continuity test (`date -u`, `/proc/uptime`, NTP skew before/after a live conversation pause).
- `open_by_handle_at` verified Phase 12: `EPERM` user / `ESTALE` root (see `PHASE12.md`).

## License & Cite This

Released under the [MIT License](LICENSE).

```bibtex
@misc{badve2026antigravity,
  author = {Badve, Onkar (sys-dissect)},
  title  = {antigravity-devbox-architecture: Empirical User-Space Profile of the Antigravity DevBox VM},
  year   = {2026},
  url    = {https://github.com/sys-dissect/antigravity-devbox-architecture}
}
```
