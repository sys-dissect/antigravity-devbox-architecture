#!/usr/bin/env bash
set -euo pipefail

# Phase 9: Network driver/PMTU/C-loopback/WAN, public CA metadata & extra TLS hosts,
# clocksource, kernel config, container runtime versions, NTP skew, and scrubbed dmesg.
# Strictly read-only public metadata and safe probes (no /opt/antigravity/tokens,
# no PID 1 env/cmdline/maps, no internal/gateway/metadata port scanning).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase9"
OUT_JSON="${REPO_ROOT}/data/phase9_net_kernel_deep.json"
PROBE_SRC="${SCRIPT_DIR}/phase9_loopback.c"
PROBE_BIN="$(mktemp /tmp/phase9_loopback.XXXXXX)"

cleanup() {
  rm -f "${PROBE_BIN}"
}
trap cleanup EXIT

mkdir -p "${RAW_DIR}"

# 1. NIC driver & ethtool offloads (read-only)
{
  echo "=== sysfs enp0s3 ==="
  if [[ -L /sys/class/net/enp0s3/device/driver ]]; then
    echo "driver=$(basename "$(readlink -f /sys/class/net/enp0s3/device/driver)")"
  fi
  if [[ -r /sys/class/net/enp0s3/device/uevent ]]; then
    cat /sys/class/net/enp0s3/device/uevent
  fi
  for f in mtu speed duplex tx_queue_len operstate addr_assign_type; do
    if [[ -r "/sys/class/net/enp0s3/${f}" ]]; then
      echo "${f}=$(cat "/sys/class/net/enp0s3/${f}" 2>/dev/null || echo '')"
    fi
  done
  if command -v ethtool >/dev/null 2>&1; then
    echo "=== ethtool -i enp0s3 ==="
    ethtool -i enp0s3 2>&1 || true
    echo "=== ethtool -k enp0s3 (key offloads) ==="
    ethtool -k enp0s3 2>&1 | grep -E 'rx-checksumming|tx-checksumming|scatter-gather|tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload|large-receive-offload' || true
  else
    echo "ethtool not installed"
  fi
} > "${RAW_DIR}/nic_driver_offloads.txt"

# 2. C loopback baseline
gcc -O2 -pthread -Wall -Wextra "${PROBE_SRC}" -o "${PROBE_BIN}" 2> "${RAW_DIR}/probe_compile.err"
"${PROBE_BIN}" > "${RAW_DIR}/loopback_c_raw.json" 2> "${RAW_DIR}/loopback_c.err"

# 3. DF-bit Path MTU probe (ping if available)
if command -v ping >/dev/null 2>&1; then
  {
    echo "=== ping -c 2 -W 2 -M do -s 1432 1.1.1.1 (1460B IP) ==="
    ping -c 2 -W 2 -M do -s 1432 1.1.1.1 2>&1 || true
    echo "=== ping -c 1 -W 2 -M do -s 1433 1.1.1.1 (1461B IP) ==="
    ping -c 1 -W 2 -M do -s 1433 1.1.1.1 2>&1 || true
  } > "${RAW_DIR}/pmtu_ping.txt"
else
  echo "ping not installed" > "${RAW_DIR}/pmtu_ping.txt"
fi

# 4. Bounded 50 MiB WAN download sample (discarded to /dev/null)
if command -v curl >/dev/null 2>&1; then
  curl -s -o /dev/null --max-time 25 \
    -w '{"url":"https://speed.cloudflare.com/__down?bytes=52428800","exit_code":0,"http_code":%{http_code},"ssl_verify_result":%{ssl_verify_result},"http_version":"%{http_version}","size_download_bytes":%{size_download},"speed_download_bps":%{speed_download},"time_namelookup_s":%{time_namelookup},"time_connect_s":%{time_connect},"time_appconnect_s":%{time_appconnect},"time_starttransfer_s":%{time_starttransfer},"time_total_s":%{time_total}}\n' \
    "https://speed.cloudflare.com/__down?bytes=52428800" \
    > "${RAW_DIR}/wan_download_50m.json" 2> "${RAW_DIR}/wan_download_50m.err" \
    || {
      rc=$?
      printf '{"url":"https://speed.cloudflare.com/__down?bytes=52428800","exit_code":%d}\n' "${rc}" > "${RAW_DIR}/wan_download_50m.json"
    }
fi

# 5. Public X.509 metadata for /usr/local/share/ca-certificates/jules-rootCA.crt (NO private keys)
if [[ -r /usr/local/share/ca-certificates/jules-rootCA.crt ]] && command -v openssl >/dev/null 2>&1; then
  {
    openssl x509 -in /usr/local/share/ca-certificates/jules-rootCA.crt -noout -subject -issuer -dates -fingerprint -sha256 -serial
    openssl x509 -in /usr/local/share/ca-certificates/jules-rootCA.crt -noout -text | grep -A 2 -E 'Public Key Algorithm:|Basic Constraints|Key Usage|Subject Alternative Name' || true
  } > "${RAW_DIR}/jules_rootca_meta.txt" 2>&1 || true
else
  echo "not readable or openssl missing" > "${RAW_DIR}/jules_rootca_meta.txt"
fi

# 6. Clocksource, uptime, kernel config presence, runtime versions
{
  echo "current=$(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null || echo '')"
  echo "available=$(cat /sys/devices/system/clocksource/clocksource0/available_clocksource 2>/dev/null || echo '')"
  echo "uptime=$(cat /proc/uptime 2>/dev/null || echo '')"
} > "${RAW_DIR}/clocksource_uptime.txt"

{
  for tool in runc containerd systemctl; do
    if command -v "${tool}" >/dev/null 2>&1; then
      echo "=== ${tool} ==="
      "${tool}" --version 2>&1 | head -n 3 || true
    fi
  done
  if [[ -L /sbin/init ]]; then
    echo "sbin_init_target=$(basename "$(readlink /sbin/init)")"
  fi
} > "${RAW_DIR}/runtime_versions.txt"

# Kernel config check (grep only safe virt/fs/security flags)
{
  cfg_found=""
  if [[ -r /proc/config.gz ]]; then
    cfg_found="/proc/config.gz"
    echo "source=/proc/config.gz"
    zcat /proc/config.gz | grep -E '^(# )?CONFIG_(VIRTIO_BLK|VIRTIO_NET|VIRTIO_FS|VIRTIO_PMEM|EROFS_FS|OVERLAY_FS|EXT4_FS|SECURITY_APPARMOR|SECURITY_YAMA|SECURITY_SELINUX|SECURITY_LOCKDOWN_LSM|SECCOMP|BPF_SYSCALL|USER_NS|KVM_GUEST|HYPERVISOR_GUEST|LIBNVDIMM|DEV_DAX|FS_DAX|PAGE_TABLE_ISOLATION|RETPOLINE|MITIGATION_IBRS_ENTRY|MITIGATION_CALL_DEPTH_TRACKING)[= ]' || true
  elif [[ -r "/boot/config-$(uname -r)" ]]; then
    cfg_found="/boot/config-$(uname -r)"
    echo "source=${cfg_found}"
    grep -E '^(# )?CONFIG_(VIRTIO_BLK|VIRTIO_NET|VIRTIO_FS|VIRTIO_PMEM|EROFS_FS|OVERLAY_FS|EXT4_FS|SECURITY_APPARMOR|SECURITY_YAMA|SECURITY_SELINUX|SECURITY_LOCKDOWN_LSM|SECCOMP|BPF_SYSCALL|USER_NS|KVM_GUEST|HYPERVISOR_GUEST|LIBNVDIMM|DEV_DAX|FS_DAX|PAGE_TABLE_ISOLATION|RETPOLINE|MITIGATION_IBRS_ENTRY|MITIGATION_CALL_DEPTH_TRACKING)[= ]' "${cfg_found}" || true
  else
    echo "source=not_exposed"
  fi
} > "${RAW_DIR}/kernel_config_subset.txt"

# Check dmesg readability (strictly filtered non-sensitive hardware/kernel init lines only)
if dmesg > /dev/null 2>&1; then
  {
    echo "readable=true"
    dmesg | grep -E 'Linux version|Hypervisor detected|DMI:|clocksource:|smpboot: Allowing|virtio_blk|virtio_net|virtio_fs|virtio_pmem|pmem0|nd_pmem|EXT4-fs \(vda\)|erofs|overlayfs:|Command line' | grep -v 'Command line' | head -n 60 || true
  } > "${RAW_DIR}/dmesg_hw_filtered.txt"
else
  echo "readable=false" > "${RAW_DIR}/dmesg_hw_filtered.txt"
fi

# 7. Python: CA bundle match, 4 extra public dev TLS hosts, UDP PMTU fallback, NTP skew, JSON build
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import hashlib
import json
import os
import re
import socket
import ssl
import struct
import time
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8", errors="replace").strip() if p.exists() else ""


# A. Check whether jules-rootCA.crt SHA-256 fingerprint is present in system CA bundle
ca_bundle_match = {"local_cert_sha256": None, "in_system_bundle": False}
meta_txt = read_text("jules_rootca_meta.txt")
m_fp = re.search(r"sha256 Fingerprint=([0-9A-Fa-f:]+)", meta_txt)
if m_fp:
    target_fp = m_fp.group(1).replace(":", "").lower()
    ca_bundle_match["local_cert_sha256"] = target_fp
    bundle_path = Path("/etc/ssl/certs/ca-certificates.crt")
    if bundle_path.exists():
        pem = bundle_path.read_text(encoding="utf-8", errors="ignore")
        certs = re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pem, re.S)
        ca_bundle_match["system_bundle_cert_count"] = len(certs)
        for c in certs:
            der = ssl.PEM_cert_to_DER_cert(c)
            if hashlib.sha256(der).hexdigest() == target_fp:
                ca_bundle_match["in_system_bundle"] = True
                break

# B. 4 extra public dev registry/API TLS hosts
extra_hosts = ["registry.npmjs.org", "proxy.golang.org", "crates.io", "www.googleapis.com"]
extra_tls = []
ctx = ssl.create_default_context()
for host in extra_hosts:
    entry = {"host": host}
    try:
        t0 = time.perf_counter()
        with socket.create_connection((host, 443), timeout=6) as sock:
            with ctx.wrap_socket(sock, server_hostname=host) as ssock:
                cert = ssock.getpeercert()
                entry["ok"] = True
                entry["tls_version"] = ssock.version()
                entry["cipher"] = ssock.cipher()[0] if ssock.cipher() else ""
                entry["handshake_total_ms"] = round((time.perf_counter() - t0) * 1000.0, 2)
                entry["issuer"] = {k: v for rdn in cert.get("issuer", ()) for k, v in rdn}
                entry["subject"] = {k: v for rdn in cert.get("subject", ()) for k, v in rdn}
    except Exception as e:
        entry["ok"] = False
        entry["error"] = f"{type(e).__name__}: {e}"
    extra_tls.append(entry)

# C. UDP DF-bit check (fallback/complement to ping)
IP_MTU_DISCOVER = 10
IP_PMTUDISC_DO = 2
udp_pmtu = {}
for payload_len in (1432, 1433):
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.setsockopt(socket.IPPROTO_IP, IP_MTU_DISCOVER, IP_PMTUDISC_DO)
            s.settimeout(1.0)
            s.sendto(b"\x00" * payload_len, ("1.1.1.1", 33434))
            udp_pmtu[f"udp_{payload_len}_ip_{payload_len + 28}"] = {"sent": True}
    except OSError as e:
        udp_pmtu[f"udp_{payload_len}_ip_{payload_len + 28}"] = {"sent": False, "errno": e.errno, "error": str(e)}

# D. NTP clock skew measurement (RFC 5905 4-timestamp offset)
NTP_DELTA = 2208988800
ntp_skew = {}
try:
    pkt = bytearray(48)
    pkt[0] = 0x1B
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(3.0)
        t1 = time.time()
        s.sendto(pkt, ("time.cloudflare.com", 123))
        resp, addr = s.recvfrom(128)
        t4 = time.time()
    if len(resp) == 48:
        rx_s, rx_f = struct.unpack("!II", resp[32:40])
        tx_s, tx_f = struct.unpack("!II", resp[40:48])
        t2 = (rx_s - NTP_DELTA) + rx_f / (2 ** 32)
        t3 = (tx_s - NTP_DELTA) + tx_f / (2 ** 32)
        offset_ms = (((t2 - t1) + (t3 - t4)) / 2.0) * 1000.0
        rtt_ms = ((t4 - t1) - (t3 - t2)) * 1000.0
        ntp_skew = {
            "ok": True,
            "server": addr[0],
            "offset_ms": round(offset_ms, 3),
            "rtt_ms": round(rtt_ms, 3),
        }
except Exception as e:
    ntp_skew = {"ok": False, "error": str(e)}

wan_50 = None
try:
    wan_50 = json.loads(read_text("wan_download_50m.json"))
except json.JSONDecodeError:
    wan_50 = {"parse_error": True}

if isinstance(wan_50, dict) and wan_50.get("exit_code") == 0:
    body_s = wan_50["time_total_s"] - wan_50["time_starttransfer_s"]
    if body_s > 0:
        wan_50["body_phase_s"] = round(body_s, 4)
        wan_50["body_phase_mbps"] = round((wan_50["size_download_bytes"] * 8 / 1e6) / body_s, 2)

payload = {
    "phase": 9,
    "topic": "net_tls_and_kernel_deep_dive",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "nic_driver_offloads": read_text("nic_driver_offloads.txt"),
    "loopback_c": json.loads(read_text("loopback_c_raw.json")),
    "pmtu_ping_raw": read_text("pmtu_ping.txt"),
    "pmtu_udp_df": udp_pmtu,
    "wan_download_50m": wan_50,
    "jules_rootca_meta": meta_txt,
    "jules_rootca_bundle_check": ca_bundle_match,
    "extra_dev_tls_hosts": extra_tls,
    "clocksource_uptime": read_text("clocksource_uptime.txt"),
    "ntp_skew": ntp_skew,
    "runtime_versions": read_text("runtime_versions.txt"),
    "kernel_config_subset": read_text("kernel_config_subset.txt").splitlines(),
    "dmesg_hw_filtered": read_text("dmesg_hw_filtered.txt").splitlines(),
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
