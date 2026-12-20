#!/usr/bin/env bash
set -euo pipefail

# Phase 6: Extended public networking, DNS, TLS certificate chain, and egress matrix.
# Preserves raw evidence in data/raw/phase6/ and emits data/phase6_net_tls.json.
# Strictly tests documented public endpoints (no internal/gateway/metadata probing,
# no proxy credentials, no env dumps).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase6"
OUT_JSON="${REPO_ROOT}/data/phase6_net_tls.json"

mkdir -p "${RAW_DIR}"

# 1. Local extra CA directory check (filenames only; no private key reads)
if [[ -d /usr/local/share/ca-certificates ]]; then
  ls -la /usr/local/share/ca-certificates > "${RAW_DIR}/local_ca_dir.txt" 2>&1 || true
else
  echo "not present" > "${RAW_DIR}/local_ca_dir.txt"
fi

# 2. Raw openssl s_client certificate chain snapshots (public hosts only)
TLS_HOSTS=(example.com github.com pypi.org cloudflare.com)
for host in "${TLS_HOSTS[@]}"; do
  if command -v openssl >/dev/null 2>&1; then
    echo | timeout 8 openssl s_client -connect "${host}:443" -servername "${host}" -showcerts -verify_return_error \
      > "${RAW_DIR}/tls_${host}.txt" 2>&1 || true
  fi
done

# 3. Bounded public download throughput sample (10 MiB, discarded to /dev/null)
if command -v curl >/dev/null 2>&1; then
  curl -s -o /dev/null --max-time 15 \
    -w '{"url":"https://speed.cloudflare.com/__down?bytes=10485760","exit_code":0,"http_code":%{http_code},"ssl_verify_result":%{ssl_verify_result},"http_version":"%{http_version}","size_download_bytes":%{size_download},"speed_download_bps":%{speed_download},"time_namelookup_s":%{time_namelookup},"time_connect_s":%{time_connect},"time_appconnect_s":%{time_appconnect},"time_starttransfer_s":%{time_starttransfer},"time_total_s":%{time_total}}\n' \
    "https://speed.cloudflare.com/__down?bytes=10485760" \
    > "${RAW_DIR}/wan_download_10m.json" 2> "${RAW_DIR}/wan_download_10m.err" \
    || {
      rc=$?
      printf '{"url":"https://speed.cloudflare.com/__down?bytes=10485760","exit_code":%d}\n' "${rc}" > "${RAW_DIR}/wan_download_10m.json"
    }
fi

# 4. Python DNS, TLS summary, synthetic-range check, and public port/protocol egress matrix
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import ipaddress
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

SYNTHETIC_NETS = [
    ipaddress.ip_network("198.18.0.0/15"),
    ipaddress.ip_network("192.0.2.0/24"),
    ipaddress.ip_network("198.51.100.0/24"),
    ipaddress.ip_network("203.0.113.0/24"),
]


def is_synthetic(ip_str: str) -> bool:
    try:
        ip = ipaddress.ip_address(ip_str)
    except ValueError:
        return False
    return ip.version == 4 and any(ip in n for n in SYNTHETIC_NETS)


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8", errors="replace").strip() if p.exists() else ""


# A. DNS resolution check
dns_hosts = ["example.com", "github.com", "api.github.com", "pypi.org", "cloudflare.com"]
dns_results = []
example_ipv6 = None
for host in dns_hosts:
    t0 = time.perf_counter()
    try:
        infos = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
        dt_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        v4 = sorted({i[4][0] for i in infos if i[0] == socket.AF_INET})
        v6 = sorted({i[4][0] for i in infos if i[0] == socket.AF_INET6})
        if host == "example.com" and v6:
            example_ipv6 = v6[0]
        dns_results.append({
            "host": host,
            "ok": True,
            "latency_ms": dt_ms,
            "ipv4": v4,
            "ipv6": v6,
            "any_synthetic_ipv4": any(is_synthetic(x) for x in v4),
        })
    except OSError as e:
        dt_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        dns_results.append({"host": host, "ok": False, "latency_ms": dt_ms, "error": str(e)})

(raw_dir / "dns_results.json").write_text(json.dumps(dns_results, indent=2) + "\n", encoding="utf-8")

# B. TLS chain summary via Python ssl + openssl text metadata
tls_hosts = ["example.com", "github.com", "pypi.org", "cloudflare.com"]
tls_results = []
ctx = ssl.create_default_context()
for host in tls_hosts:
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
                entry["subject"] = {k: v for rdn in cert.get("subject", ()) for k, v in rdn}
                entry["issuer"] = {k: v for rdn in cert.get("issuer", ()) for k, v in rdn}
                entry["not_before"] = cert.get("notBefore", "")
                entry["not_after"] = cert.get("notAfter", "")
    except Exception as e:
        entry["ok"] = False
        entry["error"] = f"{type(e).__name__}: {e}"

    raw_tls = read_text(f"tls_{host}.txt")
    m = re.search(r"Verify return code:\s*(.+)", raw_tls)
    if m:
        entry["openssl_verify"] = m.group(1).strip()
    chain_lines = [ln.strip() for ln in raw_tls.splitlines() if re.match(r"^\s*\d+\s+s:", ln)]
    entry["chain_subjects"] = chain_lines
    tls_results.append(entry)

(raw_dir / "tls_summary.json").write_text(json.dumps(tls_results, indent=2) + "\n", encoding="utf-8")


# C. Minimal public port/protocol egress matrix
def test_tcp(host: str, port: int, family=socket.AF_INET, timeout: float = 3.0) -> dict:
    t0 = time.perf_counter()
    try:
        with socket.socket(family, socket.SOCK_STREAM) as s:
            s.settimeout(timeout)
            s.connect((host, port))
            return {"ok": True, "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}
    except OSError as e:
        return {"ok": False, "errno": e.errno, "error": str(e), "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}


def build_dns_query(qname: str = "example.com") -> bytes:
    header = struct.pack("!HHHHHH", 0x1234, 0x0100, 1, 0, 0, 0)
    q = b"".join(bytes([len(lbl)]) + lbl.encode("ascii") for lbl in qname.split(".")) + b"\x00"
    return header + q + struct.pack("!HH", 1, 1)


def test_dns_udp(server: str = "1.1.1.1", port: int = 53, timeout: float = 3.0) -> dict:
    pkt = build_dns_query("example.com")
    t0 = time.perf_counter()
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.settimeout(timeout)
            s.sendto(pkt, (server, port))
            resp, addr = s.recvfrom(512)
            return {
                "ok": len(resp) >= 12 and resp[:2] == pkt[:2],
                "bytes": len(resp),
                "from": addr[0],
                "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2),
            }
    except OSError as e:
        return {"ok": False, "errno": e.errno, "error": str(e), "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}


def test_dns_tcp(server: str = "1.1.1.1", port: int = 53, timeout: float = 3.0) -> dict:
    pkt = build_dns_query("example.com")
    framed = struct.pack("!H", len(pkt)) + pkt
    t0 = time.perf_counter()
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.settimeout(timeout)
            s.connect((server, port))
            s.sendall(framed)
            hdr = s.recv(2)
            if len(hdr) < 2:
                return {"ok": False, "error": "short header", "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}
            rlen = struct.unpack("!H", hdr)[0]
            body = s.recv(rlen)
            return {
                "ok": len(body) >= 12 and body[:2] == pkt[:2],
                "bytes": len(body),
                "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2),
            }
    except OSError as e:
        return {"ok": False, "errno": e.errno, "error": str(e), "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}


def test_ntp_udp(host: str = "time.cloudflare.com", port: int = 123, timeout: float = 3.0) -> dict:
    pkt = b"\x1b" + 47 * b"\x00"  # NTPv3 client request
    t0 = time.perf_counter()
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.settimeout(timeout)
            s.sendto(pkt, (host, port))
            resp, addr = s.recvfrom(128)
            return {
                "ok": len(resp) == 48,
                "bytes": len(resp),
                "from": addr[0],
                "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2),
            }
    except OSError as e:
        return {"ok": False, "errno": e.errno, "error": str(e), "latency_ms": round((time.perf_counter() - t0) * 1000.0, 2)}


egress = {
    "tcp_443_example_com": test_tcp("example.com", 443),
    "tcp_80_example_com": test_tcp("example.com", 80),
    "udp_53_1_1_1_1": test_dns_udp("1.1.1.1", 53),
    "tcp_53_1_1_1_1": test_dns_tcp("1.1.1.1", 53),
    "udp_123_time_cloudflare_com": test_ntp_udp("time.cloudflare.com", 123),
    "tcp_443_ipv6_example_com": test_tcp(example_ipv6, 443, family=socket.AF_INET6) if example_ipv6 else {"ok": False, "error": "no AAAA resolved"},
}
(raw_dir / "egress_matrix.json").write_text(json.dumps(egress, indent=2) + "\n", encoding="utf-8")

wan_dl = None
try:
    wan_dl = json.loads(read_text("wan_download_10m.json"))
except json.JSONDecodeError:
    wan_dl = {"parse_error": True}

payload = {
    "phase": 6,
    "topic": "extended_networking_and_tls",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "local_ca_dir": read_text("local_ca_dir.txt"),
    "dns_results": dns_results,
    "tls_results": tls_results,
    "egress_matrix": egress,
    "wan_download_10m": wan_dl,
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
