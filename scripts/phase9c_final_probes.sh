#!/usr/bin/env bash
set -euo pipefail

# Phase 9c: Final targeted user-space probes:
#  1) Scalar vs AVX2 vs AVX-512 FMA throughput (1T & 4T)
#  2) tmpfs fresh write vs ftruncate+mmap vs posix_fallocate+write
#  3) /overlay direct ext4 writability check (non-sudo)
#  4) MADV_HUGEPAGE actual backing verification via /proc/self/smaps
#  5) io_uring_setup & unprivileged user_ns (unshare -Ur true)
#  6) Bounded 10 MiB WAN upload sample (speed.cloudflare.com/__up)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase9c"
OUT_JSON="${REPO_ROOT}/data/phase9c_final_probes.json"
PROBE_SRC="${SCRIPT_DIR}/phase9c_final_probes.c"
PROBE_BIN="$(mktemp /tmp/phase9c_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. C probes
gcc -O2 -pthread -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" > "${RAW_DIR}/c_probes_raw.json" 2> "${RAW_DIR}/c_probes.err"

# 2. Unprivileged user_ns test & /overlay direct writability check (no sudo)
if command -v unshare >/dev/null 2>&1; then
  if unshare -Ur true > "${RAW_DIR}/user_ns.txt" 2>&1; then
    echo "ok=true" >> "${RAW_DIR}/user_ns.txt"
  else
    echo "ok=false" >> "${RAW_DIR}/user_ns.txt"
  fi
else
  echo "unshare not installed" > "${RAW_DIR}/user_ns.txt"
fi

{
  ls -ld /overlay 2>&1 || true
  if [[ -w /overlay ]]; then
    echo "writable_by_user=true"
  else
    echo "writable_by_user=false"
  fi
} > "${RAW_DIR}/overlay_access.txt"

# 3. Bounded 10 MiB WAN upload sample (POST to Cloudflare speed endpoint)
if command -v curl >/dev/null 2>&1; then
  python3 -c 'import sys; sys.stdout.buffer.write(b"\x55" * (10 * 1024 * 1024))' | \
    curl -s -o /dev/null --max-time 20 -X POST \
      -H "Content-Type: application/octet-stream" \
      --data-binary @- \
      -w '{"url":"https://speed.cloudflare.com/__up","bytes_sent":10485760,"exit_code":0,"http_code":%{http_code},"ssl_verify_result":%{ssl_verify_result},"http_version":"%{http_version}","size_upload_bytes":%{size_upload},"speed_upload_bps":%{speed_upload},"time_namelookup_s":%{time_namelookup},"time_connect_s":%{time_connect},"time_appconnect_s":%{time_appconnect},"time_starttransfer_s":%{time_starttransfer},"time_total_s":%{time_total}}\n' \
      "https://speed.cloudflare.com/__up" \
      > "${RAW_DIR}/wan_upload_10m.json" 2> "${RAW_DIR}/wan_upload_10m.err" \
    || {
      rc=$?
      printf '{"url":"https://speed.cloudflare.com/__up","exit_code":%d}\n' "${rc}" > "${RAW_DIR}/wan_upload_10m.json"
    }
fi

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


wan_up = None
try:
    wan_up = json.loads(read_text("wan_upload_10m.json"))
except json.JSONDecodeError:
    wan_up = {"parse_error": True}

payload = {
    "phase": "9c",
    "topic": "simd_tmpfs_thp_iouring_userns_wan_upload",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "c_probes": json.loads(read_text("c_probes_raw.json")),
    "unprivileged_user_ns": read_text("user_ns.txt"),
    "overlay_direct_access": read_text("overlay_access.txt"),
    "wan_upload_10m": wan_up,
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
