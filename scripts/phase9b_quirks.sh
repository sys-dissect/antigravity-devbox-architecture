#!/usr/bin/env bash
set -euo pipefail

# Phase 9b: Surgical follow-up on 3 quirks spotted across Phases 1-9:
#  1) dmesg context around erofs_dax_fault+0x1a/0x20
#  2) 8.0 GiB swap backing source (swapon --show, /proc/swaps, zram)
#  3) /dev/shm fresh-write vs overwrite-in-place & anon mmap first-touch vs warm

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase9b"
OUT_JSON="${REPO_ROOT}/data/phase9b_quirks.json"
PROBE_SRC="${SCRIPT_DIR}/phase9b_quirks.c"
PROBE_BIN="$(mktemp /tmp/phase9b_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. dmesg context around erofs_dax_fault (kernel trace only, no cmdline/env)
if dmesg > /dev/null 2>&1; then
  dmesg | grep -B 22 -A 24 'erofs_dax_fault' > "${RAW_DIR}/dmesg_erofs_dax_trace.txt" || echo "pattern not found" > "${RAW_DIR}/dmesg_erofs_dax_trace.txt"
else
  echo "dmesg unreadable" > "${RAW_DIR}/dmesg_erofs_dax_trace.txt"
fi

# 2. Swap backing attribution & memory summary
{
  echo "=== swapon --show ==="
  swapon --show 2>&1 || true
  echo "=== /proc/swaps ==="
  cat /proc/swaps 2>&1 || true
  echo "=== zram sysfs ==="
  ls -la /sys/block/zram* 2>&1 || echo "no zram devices"
} > "${RAW_DIR}/swap_backing.txt"

grep -E '^(MemTotal|MemFree|MemAvailable|SwapTotal|SwapFree|Shmem|Dirty|Writeback|AnonPages|AnonHugePages|HugePages_Total|HugePages_Free|Hugepagesize):' \
  /proc/meminfo > "${RAW_DIR}/meminfo_subset.txt"

# 3. Compile & run fresh vs overwrite probe
gcc -O2 -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" > "${RAW_DIR}/mem_tmpfs_raw.json" 2> "${RAW_DIR}/mem_tmpfs.err"

# 4. Build JSON summary
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import json
import os
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8", errors="replace").strip() if p.exists() else ""


meminfo = {}
for line in read_text("meminfo_subset.txt").splitlines():
    if ":" in line:
        k, v = line.split(":", 1)
        meminfo[k.strip()] = v.strip()

payload = {
    "phase": "9b",
    "topic": "quirks_erofs_trace_swap_and_first_touch",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "dmesg_erofs_dax_trace": read_text("dmesg_erofs_dax_trace.txt").splitlines(),
    "swap_backing": read_text("swap_backing.txt").splitlines(),
    "meminfo_subset": meminfo,
    "mem_tmpfs_bench": json.loads(read_text("mem_tmpfs_raw.json")),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
