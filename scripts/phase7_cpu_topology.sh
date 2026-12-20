#!/usr/bin/env bash
set -euo pipefail

# Phase 7: Targeted compute, SMT/core-pairing, L3-vs-TLB, and pinned scheduler IPC deep-dive.
# Driven directly by Phase 1 & Phase 3 anomalies (cache pair 0-1/2-3 vs core_id 0-3,
# 8 MiB pointer-chase cliff vs 38.5 MiB L3, 1T vs 2T FP rate, pipe RTT bimodality).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase7"
OUT_JSON="${REPO_ROOT}/data/phase7_cpu_topology.json"
PROBE_SRC="${SCRIPT_DIR}/phase7_cpu_topology.c"
PROBE_BIN="$(mktemp /tmp/phase7_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

gcc -O2 -pthread -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" > "${RAW_DIR}/bench_raw.json" 2> "${RAW_DIR}/bench.err"

RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import json
import os
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])
bench = json.loads((raw_dir / "bench_raw.json").read_text(encoding="utf-8"))

payload = {
    "phase": 7,
    "topic": "cpu_topology_l3_tlb_ipc_deep_dive",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "results": bench,
}
out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
