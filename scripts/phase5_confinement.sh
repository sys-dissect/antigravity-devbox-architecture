#!/usr/bin/env bash
set -euo pipefail

# Phase 5: Read-only self-confinement, cgroup v2, kernel hardening sysctl,
# own-child ptrace test, and allowlisted Docker daemon info.
# Does NOT attach to PID 1 or harness processes, does NOT dump env or
# /proc/cmdline, and does NOT attempt privilege escalation or escapes.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase5"
OUT_JSON="${REPO_ROOT}/data/phase5_confinement.json"

mkdir -p "${RAW_DIR}"

# 1. Own-process security fields from /proc/self/status
grep -E '^(Name|Umask|State|Uid|Gid|Groups|NStgid|NSpid|NSpgid|NSsid|CapInh|CapPrm|CapEff|CapBnd|CapAmb|NoNewPrivs|Seccomp|Seccomp_filters|Speculation_Store_Bypass|SpeculationIndirectBranch):' \
  /proc/self/status > "${RAW_DIR}/proc_self_status.txt"

# Decode capability masks if capsh is available
if command -v capsh >/dev/null 2>&1; then
  {
    for key in CapInh CapPrm CapEff CapBnd CapAmb; do
      hex="$(awk -v k="${key}:" '$1==k {print $2}' "${RAW_DIR}/proc_self_status.txt")"
      if [[ -n "${hex}" ]]; then
        printf "%s\t%s\t%s\n" "${key}" "${hex}" "$(capsh --decode="${hex}" 2>/dev/null || echo '')"
      fi
    done
  } > "${RAW_DIR}/cap_decoded.tsv"
fi

# 2. LSM / AppArmor posture (self + global LSM list)
if [[ -r /sys/kernel/security/lsm ]]; then
  cat /sys/kernel/security/lsm > "${RAW_DIR}/lsm.txt"
else
  echo "not readable" > "${RAW_DIR}/lsm.txt"
fi
if [[ -r /proc/self/attr/current ]]; then
  cat /proc/self/attr/current > "${RAW_DIR}/apparmor_self.txt" 2>/dev/null || echo "unreadable" > "${RAW_DIR}/apparmor_self.txt"
else
  echo "not readable" > "${RAW_DIR}/apparmor_self.txt"
fi

# 3. Own namespaces & cgroup
ls -la /proc/self/ns > "${RAW_DIR}/proc_self_ns.txt" 2>&1 || true
cat /proc/self/cgroup > "${RAW_DIR}/proc_self_cgroup.txt" 2>&1 || true

{
  for f in cgroup.controllers cgroup.subtree_control cpu.max cpu.weight memory.max memory.high memory.swap.max pids.max; do
    p="/sys/fs/cgroup/${f}"
    if [[ -r "${p}" ]]; then
      printf "%s\t%s\n" "${p}" "$(cat "${p}" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
    elif [[ -e "${p}" ]]; then
      printf "%s\t<permission_denied>\n" "${p}"
    fi
  done
  self_cg="$(awk -F: '$1=="0"{print $3}' /proc/self/cgroup 2>/dev/null || true)"
  if [[ -n "${self_cg}" && "${self_cg}" != "/" && -d "/sys/fs/cgroup${self_cg}" ]]; then
    for f in cpu.max memory.max memory.high memory.swap.max pids.max; do
      p="/sys/fs/cgroup${self_cg}/${f}"
      if [[ -r "${p}" ]]; then
        printf "%s\t%s\n" "${p}" "$(cat "${p}" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')"
      fi
    done
  fi
} > "${RAW_DIR}/cgroup_limits.tsv"

# 4. Shell resource limits
ulimit -a > "${RAW_DIR}/ulimit_a.txt" 2>&1 || true

# 5. Selected kernel hardening & memory sysctls
SYSCTL_KEYS=(
  kernel.yama.ptrace_scope
  kernel.unprivileged_userns_clone
  kernel.unprivileged_bpf_disabled
  kernel.dmesg_restrict
  kernel.kptr_restrict
  kernel.perf_event_paranoid
  kernel.randomize_va_space
  kernel.kexec_load_disabled
  kernel.modules_disabled
  kernel.core_pattern
  fs.protected_hardlinks
  fs.protected_symlinks
  fs.protected_fifos
  fs.protected_regular
  fs.suid_dumpable
  user.max_user_namespaces
  vm.swappiness
  vm.overcommit_memory
)
: > "${RAW_DIR}/sysctl_hardening.tsv"
if command -v sysctl >/dev/null 2>&1; then
  for key in "${SYSCTL_KEYS[@]}"; do
    val="$(sysctl -n "${key}" 2>/dev/null || true)"
    if [[ -n "${val}" ]]; then
      printf "%s\t%s\n" "${key}" "${val}" >> "${RAW_DIR}/sysctl_hardening.tsv"
    else
      printf "%s\t<unavailable>\n" "${key}" >> "${RAW_DIR}/sysctl_hardening.tsv"
    fi
  done
fi

{
  for f in /sys/kernel/mm/transparent_hugepage/enabled /sys/kernel/mm/transparent_hugepage/defrag; do
    if [[ -r "${f}" ]]; then
      printf "%s\t%s\n" "$(basename "${f}")" "$(cat "${f}")"
    fi
  done
} > "${RAW_DIR}/thp.tsv"

# 6. Allowlisted Docker daemon info (omits proxies, mirrors, registries, env)
if command -v docker >/dev/null 2>&1; then
  docker info --format '{"server_version":{{json .ServerVersion}},"driver":{{json .Driver}},"cgroup_driver":{{json .CgroupDriver}},"cgroup_version":{{json .CgroupVersion}},"default_runtime":{{json .DefaultRuntime}},"security_options":{{json .SecurityOptions}},"os_type":{{json .OSType}},"architecture":{{json .Architecture}},"ncpu":{{json .NCPU}},"mem_total_bytes":{{json .MemTotal}},"kernel_version":{{json .KernelVersion}},"operating_system":{{json .OperatingSystem}},"experimental":{{json .ExperimentalBuild}}}' \
    > "${RAW_DIR}/docker_info.json" 2> "${RAW_DIR}/docker_info.err" \
    || echo '{"available":false}' > "${RAW_DIR}/docker_info.json"
else
  echo '{"available":false,"reason":"docker cli not found"}' > "${RAW_DIR}/docker_info.json"
fi

# 7. Own-child ptrace test (attaches ONLY to a child spawned by this process)
python3 - <<'PY' > "${RAW_DIR}/ptrace_own_child.json"
import ctypes
import errno
import json
import os
import signal
import time

PTRACE_ATTACH = 16
PTRACE_DETACH = 17
libc = ctypes.CDLL("libc.so.6", use_errno=True)
libc.ptrace.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p]
libc.ptrace.restype = ctypes.c_long

pid = os.fork()
if pid == 0:
    try:
        time.sleep(5)
    finally:
        os._exit(0)
else:
    time.sleep(0.05)
    ctypes.set_errno(0)
    res = libc.ptrace(PTRACE_ATTACH, pid, None, None)
    err = ctypes.get_errno()
    attached = (res == 0)
    if attached:
        os.waitpid(pid, 0)
        libc.ptrace(PTRACE_DETACH, pid, None, None)
    os.kill(pid, signal.SIGTERM)
    os.waitpid(pid, 0)
    print(json.dumps({
        "target": "own_forked_child",
        "attach_ok": attached,
        "errno": 0 if attached else err,
        "error": "" if attached else errno.errorcode.get(err, str(err)),
    }, indent=2))
PY

# 8. Build structured Phase 5 JSON summary
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import json
import os
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8").strip() if p.exists() else ""


def parse_kv_colon(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        out[k.strip()] = v.strip()
    return out


def parse_tsv_dict(name: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in read_text(name).splitlines():
        if "\t" not in line:
            continue
        k, v = line.split("\t", 1)
        out[k.strip()] = v.strip()
    return out


# Linux capability decode fallback if capsh absent
caps_raw = {}
cap_decoded_path = raw_dir / "cap_decoded.tsv"
if cap_decoded_path.exists() and cap_decoded_path.stat().st_size > 0:
    for line in read_text("cap_decoded.tsv").splitlines():
        parts = line.split("\t")
        if len(parts) >= 3:
            caps_raw[parts[0]] = {"hex": parts[1], "decoded": parts[2]}

docker_info = None
try:
    docker_info = json.loads(read_text("docker_info.json"))
except json.JSONDecodeError:
    docker_info = {"available": False, "parse_error": True}

ptrace_child = None
try:
    ptrace_child = json.loads(read_text("ptrace_own_child.json"))
except json.JSONDecodeError:
    ptrace_child = None

# Parse namespaces summary
ns_list = {}
for line in read_text("proc_self_ns.txt").splitlines():
    if "->" in line:
        left, target = line.split("->", 1)
        ns_name = left.split()[-1]
        ns_list[ns_name] = target.strip()

payload = {
    "phase": 5,
    "topic": "confinement_and_container_posture",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "proc_self_status": parse_kv_colon(read_text("proc_self_status.txt")),
    "capabilities_decoded": caps_raw,
    "lsm": read_text("lsm.txt"),
    "apparmor_self": read_text("apparmor_self.txt"),
    "namespaces": ns_list,
    "proc_self_cgroup": read_text("proc_self_cgroup.txt"),
    "cgroup_limits": parse_tsv_dict("cgroup_limits.tsv"),
    "ulimit_raw": read_text("ulimit_a.txt"),
    "sysctl_hardening": parse_tsv_dict("sysctl_hardening.tsv"),
    "transparent_hugepage": parse_tsv_dict("thp.tsv"),
    "ptrace_own_child": ptrace_child,
    "docker_info": docker_info,
    "docker_info_err": read_text("docker_info.err"),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
