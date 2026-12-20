# Defensive Architecture & Posture Review

Strictly defensive review grounded in `OBSERVED` measurements from Phases 1–9d. No offensive testing, boundary-bypass attempts, or internal harness probing was performed.

---

## 1. Threat Model

This environment is a **per-conversation, isolated Cloud Hypervisor + KVM virtual machine**. Within the guest, the unprivileged user (`antigravity`, UID `1001`) belongs to `sudo` and `docker` groups, with passwordless sudo verified (`sudo -n true` rc=0, 2026-12-20 terminal check) and operates with `Seccomp: 0`, full `CapBnd`, and no AppArmor/Yama/Landlock LSM.

**Design consequence:** The **hypervisor VM boundary** (Cloud Hypervisor + KVM) is the real security boundary — not intra-guest UID separation. Any untrusted repository code, build script, or dependency hook run directly on the guest should be assumed to have full guest-VM reach.

---

## 2. Measured Defensive Strengths (`OBSERVED`)

| Layer | Control / Property | Evidence |
| :--- | :--- | :--- |
| **Virtualization** | Hardware VM isolation via Cloud Hypervisor + KVM; no `/dev/kvm`, no `vmx`/`svm` | Phase 3, Phase 9d |
| **Immutable Base** | `pmem0` (`12 GiB` `erofs` DAX) lower rootfs; `loop0`/`loop1` read-only `erofs`; `/overlay` `0755 root:root` | Phases 1, 4, 9, 9c |
| **Kernel Build** | Monolithic (`CONFIG_MODULES` off), `CONFIG_KEXEC` off, `CONFIG_STACKPROTECTOR_STRONG=y`, `CONFIG_STRICT_KERNEL_RWX=y`, `CONFIG_FORTIFY_SOURCE=y`, `CONFIG_RANDOMIZE_KSTACK_OFFSET=y` | Phase 9d |
| **Runtime Hardening** | `randomize_va_space=2`, `unprivileged_bpf_disabled=2`, `perf_event_paranoid=2`, `kptr_restrict=1`, `suid_dumpable=0`, `fs.protected_{hardlinks,symlinks,fifos}=1`, `fs.protected_regular=2` | Phase 5 |
| **CPU Mitigations** | `PTI` (Meltdown), `IBRS` + `BHI` SW loop (Spectre v2), `l1tf`, `mds`, `retbleed`, `tsx_async_abort` mitigated | Phase 3 |
| **Memory Cap** | `cmdlauncher.slice` enforces `memory.max = 16,251,482,112` B (`~15.14 GiB`, leaving `~512 MiB` headroom below VM total) | Phase 5 |
| **Container Runtime** | Docker `29.10.0` / `runc 1.5.3` includes `seccomp` (`builtin`) and `cgroupns` | Phases 5, 9, 9d |
| **Public TLS** | `8/8` tested public HTTPS hosts verified genuine public CA chains (TLS 1.3); IPv6 global egress disabled | Phases 6, 9 |

---

## 3. Defensive Gaps & Hardening Observations

| Area | Finding (`OBSERVED`) | Risk / Practical Implication | Defensive Recommendation |
| :--- | :--- | :--- | :--- |
| **Intra-guest trust** | `uid 1001` in `sudo` + `docker`; `CapBnd = 0x1ffffffffff` (41 caps); `Seccomp: 0`; `NoNewPrivs: 0`; `APPARMOR`/`YAMA`/`LANDLOCK` compiled out | Untrusted scripts/deps executed directly on the guest can escalate inside the VM | Wrap untrusted builds/tests in a locked-down inner container (see §4) or avoid co-locating sensitive files with untrusted code |
| **Unbounded DoS slices** | `cmdlauncher.slice` sets `cpu.max`, `memory.high`, `memory.swap.max`, `pids.max` all to `max` (with `8 GiB` swapfile and `io_uring` enabled) | Runaway jobs/fork bombs can thrash the guest VM before hitting `memory.max` | Apply per-job limits (`--pids-limit`, `--memory`, `ulimit -u/-n`, `timeout`) for untrusted workloads |
| **Open IPv4 egress** | `TCP/80,443,53`, `UDP/53,123` open; `~2.92 Gbps` DL / `~465 Mbps` UL burst | Broad exfiltration channel if untrusted code executes alongside secrets | Never place long-lived raw credentials inside the VM; prefer scoped/proxy-exchanged tokens and `--network=none` for offline tests |
| **Microarchitectural residual** | `mmio_stale_data`: `Vulnerable: Clear CPU buffers attempted, no microcode; SMT Host state unknown` (`microcode 0x1`); `Speculation_Store_Bypass`: `thread vulnerable` | Relevant primarily at the multi-tenant host layer | Ensure host microcode updates and SMT core scheduling isolation at the hypervisor/host tier (`INFERRED` host responsibility) |
| **Info exposure** | `kernel.dmesg_restrict=0` and world-readable `/proc/config.gz` | Exposes boot `WARN_ON` register traces, kernel flags, and mount UUIDs to unprivileged guest processes | Setting `dmesg_restrict=1` reduces intra-guest info exposure without affecting normal dev workflows |
| **Custom root CA scope** | `jules-rootCA.crt` (10-year self-signed EC P-384, `CA:TRUE`, no `nameConstraints` extension (verified via `openssl x509 -text`, 2026-12-20)) is in `/etc/ssl/certs/ca-certificates.crt` | Broad global trust if the CA key were ever misused | Prefer short-lived per-VM certs and `nameConstraints` scoped strictly to intended proxy domains |
| **Kernel stability** | `WARNING: at fs/dax.c:461 dax_insert_entry+0x382/0x390` triggered at boot (`t=3.446 s`) via `erofs_dax_fault` on `6.18.65` | Benign in this session (`Not tainted`), but indicates an `erofs`+`fs-dax` edge case | Track/report against Linux `6.18.x` LTS |
| **KASLR disabled** | `# CONFIG_RANDOMIZE_BASE is not set` | Deterministic kernel base inside guest (shared with Jules for snapshot resume) | Acceptable when the VM boundary is authoritative; note if hardening guest kernel against intra-guest exploits |

---

## 4. Defense-in-Depth When Running Untrusted Code Inside This VM

Because Docker (`runc 1.5.3`, builtin `seccomp`, `cgroupns`, `overlayfs` on `/dev/vda`) and unprivileged `user_ns` (`unshare -Ur`) both work cleanly (Phases 5, 9c, 9d), you can isolate untrusted build/test runs *inside* your workspace:

```bash
docker run --rm \
  --network=none \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=256m \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  --pids-limit=256 \
  --memory=2g \
  --cpus=2 \
  -v "$PWD:/work:ro" \
  -w /work \
  alpine sh -c 'id && uname -a'
```
