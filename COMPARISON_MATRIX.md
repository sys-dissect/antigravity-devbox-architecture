# Cross-Platform Sandbox Matrix (`sys-dissect` Series)

Positions **Antigravity DevBox** (`2026-12-20`) alongside the 8 environments cataloged in [`sys-dissect`](https://github.com/sys-dissect). Sibling cells reflect each repository's published profile summary (`sys-dissect/README.md`).

| Teardown | Runtime / Isolation | CPU / RAM | Kernel | Egress / TLS | Persistence | Measured |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Antigravity DevBox** *(this repo)* | **Cloud Hypervisor VM (KVM)**, 8 Virtio-PCI | 4 vCPU (*Skylake-SP*, AVX-512), `15.6 GiB` + `8 GiB` swap | `Linux 6.18.65 #1-DevBox` (Ubuntu 24.04.5) | Open IPv4 (`MTU 1460`, no v6); **8/8 public TLS 1.3 direct** (`jules-rootCA.crt` in bundle) | Documented per-conversation (pause/resume `NOT MEASURED`); `VMGENCTR:00` present | `2026-12-20` |
| [Google Jules](https://github.com/sys-dissect/google-jules-sandbox-architecture) | **AWS Firecracker microVM (KVM)**, `pci=off`, 4 MMIO | 4 vCPU (`avx2`), `8 GiB` | `Linux 6.8.0` custom devbox (Ubuntu 24.04) | Open outbound NAT (HTTPS/UDP), no custom CA / no MITM | Durable within task, ephemeral across tasks (`FCVMGID:00` snapshot-fork) | `2026-10`–`11-07` |
| [Meta Muse](https://github.com/sys-dissect/meta-muse-sandbox-architecture) | Cloud Hypervisor VM + `systemd-nspawn` cell | 2 vCPU, `8 GiB` | `Linux 7.0.0-38-generic` (Ubuntu 24.04.5) | TLS-intercepting proxy, synthetic DNS (`198.18.0.0/15`) | Home dir durable across redeploys | `2026-09-29` |
| [Gemini Spark](https://github.com/sys-dissect/gemini-spark-sandbox-architecture) | gVisor Sentry (A); Cloud Hypervisor + Docker (B) | 2 vCPU, `5 GiB` (A) | `4.19.0-gvisor` ABI (A); `6.12` (B) | Air-gap, zero routes (A) | 9P Gofer workspace (A); XFS (B) | `2026-10` / B `11-19` |
| [Gemini Notebook](https://github.com/sys-dissect/gemini-notebook-sandbox-architecture) | gVisor Sentry | 8 vCPU, `8 GiB` | `4.19` ABI emulated (Debian 12) | Air-gap (`ENETUNREACH`) | 9P Gofer workspace, ephemeral overlay root | `2026-11` |
| [Anthropic Claude](https://github.com/sys-dissect/anthropic-claude-sandbox-architecture) | Firecracker microVM | 1 vCPU, `4 GiB` | `Linux 6.18.44-fc` (Ubuntu 24.04.5) | Allowlist gateway, TLS re-signed; TEST-NET synthetic net | Root disk persists per chat; `~120 s` idle replacement | `2026-12-14` |
| [OpenAI ChatGPT](https://github.com/sys-dissect/openai-chatgpt-sandbox-architecture) | Kata Containers microVM | 5 vCPU, `4 GiB` | `Linux 6.18.64` (Debian 13) | No usable egress; DNS/TCP fail | `NOT MEASURED` | `2026-12-13` |
| [Vercel Sandbox](https://github.com/sys-dissect/vercel-sandbox-architecture) | Firecracker microVM | 2 vCPU, `4 GiB` | `Linux 6.18.56` | Full NAT + TLS MITM proxy; `25`/`445`/`UDP 123` blocked | 45-min Hobby session; persistence `NOT MEASURED` | `2026-11-23` |
| [JioPC VDI](https://github.com/sys-dissect/jiopc-architecture-whitepaper) | Azure VM (`Standard_D8ls_v5`), Accops HyWorks | 8 vCPU Xeon `8370C`, `16 GiB` | Not stated in README head | Mandatory HTTP proxy, direct `80`/`443` blocked | Only `$HOME` (NFSv4.1) survives sessions | `2026-09` |

For the detailed Jules-to-Antigravity delta (kernel config, bus devices, storage benchmarks, and Docker behavior), see [`COMPARISON_JULES.md`](COMPARISON_JULES.md) and [`COMPARISON_TOOLCHAINS.md`](COMPARISON_TOOLCHAINS.md).
