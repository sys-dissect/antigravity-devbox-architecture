#!/usr/bin/env bash
set -euo pipefail

# Phase 9d: Safe user-space parity checks matching google-jules-sandbox-architecture.
# Covers: remaining /proc/config.gz flags, unprivileged syscall matrix, virtio/ACPI
# device enumeration, /dev node presence/perms, extra toolchains, statvfs reserved
# block math, extra sysctls, logind.conf overrides, and a non-privileged docker run test.
# Does NOT inspect PID 1, harness IPC, env, sudo root caps, vsock CID 2, or metadata.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase9d"
OUT_JSON="${REPO_ROOT}/data/phase9d_jules_parity.json"

mkdir -p "${RAW_DIR}"

# 1. Extended /proc/config.gz flags (parity with Jules KERNEL_SECURITY_AND_HYPERVISOR_PROBES.md)
{
  if [[ -r /proc/config.gz ]]; then
    zcat /proc/config.gz | grep -E '^(# )?CONFIG_(MODULES|RANDOMIZE_BASE|RANDOMIZE_KSTACK_OFFSET|STACKPROTECTOR_STRONG|FORTIFY_SOURCE|STRICT_KERNEL_RWX|STRICT_DEVMEM|HARDENED_USERCOPY|VMGENID|SECRETMEM|IO_URING|SECURITY|SECURITYFS|SECURITY_LANDLOCK|SECURITY_APPARMOR|SECURITY_YAMA|SECURITY_SELINUX|SECURITY_LOCKDOWN_LSM|AUDIT|SECCOMP|FTRACE|BPF_UNPRIV_DEFAULT_OFF|VIRTIO_CONSOLE|FUSE_FS|USERFAULTFD|KEXEC|KEXEC_FILE|MEMFD_CREATE)[= ]' || true
  else
    echo "config.gz not readable"
  fi
} > "${RAW_DIR}/kernel_config_parity.txt"

# 2. Virtio bus & ACPI device enumeration (parity with Jules VIRTIO_AND_HARDWARE_DEVICES.md & VMGENID)
{
  printf "dev\tdevice_id\tvendor_id\tdriver\n"
  for d in /sys/bus/virtio/devices/virtio*; do
    [[ -d "${d}" ]] || continue
    name="$(basename "${d}")"
    did="$(cat "${d}/device" 2>/dev/null || echo '')"
    vid="$(cat "${d}/vendor" 2>/dev/null || echo '')"
    drv=""
    if [[ -L "${d}/driver" ]]; then
      drv="$(basename "$(readlink -f "${d}/driver")")"
    fi
    printf "%s\t%s\t%s\t%s\n" "${name}" "${did}" "${vid}" "${drv}"
  done
} > "${RAW_DIR}/virtio_devices.tsv"

grep -iE 'virtio|acpi|serial|ttyS' /proc/interrupts > "${RAW_DIR}/interrupts_virtio.txt" 2>&1 || true

{
  for d in /sys/bus/acpi/devices/*; do
    [[ -d "${d}" ]] || continue
    name="$(basename "${d}")"
    mod="$(cat "${d}/modalias" 2>/dev/null || echo '')"
    drv=""
    if [[ -L "${d}/driver" ]]; then
      drv="$(basename "$(readlink -f "${d}/driver")")"
    fi
    printf "%s\t%s\t%s\n" "${name}" "${mod}" "${drv}"
  done
} > "${RAW_DIR}/acpi_devices.tsv"

# 3. Special device nodes presence/permissions (ls -la only; no opening/connecting)
ls -la /dev/kvm /dev/net/tun /dev/fuse /dev/vsock /dev/ttyS* > "${RAW_DIR}/dev_nodes.txt" 2>&1 || true

# 4. Extra sysctls & logind.conf active (non-comment) lines
{
  for k in fs.epoll.max_user_watches kernel.io_uring_disabled kernel.kptr_restrict kernel.dmesg_restrict kernel.unprivileged_bpf_disabled kernel.perf_event_paranoid kernel.randomize_va_space; do
    v="$(sysctl -n "${k}" 2>/dev/null || echo '<unavailable>')"
    printf "%s\t%s\n" "${k}" "${v}"
  done
} > "${RAW_DIR}/sysctl_extra.tsv"

if [[ -r /etc/systemd/logind.conf ]]; then
  grep -vE '^\s*(#|$)' /etc/systemd/logind.conf > "${RAW_DIR}/logind_overrides.txt" || echo "no active overrides" > "${RAW_DIR}/logind_overrides.txt"
else
  echo "not readable" > "${RAW_DIR}/logind_overrides.txt"
fi

# 5. Extra toolchains & browsers (command -v + version line, avoiding SIGPIPE)
{
  for tool in google-chrome chromium chromium-browser playwright clang clang++ ninja bun dotnet php ruby flutter uv poetry ruff pytest sdkmanager adb dockerd; do
    if command -v "${tool}" >/dev/null 2>&1; then
      p="$(command -v "${tool}")"
      raw="$("${tool}" --version 2>&1 || true)"
      ver="$(printf '%s\n' "${raw}" | sed -n '1p' | tr -d '\r')"
      printf "%s\t%s\t%s\n" "${tool}" "${p}" "${ver}"
    else
      printf "%s\t<absent>\t\n" "${tool}"
    fi
  done
} > "${RAW_DIR}/extra_toolchains.tsv"

# 6. Docker run smoke test (verifies whether overlayfs containers work out of the box)
if command -v docker >/dev/null 2>&1; then
  {
    echo "=== docker run --rm alpine uname -a ==="
    if timeout 45 docker run --rm alpine uname -a 2>&1; then
      echo "exit_code=0"
    else
      echo "exit_code=$?"
    fi
    docker rmi alpine >/dev/null 2>&1 || true
  } > "${RAW_DIR}/docker_run_smoke.txt"
else
  echo "docker not installed" > "${RAW_DIR}/docker_run_smoke.txt"
fi

# 7. Python: unprivileged syscall matrix, userns nesting, statvfs reserved-block math, JSON build
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import ctypes
import datetime
import errno
import json
import os
import subprocess
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8", errors="replace").strip() if p.exists() else ""


def parse_tsv_rows(name: str, headers: list[str], skip_header: bool = True) -> list[dict[str, str]]:
    lines = read_text(name).splitlines()
    if skip_header and lines:
        lines = lines[1:]
    rows = []
    for line in lines:
        parts = line.split("\t")
        if len(parts) < len(headers):
            parts += [""] * (len(headers) - len(parts))
        rows.append(dict(zip(headers, parts)))
    return rows


# Unprivileged x86_64 syscall matrix (self-calls only)
libc = ctypes.CDLL("libc.so.6", use_errno=True)
libc.syscall.restype = ctypes.c_long

SYS = {
    "memfd_create": 319,
    "memfd_secret": 447,
    "io_uring_setup": 425,
    "userfaultfd": 323,
    "kexec_load": 246,
    "landlock_create_ruleset": 444,
    "bpf": 321,
    "perf_event_open": 298,
    "open_by_handle_at": 304,
}


def call_probe(name: str, *args) -> dict[str, object]:
    ctypes.set_errno(0)
    ret = libc.syscall(SYS[name], *args)
    err = ctypes.get_errno()
    if ret >= 0:
        os.close(int(ret))
        return {"ret": int(ret), "status": "OK", "errno": 0}
    return {"ret": int(ret), "status": errno.errorcode.get(err, str(err)), "errno": err}


class BpfAttrDummy(ctypes.Structure):
    _fields_ = [("map_type", ctypes.c_uint32), ("key_size", ctypes.c_uint32),
                ("value_size", ctypes.c_uint32), ("max_entries", ctypes.c_uint32),
                ("pad", ctypes.c_ubyte * 112)]


bpf_attr = BpfAttrDummy(map_type=2, key_size=4, value_size=4, max_entries=1)
syscall_matrix = {
    "memfd_create": call_probe("memfd_create", ctypes.c_char_p(b"p9d"), ctypes.c_uint(0)),
    "memfd_secret": call_probe("memfd_secret", ctypes.c_uint(0)),
    "userfaultfd": call_probe("userfaultfd", ctypes.c_int(0)),
    "kexec_load": call_probe("kexec_load", ctypes.c_ulong(0), ctypes.c_ulong(0), ctypes.c_void_p(0), ctypes.c_ulong(0)),
    "landlock_create_ruleset": call_probe("landlock_create_ruleset", ctypes.c_void_p(0), ctypes.c_size_t(0), ctypes.c_uint32(1)),
    "bpf_map_create": call_probe("bpf", ctypes.c_int(0), ctypes.byref(bpf_attr), ctypes.c_uint(16)),
    "perf_event_open": call_probe("perf_event_open", ctypes.c_void_p(0), ctypes.c_int(0), ctypes.c_int(-1), ctypes.c_int(-1), ctypes.c_ulong(0)),
    "open_by_handle_at": call_probe("open_by_handle_at", ctypes.c_int(-1), ctypes.c_void_p(0), ctypes.c_int(0)),
}

# User namespace nesting checks (non-destructive)
userns_tests = {}
for label, cmd in [
    ("unshare_Ur_id", ["unshare", "-Ur", "id", "-u"]),
    ("unshare_Urn_true", ["unshare", "-Urn", "true"]),
    ("unshare_Urmp_true", ["unshare", "-Urmp", "--fork", "true"]),
    ("unshare_CLONE_NEWNET_no_userns", ["unshare", "-n", "true"]),
]:
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=5)
        userns_tests[label] = {
            "ok": p.returncode == 0,
            "rc": p.returncode,
            "stdout": p.stdout.strip(),
            "stderr": p.stderr.strip(),
        }
    except Exception as e:
        userns_tests[label] = {"ok": False, "error": str(e)}

# Non-destructive statvfs("/") reserved-block math
s = os.statvfs("/")
bs = s.f_frsize
reserved_blocks = s.f_bfree - s.f_bavail
statvfs_root = {
    "f_frsize": bs,
    "f_blocks": s.f_blocks,
    "f_bfree": s.f_bfree,
    "f_bavail": s.f_bavail,
    "reserved_blocks": reserved_blocks,
    "total_gib": round(s.f_blocks * bs / (1024 ** 3), 3),
    "free_gib": round(s.f_bfree * bs / (1024 ** 3), 3),
    "avail_gib": round(s.f_bavail * bs / (1024 ** 3), 3),
    "reserved_gib": round(reserved_blocks * bs / (1024 ** 3), 3),
    "reserved_pct_of_total": round(100.0 * reserved_blocks / s.f_blocks, 2) if s.f_blocks else 0.0,
    "f_files": s.f_files,
    "f_ffree": s.f_ffree,
}

(raw_dir / "syscall_userns_statvfs.json").write_text(
    json.dumps({"syscall_matrix": syscall_matrix, "userns_tests": userns_tests, "statvfs_root": statvfs_root}, indent=2) + "\n",
    encoding="utf-8",
)

extra_sysctl = {}
for line in read_text("sysctl_extra.tsv").splitlines():
    if "\t" in line:
        k, v = line.split("\t", 1)
        extra_sysctl[k.strip()] = v.strip()

payload = {
    "phase": "9d",
    "topic": "jules_parity_checks",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "kernel_config_parity": read_text("kernel_config_parity.txt").splitlines(),
    "virtio_devices": parse_tsv_rows("virtio_devices.tsv", ["dev", "device_id", "vendor_id", "driver"]),
    "interrupts_virtio": read_text("interrupts_virtio.txt").splitlines(),
    "acpi_devices": parse_tsv_rows("acpi_devices.tsv", ["dev", "modalias", "driver"], skip_header=False),
    "dev_nodes": read_text("dev_nodes.txt").splitlines(),
    "sysctl_extra": extra_sysctl,
    "logind_overrides": read_text("logind_overrides.txt").splitlines(),
    "extra_toolchains": parse_tsv_rows("extra_toolchains.tsv", ["tool", "path", "version"], skip_header=False),
    "syscall_matrix_unprivileged": syscall_matrix,
    "userns_tests": userns_tests,
    "statvfs_root": statvfs_root,
    "docker_run_smoke": read_text("docker_run_smoke.txt").splitlines(),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
