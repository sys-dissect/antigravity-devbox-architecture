#!/usr/bin/env bash
set -euo pipefail

# Phase 3: Compute, cache topology, CPUID/hypervisor flags, and syscall microbenchmarks.
# Keeps raw evidence in data/raw/phase3/ and emits structured JSON at data/phase3_compute_syscall.json.
# Strictly read-only hardware/OS metadata and self-contained user-space microbenchmarks.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase3"
OUT_JSON="${REPO_ROOT}/data/phase3_compute_syscall.json"
PROBE_SRC="${SCRIPT_DIR}/phase3_compute_syscall.c"
PROBE_BIN="$(mktemp /tmp/phase3_probe.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. Raw CPU, cache, vulnerabilities, DMI, and hypervisor metadata
if [[ -r /proc/cpuinfo ]]; then
  cat /proc/cpuinfo > "${RAW_DIR}/cpuinfo.txt"
fi

# Per-CPU sysfs cache topology
{
  printf "cpu\tindex\tlevel\ttype\tsize\tshared_cpu_list\tways\tcoherency_line_size\n"
  for cdir in /sys/devices/system/cpu/cpu[0-9]*; do
    cpu="$(basename "${cdir}")"
    if [[ -d "${cdir}/cache" ]]; then
      for idir in "${cdir}"/cache/index*; do
        [[ -d "${idir}" ]] || continue
        idx="$(basename "${idir}")"
        lvl="$(cat "${idir}/level" 2>/dev/null || echo "")"
        typ="$(cat "${idir}/type" 2>/dev/null || echo "")"
        sz="$(cat "${idir}/size" 2>/dev/null || echo "")"
        sh="$(cat "${idir}/shared_cpu_list" 2>/dev/null || echo "")"
        ways="$(cat "${idir}/ways_of_associativity" 2>/dev/null || echo "")"
        line="$(cat "${idir}/coherency_line_size" 2>/dev/null || echo "")"
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "${cpu}" "${idx}" "${lvl}" "${typ}" "${sz}" "${sh}" "${ways}" "${line}"
      done
    fi
  done
} > "${RAW_DIR}/cache_topology.tsv"

# Thread/core siblings from topology
{
  printf "cpu\tphysical_package_id\tcore_id\tthread_siblings_list\tcore_siblings_list\n"
  for cdir in /sys/devices/system/cpu/cpu[0-9]*; do
    cpu="$(basename "${cdir}")"
    pkg="$(cat "${cdir}/topology/physical_package_id" 2>/dev/null || echo "")"
    cid="$(cat "${cdir}/topology/core_id" 2>/dev/null || echo "")"
    tsib="$(cat "${cdir}/topology/thread_siblings_list" 2>/dev/null || echo "")"
    csib="$(cat "${cdir}/topology/core_siblings_list" 2>/dev/null || echo "")"
    printf "%s\t%s\t%s\t%s\t%s\n" "${cpu}" "${pkg}" "${cid}" "${tsib}" "${csib}"
  done
} > "${RAW_DIR}/cpu_topology.tsv"

# CPU frequency scaling governor (if exposed)
if [[ -d /sys/devices/system/cpu/cpu0/cpufreq ]]; then
  grep -H . /sys/devices/system/cpu/cpu0/cpufreq/* > "${RAW_DIR}/cpufreq_cpu0.txt" 2>/dev/null || true
else
  echo "not exposed" > "${RAW_DIR}/cpufreq_cpu0.txt"
fi

# Kernel CPU vulnerability mitigations
if [[ -d /sys/devices/system/cpu/vulnerabilities ]]; then
  {
    for f in /sys/devices/system/cpu/vulnerabilities/*; do
      [[ -r "${f}" ]] || continue
      printf "%s\t%s\n" "$(basename "${f}")" "$(cat "${f}")"
    done
  } > "${RAW_DIR}/vulnerabilities.tsv"
fi

# DMI / hypervisor strings if world-readable
{
  for f in sys_vendor product_name product_version bios_vendor bios_version board_vendor board_name; do
    p="/sys/devices/virtual/dmi/id/${f}"
    if [[ -r "${p}" ]]; then
      printf "%s\t%s\n" "${f}" "$(cat "${p}")"
    elif [[ -e "${p}" ]]; then
      printf "%s\t<permission_denied>\n" "${f}"
    fi
  done
} > "${RAW_DIR}/dmi.tsv"

if [[ -d /sys/hypervisor ]]; then
  ls -la /sys/hypervisor > "${RAW_DIR}/sys_hypervisor.txt" 2>&1 || true
else
  echo "not present" > "${RAW_DIR}/sys_hypervisor.txt"
fi

# 2. Compile & run C microbenchmark probe
gcc -O2 -pthread -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" > "${RAW_DIR}/microbench_raw.json" 2> "${RAW_DIR}/microbench.err"

# 3. Build structured Phase 3 JSON summary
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


def parse_tsv_dict(name: str) -> dict[str, str]:
    text = read_text(name)
    out: dict[str, str] = {}
    for line in text.splitlines():
        if "\t" not in line:
            continue
        k, v = line.split("\t", 1)
        out[k.strip()] = v.strip()
    return out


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


# Extract concise microcode/stepping summary from first cpu block
cpuinfo_first: dict[str, str] = {}
for line in read_text("cpuinfo.txt").splitlines():
    if not line.strip():
        break
    if ":" in line:
        k, v = line.split(":", 1)
        k = k.strip()
        if k in {"vendor_id", "cpu family", "model", "model name", "stepping", "microcode", "cpu MHz", "cache size", "bugs"}:
            cpuinfo_first[k] = v.strip()

bench = json.loads(read_text("microbench_raw.json"))

payload = {
    "phase": 3,
    "topic": "compute_cache_syscall",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "cpuinfo_cpu0": cpuinfo_first,
    "cpu_topology": parse_tsv_rows("cpu_topology.tsv"),
    "cache_topology": parse_tsv_rows("cache_topology.tsv"),
    "cpufreq_cpu0": read_text("cpufreq_cpu0.txt"),
    "dmi": parse_tsv_dict("dmi.tsv"),
    "sys_hypervisor": read_text("sys_hypervisor.txt"),
    "vulnerabilities": parse_tsv_dict("vulnerabilities.tsv"),
    "microbenchmarks": bench,
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
