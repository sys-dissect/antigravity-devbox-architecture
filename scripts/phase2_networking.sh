#!/usr/bin/env bash
set -euo pipefail

# Phase 2: Read-only user-space networking snapshot & loopback microbenchmark.
# Captures interface topology, routing tables, resolver config, aggregate socket
# stats, selected TCP/IP sysctls, and a self-contained 127.0.0.1 RTT/throughput
# test. Does NOT probe metadata endpoints, host/harness services, proxy
# internals, or environment variables.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
RAW_DIR="${REPO_ROOT}/data/raw/phase2"
OUT_JSON="${REPO_ROOT}/data/phase2_networking.json"

mkdir -p "${RAW_DIR}"

# 1. Standard user-space interface, route, resolver, and socket snapshots
if command -v ip >/dev/null 2>&1; then
  ip -br link show > "${RAW_DIR}/ip_br_link.txt" 2>&1 || true
  ip -br addr show > "${RAW_DIR}/ip_br_addr.txt" 2>&1 || true
  ip link show > "${RAW_DIR}/ip_link.txt" 2>&1 || true
  ip addr show > "${RAW_DIR}/ip_addr.txt" 2>&1 || true
  ip route show > "${RAW_DIR}/ip_route.txt" 2>&1 || true
  ip -6 route show > "${RAW_DIR}/ip6_route.txt" 2>&1 || true
  ip -j addr show > "${RAW_DIR}/ip_addr.json" 2>/dev/null || true
  ip -j route show > "${RAW_DIR}/ip_route.json" 2>/dev/null || true
fi

if [[ -r /etc/resolv.conf ]]; then
  cat /etc/resolv.conf > "${RAW_DIR}/resolv.conf.txt"
fi
if [[ -r /etc/hosts ]]; then
  cat /etc/hosts > "${RAW_DIR}/hosts.txt"
fi
if [[ -r /proc/net/dev ]]; then
  cat /proc/net/dev > "${RAW_DIR}/proc_net_dev.txt"
fi
if command -v ss >/dev/null 2>&1; then
  ss -s > "${RAW_DIR}/ss_s.txt" 2>&1 || true
fi

# 2. Selected networking sysctl parameters (read-only)
SYSCTL_KEYS=(
  net.ipv4.tcp_congestion_control
  net.ipv4.tcp_available_congestion_control
  net.ipv4.ip_local_port_range
  net.ipv4.ip_forward
  net.ipv4.tcp_rmem
  net.ipv4.tcp_wmem
  net.ipv4.tcp_fastopen
  net.core.default_qdisc
  net.core.rmem_default
  net.core.rmem_max
  net.core.wmem_default
  net.core.wmem_max
  net.core.somaxconn
)
: > "${RAW_DIR}/sysctl_net.tsv"
if command -v sysctl >/dev/null 2>&1; then
  for key in "${SYSCTL_KEYS[@]}"; do
    val="$(sysctl -n "${key}" 2>/dev/null || true)"
    if [[ -n "${val}" ]]; then
      printf "%s\t%s\n" "${key}" "${val}" >> "${RAW_DIR}/sysctl_net.tsv"
    fi
  done
fi

# 3. Single standard outbound HTTPS check (status/timing only, no headers/env)
if command -v curl >/dev/null 2>&1; then
  curl -s -o /dev/null --max-time 5 \
    -w '{"url":"https://example.com","exit_code":0,"http_code":%{http_code},"ssl_verify_result":%{ssl_verify_result},"http_version":"%{http_version}","remote_ip":"%{remote_ip}","remote_port":%{remote_port},"time_namelookup_s":%{time_namelookup},"time_connect_s":%{time_connect},"time_appconnect_s":%{time_appconnect},"time_starttransfer_s":%{time_starttransfer},"time_total_s":%{time_total}}\n' \
    https://example.com > "${RAW_DIR}/outbound_example.json" 2>"${RAW_DIR}/outbound_example.err" \
    || {
      rc=$?
      printf '{"url":"https://example.com","exit_code":%d}\n' "${rc}" > "${RAW_DIR}/outbound_example.json"
    }
fi

# 4. Self-contained loopback TCP RTT + throughput microbenchmark & JSON build
RAW_DIR="${RAW_DIR}" OUT_JSON="${OUT_JSON}" python3 - <<'PY'
import datetime
import json
import os
import socket
import statistics
import threading
import time
from pathlib import Path

raw_dir = Path(os.environ["RAW_DIR"])
out_json = Path(os.environ["OUT_JSON"])


def read_text(name: str) -> str:
    p = raw_dir / name
    return p.read_text(encoding="utf-8").strip() if p.exists() else ""


def read_json(name: str):
    p = raw_dir / name
    if not p.exists():
        return None
    text = p.read_text(encoding="utf-8").strip()
    if not text:
        return None
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return None


def parse_sysctl(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in text.splitlines():
        if "\t" not in line:
            continue
        k, v = line.split("\t", 1)
        out[k.strip()] = " ".join(v.strip().split())
    return out


def bench_loopback_rtt(iterations: int = 1000) -> dict[str, float]:
    ready = threading.Event()
    port_holder: list[int] = []

    def server() -> None:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as srv:
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.bind(("127.0.0.1", 0))
            srv.listen(1)
            port_holder.append(srv.getsockname()[1])
            ready.set()
            conn, _ = srv.accept()
            with conn:
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                for _ in range(iterations + 20):
                    data = conn.recv(1)
                    if not data:
                        break
                    conn.sendall(data)

    t = threading.Thread(target=server, daemon=True)
    t.start()
    ready.wait()
    samples_us: list[float] = []
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as cli:
        cli.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        cli.connect(("127.0.0.1", port_holder[0]))
        # Warm-up
        for _ in range(20):
            cli.sendall(b"w")
            if cli.recv(1) != b"w":
                raise RuntimeError("loopback warmup mismatch")
        for _ in range(iterations):
            t0 = time.perf_counter_ns()
            cli.sendall(b"x")
            if cli.recv(1) != b"x":
                raise RuntimeError("loopback echo mismatch")
            t1 = time.perf_counter_ns()
            samples_us.append((t1 - t0) / 1000.0)
    t.join()
    samples_us.sort()
    return {
        "iterations": iterations,
        "min_us": round(samples_us[0], 2),
        "p50_us": round(statistics.median(samples_us), 2),
        "p95_us": round(samples_us[int(iterations * 0.95) - 1], 2),
        "p99_us": round(samples_us[int(iterations * 0.99) - 1], 2),
        "max_us": round(samples_us[-1], 2),
        "mean_us": round(statistics.mean(samples_us), 2),
    }


def bench_loopback_throughput(total_mib: int = 512, chunk_kib: int = 64) -> dict[str, float]:
    total_bytes = total_mib * 1024 * 1024
    chunk = b"\x55" * (chunk_kib * 1024)
    ready = threading.Event()
    port_holder: list[int] = []
    received_holder: list[int] = [0]

    def server() -> None:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as srv:
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.bind(("127.0.0.1", 0))
            srv.listen(1)
            port_holder.append(srv.getsockname()[1])
            ready.set()
            conn, _ = srv.accept()
            with conn:
                n = 0
                buf = bytearray(chunk_kib * 1024)
                view = memoryview(buf)
                while True:
                    r = conn.recv_into(view)
                    if r == 0:
                        break
                    n += r
                received_holder[0] = n

    t = threading.Thread(target=server, daemon=True)
    t.start()
    ready.wait()
    t0 = time.perf_counter()
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as cli:
        cli.connect(("127.0.0.1", port_holder[0]))
        sent = 0
        while sent < total_bytes:
            to_send = min(len(chunk), total_bytes - sent)
            cli.sendall(chunk[:to_send])
            sent += to_send
    t.join()
    elapsed_s = time.perf_counter() - t0
    gib_per_s = (received_holder[0] / (1024 ** 3)) / elapsed_s
    gbps = (received_holder[0] * 8 / 1e9) / elapsed_s
    return {
        "total_mib": total_mib,
        "chunk_kib": chunk_kib,
        "bytes_transferred": received_holder[0],
        "elapsed_s": round(elapsed_s, 4),
        "throughput_gib_s": round(gib_per_s, 2),
        "throughput_gbps": round(gbps, 2),
    }


rtt = bench_loopback_rtt()
tput = bench_loopback_throughput()
(raw_dir / "loopback_bench.json").write_text(
    json.dumps({"rtt": rtt, "throughput": tput}, indent=2) + "\n",
    encoding="utf-8",
)

# Normalize interface summary from ip -j addr if available
ip_addr_json = read_json("ip_addr.json")
interfaces = []
if isinstance(ip_addr_json, list):
    for iface in ip_addr_json:
        addrs = [
            f"{a.get('local')}/{a.get('prefixlen')}"
            for a in iface.get("addr_info", [])
            if "local" in a and "prefixlen" in a
        ]
        interfaces.append(
            {
                "ifname": iface.get("ifname"),
                "operstate": iface.get("operstate"),
                "mtu": iface.get("mtu"),
                "qdisc": iface.get("qdisc"),
                "link_type": iface.get("link_type"),
                "addresses": addrs,
            }
        )

payload = {
    "phase": 2,
    "topic": "networking",
    "collected_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "interfaces": interfaces,
    "routes_ipv4": read_json("ip_route.json"),
    "routes_ipv6_raw": read_text("ip6_route.txt"),
    "resolv_conf": read_text("resolv.conf.txt").splitlines(),
    "hosts": read_text("hosts.txt").splitlines(),
    "socket_summary_raw": read_text("ss_s.txt"),
    "sysctl": parse_sysctl(read_text("sysctl_net.tsv")),
    "outbound_https_check": read_json("outbound_example.json"),
    "loopback_benchmark": {
        "rtt_tcp_nodelay_1b": rtt,
        "throughput_tcp_stream": tput,
    },
}

out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(f"Wrote {out_json} and raw snapshots in {raw_dir}")
PY
