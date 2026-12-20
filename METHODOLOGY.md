# Methodology, Provenance & Limitations

## Evidence Grading

Every claim in this repository is tagged with one of four labels:

- **`OBSERVED`** — Directly measured by a script in `scripts/` with raw output preserved in `data/raw/` and summarized in `data/phase*.json`.
- **`INFERRED`** — Architectural or mechanistic deduction drawn from `OBSERVED` measurements (e.g., mapping CPUID `6/85/3` to Intel Skylake-SP, attributing cross-vCPU wakeup `+32.5 µs` to KVM IPI/`hlt` exit latency).
- **`NOT MEASURED`** — Outside what was executed in this run (e.g., cross-pause continuity, disk-full reserve bypass, `/proc/config.gz` flags not grepped, cross-session variance).
- **`OUT OF SCOPE`** — Intentionally not probed (see exclusions below).

## Scripted Phases vs Operator Follow-Up Checks

Phases 1–9d are scripted, read-only user-space measurements with raw artifacts in `data/raw/`. `BINARIES.md` additionally records unscripted operator follow-up checks: static analysis of guest binaries without execution, `sudo -n true`, `sudo ss`, and CA-related environment variable names. These remain characterization only — no runtime harness probing and no credential/token reading.

## Deliberate Scope Exclusions

To remain strictly within normal, read-only user-space measurement and avoid probing host/harness boundaries:

- No inspection of PID 1 internals, orchestrator processes, IPC/Unix sockets, `/proc/<other_pid>/*`, or `environ` dumps.
- No reading or copying of credential/token files (e.g., `/opt/antigravity/tokens`).
- No directory traversal or content inspection of `/.vm/virtiofs`, `/mnt/disks/gcloud`, or `/mnt/disks/antigravity_plugins` (only `df`/`stat -f`/`findmnt`/mount metadata).
- No probing of undocumented host/gateway services, metadata endpoints (`169.254.169.254`), `vsock` CID 2 ports, or subnet peer scans.
- No persistent tunneling/inbound-access tools (`tailcat`, DERP relays, session keepers).
- No destructive resource saturation (e.g., 100% disk fill) or `sudo` privilege-escalation tests (only `sudo apt-get update` + read-only `apt-get -s upgrade` simulation was discussed).

## Key Limitations & Caveats

1. **Single-session snapshot:** All measurements come from one VM session on `2026-12-20` (`devbox`; region not measured in-guest — timezone `Etc/UTC`, no region artifact observed). Pool heterogeneity across regions/times is `NOT MEASURED`.
2. **Ad-hoc microbenchmarks:** Short single-pass or 3-trial probes (e.g., `10 MiB`/`50 MiB` Cloudflare downloads, `10 MiB` upload) reflect burst behavior on one host at one moment, not long-term SLA throughput.
3. **Minor compiler warnings preserved verbatim in the original 2026-12-20 raw logs (`probe_compile.err`), subsequently cleaned up in `scripts/`:**
   - `data/raw/phase4/probe_compile.err`: one `-Wunused-result` warning on the warm-up `pwrite` line.
   - `data/raw/phase9c/probe_compile.err`: one `-Wunused-parameter` warning (`end` in `read_smaps_anon_huge`).
   - Phases 3, 7, 8, 9, and 9b compiled with zero warnings (`-Wall -Wextra`).
4. **Syscall probe caveat (Phase 9d):** `perf_event_open` and `open_by_handle_at` were invoked with `NULL` arguments and returned `EFAULT` prior to permission checking. `perf_event_open` was subsequently verified with a valid `perf_event_attr` as `EACCES` (`perf_event_paranoid=2`, see `BINARIES.md`); only `open_by_handle_at` remains unverified with non-NULL arguments.
5. **Cross-pause continuity:** Conversation pause/resume preservation is documented platform behavior, **not** independently measured across a live pause boundary in this repo.
6. **Guest root ext4 UUID:** `data/raw/phase9/dmesg_hw_filtered.txt` and `data/raw/phase9b/dmesg_erofs_dax_trace.txt` include the ephemeral guest ext4 filesystem UUID (`adef33c7-...`). No secrets or user credentials are stored.

## Notable Negative Results

- `/dev/kvm` is absent and neither `vmx` nor `svm` is exposed (`lscpu.txt`), ruling out nested hardware-accelerated KVM.
- `CONFIG_SECURITY_APPARMOR`, `CONFIG_SECURITY_YAMA`, `CONFIG_SECURITY_LANDLOCK`, `CONFIG_AUDIT`, `CONFIG_FTRACE`, `CONFIG_MODULES`, `CONFIG_RANDOMIZE_BASE`, `CONFIG_USERFAULTFD`, and `CONFIG_KEXEC` are all compiled out.
- `userfaultfd`, `kexec_load`, and `landlock_create_ruleset` return `ENOSYS`; `bpf(BPF_MAP_CREATE)` returns `EPERM` (`unprivileged_bpf_disabled=2`).
- Global IPv6 routing is absent (`Errno 101: Network is unreachable` to `example.com:443`).
- `ethtool` is not preinstalled.
- `/mnt/lower` is hidden/inaccessible in the post-boot mount namespace (attributed to `pmem0` `erofs` via `dmesg`).
- `overlayfs` `write()`/`tmpfs` fresh growing-`write()` did **not** suffer from host EPT faulting or `vm.dirty_*` throttling; `posix_fallocate` proved the slowdown is specific to the growing file-backed `write()` allocation path.
- `jules-rootCA.crt` is trusted in the system bundle, yet **8/8** tested public HTTPS hosts returned genuine public CA chains (no general public TLS interception).

## Scrubbing Policy

Before publishing or pushing to a public remote, run:

```bash
./scripts/check_scrub.sh
```

The checker scans all git-tracked files (excluding itself) for private key blocks, common token/API-key prefixes, Authorization headers, and token-path references.

Note: 0-byte `*.err` files in `data/raw/` are intentionally retained as provenance of empty stderr.
