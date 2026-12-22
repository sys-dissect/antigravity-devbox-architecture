# antigravity-devbox-architecture

Incremental empirical profile of the user-space runtime environment in the Antigravity remote workspace (`devbox`), measured `2026-12-20` across Phases 1–9d, with Phase 12 cross-session verification `2026-12-22`.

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
- [`PHASES.md`](PHASES.md) — Phase 1-10 measurement detail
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
├── PHASES.md                       # Phase 1-10 measurement detail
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
