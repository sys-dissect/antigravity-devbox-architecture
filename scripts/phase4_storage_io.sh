#!/usr/bin/env bash
set -euo pipefail

# Phase 4: Storage, overlayfs metadata, block queue attributes, and I/O microbenchmarks.
# Preserves raw evidence in data/raw/phase4/ and emits data/phase4_storage_io.json.
# Does NOT list or read contents of /.vm/virtiofs or /mnt/disks/*.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase4"
OUT_JSON="${REPO_ROOT}/data/phase4_storage_io.json"
PROBE_SRC="${SCRIPT_DIR}/phase4_storage_io.c"
PROBE_BIN="$(mktemp /tmp/phase4_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. Read-only filesystem metadata (no directory traversal of plugin/virtiofs mounts)
df -i -x tmpfs -x devtmpfs > "${RAW_DIR}/df_i.txt" 2>&1 || true

{
  for mp in / /overlay /home/antigravity /tmp /dev/shm /.vm/virtiofs; do
    if [[ -e "${mp}" ]]; then
      echo "=== ${mp} ==="
      stat -f "${mp}" 2>&1 || true
    fi
  done
} > "${RAW_DIR}/stat_f.txt"

if command -v findmnt >/dev/null 2>&1; then
  {
    for mp in / /overlay /home/antigravity /tmp /dev/shm /.vm/virtiofs; do
      if [[ -e "${mp}" ]]; then
        echo "=== ${mp} ==="
        findmnt -n -o TARGET,SOURCE,FSTYPE,OPTIONS -T "${mp}" 2>&1 || true
      fi
    done
  } > "${RAW_DIR}/findmnt_targets.txt"
fi

# 2. Block device sysfs queue attributes (vda, pmem0, loop0, loop1)
{
  printf "dev\trotational\tscheduler\tnr_requests\tmax_hw_sectors_kb\tmax_sectors_kb\tlogical_block_size\tphysical_block_size\tdiscard_max_bytes\twrite_cache\tro\n"
  for dev in vda pmem0 loop0 loop1; do
    bdir="/sys/block/${dev}"
    [[ -d "${bdir}" ]] || continue
    rd() { cat "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ *$//' || echo ""; }
    printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
      "${dev}" \
      "$(rd "${bdir}/queue/rotational")" \
      "$(rd "${bdir}/queue/scheduler")" \
      "$(rd "${bdir}/queue/nr_requests")" \
      "$(rd "${bdir}/queue/max_hw_sectors_kb")" \
      "$(rd "${bdir}/queue/max_sectors_kb")" \
      "$(rd "${bdir}/queue/logical_block_size")" \
      "$(rd "${bdir}/queue/physical_block_size")" \
      "$(rd "${bdir}/queue/discard_max_bytes")" \
      "$(rd "${bdir}/queue/write_cache")" \
      "$(rd "${bdir}/ro")"
  done
} > "${RAW_DIR}/block_queue.tsv"

# Check virtiofs/fs modules or /proc/filesystems presence (read-only)
if [[ -r /proc/filesystems ]]; then
  grep -E 'overlay|ext4|erofs|virtiofs|9p|fuse|xfs|btrfs' /proc/filesystems > "${RAW_DIR}/filesystems_filtered.txt" || true
fi

# 3. Compile & run Phase 4 I/O probe against /home/antigravity (overlay root backed by /dev/vda)
gcc -O2 -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" "${REPO_ROOT}" > "${RAW_DIR}/io_bench_raw.json" 2> "${RAW_DIR}/io_bench.err"

# 4. Build structured JSON summary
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


def parse_tsv_rows(name: str) -> list[dict[str, str]]:
    text = read_text(name)
    lines = text.splitlines()
    if len(lines) < 2:
        return []
    headers = lines[0].split("\t")
    rows = []
    for line in lines[1:]:
        parts = line.split("\t")
        if len(parts) < len(headers):
            parts += [""] * (len(headers) - len(parts))
        rows.append(dict(zip(headers, parts)))
    return rows


def parse_findmnt(text: str) -> list[dict[str, str]]:
    entries = []
    cur_query = None
    for line in text.splitlines():
        if line.startswith("=== ") and line.endswith(" ==="):
            cur_query = line[4:-4]
            continue
        if not line.strip() or cur_query is None:
            continue
        parts = line.split(None, 3)
        if len(parts) >= 3:
            entries.append(
                {
                    "queried_path": cur_query,
                    "target": parts[0],
                    "source": parts[1],
                    "fstype": parts[2],
                    "options": parts[3] if len(parts) > 3 else "",
                }
            )
    return entries


payload = {
    "phase": 4,
    "topic": "storage_overlayfs_io",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "df_inodes_raw": read_text("df_i.txt"),
    "mounts": parse_findmnt(read_text("findmnt_targets.txt")),
    "block_devices": parse_tsv_rows("block_queue.tsv"),
    "filesystems_subset": read_text("filesystems_filtered.txt").splitlines(),
    "io_benchmarks": json.loads(read_text("io_bench_raw.json")),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
