#!/usr/bin/env bash
set -euo pipefail

# Phase 8: Storage backing attribution (pmem0 / /mnt/lower), vm.dirty_* sysctls,
# buffered write sweep, O_DIRECT QD scaling, /dev/shm control, and overlayfs metadata ops.
# Does NOT traverse /mnt/lower, /.vm/virtiofs, or /mnt/disks/* file contents.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase8"
OUT_JSON="${REPO_ROOT}/data/phase8_storage_deep.json"
PROBE_SRC="${SCRIPT_DIR}/phase8_storage_deep.c"
PROBE_BIN="$(mktemp /tmp/phase8_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. Backing mount attribution for /mnt/lower and erofs/ext4/overlay only
{
  if [[ -e /mnt/lower ]]; then
    echo "=== findmnt -T /mnt/lower ==="
    findmnt -n -o TARGET,SOURCE,FSTYPE,OPTIONS -T /mnt/lower 2>&1 || true
    echo "=== stat -f /mnt/lower ==="
    stat -f /mnt/lower 2>&1 || true
  else
    echo "/mnt/lower not accessible"
  fi
} > "${RAW_DIR}/mnt_lower_meta.txt"

if [[ -r /proc/mounts ]]; then
  awk '$3 == "erofs" || $3 == "ext4" || $3 == "overlay" || $3 == "virtiofs" {print}' /proc/mounts \
    > "${RAW_DIR}/proc_mounts_filtered.txt"
fi

# 2. Block device bus & nd/dax sysfs metadata
{
  for dev in vda pmem0; do
    echo "=== /sys/block/${dev}/device ==="
    if [[ -L "/sys/block/${dev}/device" ]]; then
      readlink -f "/sys/block/${dev}/device" 2>&1 || true
    else
      echo "no device symlink"
    fi
    if [[ -r "/sys/block/${dev}/device/uevent" ]]; then
      cat "/sys/block/${dev}/device/uevent" 2>&1 || true
    fi
    if [[ -r "/sys/block/${dev}/queue/dax" ]]; then
      echo "queue/dax=$(cat "/sys/block/${dev}/queue/dax")"
    fi
  done
  echo "=== /sys/class/dax ==="
  ls -la /sys/class/dax 2>&1 || true
  echo "=== /sys/bus/nd ==="
  ls -la /sys/bus/nd/devices 2>&1 || true
} > "${RAW_DIR}/block_bus_meta.txt"

# 3. vm.dirty_* sysctls
: > "${RAW_DIR}/sysctl_dirty.tsv"
for key in vm.dirty_ratio vm.dirty_background_ratio vm.dirty_bytes vm.dirty_background_bytes vm.dirty_expire_centisecs vm.dirty_writeback_centisecs; do
  val="$(sysctl -n "${key}" 2>/dev/null || echo '<unavailable>')"
  printf "%s\t%s\n" "${key}" "${val}" >> "${RAW_DIR}/sysctl_dirty.tsv"
done

# 4. Compile & run Phase 8 probe
gcc -O2 -pthread -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" "${REPO_ROOT}" > "${RAW_DIR}/bench_raw.json" 2> "${RAW_DIR}/bench.err"

# 5. Build structured JSON summary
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


dirty = {}
for line in read_text("sysctl_dirty.tsv").splitlines():
    if "\t" in line:
        k, v = line.split("\t", 1)
        dirty[k.strip()] = v.strip()

payload = {
    "phase": 8,
    "topic": "storage_backing_and_io_deep_dive",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "mnt_lower_meta": read_text("mnt_lower_meta.txt"),
    "proc_mounts_filtered": read_text("proc_mounts_filtered.txt").splitlines(),
    "block_bus_meta": read_text("block_bus_meta.txt"),
    "sysctl_dirty": dirty,
    "benchmarks": json.loads(read_text("bench_raw.json")),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
