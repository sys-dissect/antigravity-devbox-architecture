#!/usr/bin/env bash
set -euo pipefail

# Phase 1: Baseline user-space environment collector.
# Captures OS/kernel, CPU/virtualization, memory, storage mounts, and
# preinstalled toolchain versions without inspecting credentials, harness
# internals, or full environment dumps.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw"
OUT_JSON="${REPO_ROOT}/data/phase1_baseline.json"

mkdir -p "${RAW_DIR}"

# 1. Raw snapshots
uname -a > "${RAW_DIR}/uname.txt"
cat /etc/os-release > "${RAW_DIR}/os-release.txt"
hostname > "${RAW_DIR}/hostname.txt"
id > "${RAW_DIR}/id.txt"
nproc > "${RAW_DIR}/nproc.txt"
lscpu > "${RAW_DIR}/lscpu.txt"
free -h > "${RAW_DIR}/free_h.txt"
free -b > "${RAW_DIR}/free_b.txt"
df -h -x tmpfs -x devtmpfs > "${RAW_DIR}/df_h.txt"
df -B1 -x tmpfs -x devtmpfs > "${RAW_DIR}/df_b.txt"
if command -v lsblk >/dev/null 2>&1; then
  lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT > "${RAW_DIR}/lsblk.txt" 2>&1 || true
fi

# 2. Toolchain versions (stdout + stderr first line, handling tool-specific flags)
capture_version() {
  local name="$1"
  shift
  if command -v "${name}" >/dev/null 2>&1; then
    local raw ver
    raw="$("$@" 2>&1 || true)"
    ver="$(printf '%s\n' "${raw}" | sed -n '1p' | tr -d '\r')"
    printf "%s\t%s\n" "${name}" "${ver}"
  fi
}

{
  capture_version git git --version
  capture_version curl curl --version
  capture_version rg rg --version
  capture_version jq jq --version
  capture_version tmux tmux -V
  capture_version python3 python3 --version
  capture_version pip3 pip3 --version
  capture_version node node --version
  capture_version npm npm --version
  capture_version pnpm pnpm --version
  capture_version yarn yarn --version
  capture_version go go version
  capture_version rustc rustc --version
  capture_version cargo cargo --version
  capture_version java java -version
  capture_version javac javac -version
  capture_version gcc gcc --version
  capture_version g++ g++ --version
  capture_version make make --version
  capture_version cmake cmake --version
  capture_version docker docker --version
} > "${RAW_DIR}/toolchains.tsv"

# 3. Build structured JSON summary with python3 (stdlib only)
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import json
import os
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    path = raw_dir / name
    return path.read_text(encoding="utf-8").strip() if path.exists() else ""


def parse_os_release(text: str) -> dict[str, str]:
    data: dict[str, str] = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or "=" not in line:
            continue
        k, v = line.split("=", 1)
        data[k] = v.strip('"')
    return data


def parse_lscpu(text: str) -> dict[str, object]:
    keep = {
        "Architecture",
        "CPU(s)",
        "On-line CPU(s) list",
        "Vendor ID",
        "Model name",
        "Thread(s) per core",
        "Core(s) per socket",
        "Socket(s)",
        "Hypervisor vendor",
        "Virtualization type",
        "NUMA node(s)",
        "L1d cache",
        "L1i cache",
        "L2 cache",
        "L3 cache",
        "Flags",
    }
    data: dict[str, str] = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        k = k.strip()
        if k in keep:
            data[k] = v.strip()
    if "Flags" in data:
        flags = data["Flags"].split()
        data["flag_count"] = str(len(flags))
        data["notable_simd_flags"] = [
            f for f in ("sse4_2", "avx", "avx2", "fma", "aes", "avx512f", "avx512dq", "avx512bw", "avx512vl")
            if f in flags
        ]
        del data["Flags"]
    return data


def parse_free_b(text: str) -> dict[str, dict[str, int]]:
    result: dict[str, dict[str, int]] = {}
    lines = text.splitlines()
    for line in lines[1:]:
        parts = line.split()
        if not parts:
            continue
        label = parts[0].rstrip(":").lower()
        nums = [int(x) for x in parts[1:] if x.isdigit()]
        if label == "mem" and len(nums) >= 6:
            result["mem_bytes"] = {
                "total": nums[0],
                "used": nums[1],
                "free": nums[2],
                "shared": nums[3],
                "buff_cache": nums[4],
                "available": nums[5],
            }
        elif label == "swap" and len(nums) >= 3:
            result["swap_bytes"] = {
                "total": nums[0],
                "used": nums[1],
                "free": nums[2],
            }
    return result


def parse_df_b(text: str) -> list[dict[str, object]]:
    entries: list[dict[str, object]] = []
    lines = text.splitlines()
    for line in lines[1:]:
        parts = line.split()
        if len(parts) < 6:
            continue
        entries.append(
            {
                "filesystem": parts[0],
                "size_bytes": int(parts[1]),
                "used_bytes": int(parts[2]),
                "avail_bytes": int(parts[3]),
                "use_pct": parts[4],
                "mounted_on": parts[5],
            }
        )
    return entries


def parse_toolchains(text: str) -> dict[str, str]:
    tools: dict[str, str] = {}
    for line in text.splitlines():
        if "\t" not in line:
            continue
        name, ver = line.split("\t", 1)
        tools[name.strip()] = ver.strip()
    return tools


payload = {
    "phase": 1,
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "system": {
        "hostname": read_text("hostname.txt"),
        "uname": read_text("uname.txt"),
        "id": read_text("id.txt"),
        "os_release": parse_os_release(read_text("os-release.txt")),
    },
    "cpu": parse_lscpu(read_text("lscpu.txt")),
    "memory": parse_free_b(read_text("free_b.txt")),
    "mounts": parse_df_b(read_text("df_b.txt")),
    "toolchains": parse_toolchains(read_text("toolchains.tsv")),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
