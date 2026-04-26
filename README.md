# Infrastructure Observability & Alerting Stack

> A production-grade SRE monitoring platform built with Prometheus, Grafana, and Alertmanager — containerized with Docker Compose. Designed to mirror real-world observability practices used in cloud-native security infrastructure.

**📊 Live Dashboard Snapshot:** [System Metrics (CPU / RAM / Network)](https://ashishsoni370066.grafana.net/dashboard/snapshot/KGFkWcuYV4UDIubEhF2h7gcbIrLqgGzE) — Real metrics captured from local machine, forwarded to Grafana Cloud via Prometheus remote_write

[![Stack](https://img.shields.io/badge/Stack-Prometheus%20%7C%20Grafana%20%7C%20Alertmanager-orange)](https://prometheus.io)
[![Docker](https://img.shields.io/badge/Containerized-Docker%20Compose-blue)](https://docs.docker.com/compose)
[![Language](https://img.shields.io/badge/Scripting-Python-green)](https://python.org)
[![License](https://img.shields.io/badge/License-MIT-lightgrey)](#)

---

## 🎯 Problem Statement

Modern infrastructure teams operate dozens of services simultaneously. Without automated observability, engineers only discover failures *after* users report them — causing costly downtime. This project implements a full **metrics → alerting → notification pipeline** that enables proactive incident detection before impact reaches end users.

---

## 🏗️ System Architecture

```
┌─────────────────────────────────────────────────────┐
│                 Host Machine / Server                │
│                                                      │
│  ┌─────────────────┐    ┌──────────────────────┐   │
│  │  Node Exporter  │    │  Process Exporter    │   │
│  │  (port 9100)    │    │  (port 9256)         │   │
│  │                 │    │                      │   │
│  │ CPU · RAM · Disk│    │ Per-process CPU/RAM  │   │
│  │ Network · FS    │    │ Thread counts · FDs  │   │
│  └────────┬────────┘    └──────────┬───────────┘   │
│           │  scrape every 15s      │               │
│           └────────────┬───────────┘               │
│                        ▼                            │
│           ┌────────────────────────┐               │
│           │     PROMETHEUS         │               │
│           │     (port 9090)        │               │
│           │                        │               │
│           │  • TSDB storage (15d)  │               │
│           │  • 12 alert rules      │               │
│           │  • PromQL engine       │               │
│           └──────────┬─────────────┘               │
│                      │                              │
│          ┌───────────┴────────────┐                │
│          ▼                        ▼                │
│  ┌───────────────┐    ┌────────────────────────┐  │
│  │    GRAFANA    │    │     ALERTMANAGER        │  │
│  │  (port 3000)  │    │     (port 9093)         │  │
│  │               │    │                         │  │
│  │  2 Dashboards │    │  Routing · Grouping     │  │
│  │  Live graphs  │    │  Deduplication          │  │
│  │  PromQL panels│    │  Gmail SMTP alerts      │  │
│  └───────────────┘    └────────────────────────┘  │
└─────────────────────────────────────────────────────┘
```

---

## 🧩 Components & Responsibilities

| Component | Image | Role |
|-----------|-------|------|
| **Prometheus** | `prom/prometheus:v2.51.0` | Metrics collection, storage (15-day TSDB), alert rule evaluation |
| **Grafana** | `grafana/grafana:10.3.3` | Visualization dashboards, auto-provisioned from JSON |
| **Alertmanager** | `prom/alertmanager:v0.27.0` | Alert routing, deduplication, Gmail SMTP delivery |
| **Node Exporter** | `prom/node-exporter:v1.7.0` | OS-level metrics: CPU, RAM, disk, network, filesystem |
| **Process Exporter** | `ncabatoff/process-exporter:0.7.10` | Per-process CPU/memory tracking |
| **Auth Log Monitor** | Python (custom) | SSH brute-force detection via sliding-window log analysis |

---

## 📊 Dashboards

### 1. System Metrics (CPU / RAM / Disk / Network)
- Real-time CPU usage gauge + historical trend
- Memory utilization over time
- Network I/O (bytes received/transmitted per interface)
- Disk I/O read/write throughput
- System load average (1m / 5m / 15m)
- Open file descriptor count

### 2. Process Monitoring (CPU / Memory per Process)
- Top processes by CPU usage (line chart, color-coded by process)
- Top processes by RSS memory (trend over time)
- Live process snapshot table (PID, CPU%, RSS, threads)
- Process count per group (detects fork bombs / crash loops)
- Open file descriptors per process

---

## 🚨 Alert Rules (12 Rules Across 5 Categories)

| Alert | Expression | Threshold | Severity | For |
|-------|-----------|-----------|----------|-----|
| HighCPUUsage | `(1 - avg(rate(node_cpu_seconds_total{mode="idle"}[2m]))) * 100` | > 80% | ⚠️ Warning | 2m |
| CriticalCPUUsage | same | > 95% | 🔴 Critical | 1m |
| HighMemoryUsage | `(1 - (MemAvailable / MemTotal)) * 100` | > 85% | ⚠️ Warning | 1m |
| CriticalMemoryUsage | same | > 95% | 🔴 Critical | 30s |
| HighDiskUsage | filesystem available ratio | > 90% | ⚠️ Warning | 1m |
| CriticalDiskUsage | same | > 95% | 🔴 Critical | 30s |
| DiskWillFillIn24Hours | `predict_linear(...[6h], 86400)` | < 0 | ⚠️ Warning | 10m |
| ProcessHighCPU | `rate(namedprocess_cpu_seconds_total[1m]) * 100` | > 70% | ⚠️ Warning | 1m |
| ProcessHighMemory | `namedprocess_memory_bytes{memtype="resident"}` | > 2GB | ⚠️ Warning | 2m |
| HighNetworkReceive | `rate(node_network_receive_bytes_total[5m])` | > 100MB/s | ⚠️ Warning | 2m |
| ExporterDown | `up == 0` | any | 🔴 Critical | 1m |
| HighSystemLoad | `node_load15 > count(node_cpu...)` | > cores | ⚠️ Warning | 5m |

---

## 🔐 Security Feature: SSH Brute-Force Detector

`scripts/auth_log_monitor.py` — A Python script that watches `/var/log/auth.log` in real-time:

- **Sliding window analysis** (60s default) detects repeated failed SSH logins per source IP
- Fires an alert when any single IP exceeds the threshold (default: 5 failures)
- Configurable via environment variables: `ALERT_THRESHOLD`, `WINDOW_SECONDS`, `ALERT_WEBHOOK`
- Supports webhook delivery (Slack, ntfy.sh, custom endpoint) in addition to console alerts

```bash
# Watch mode (continuous)
python3 scripts/auth_log_monitor.py

# One-shot parse
python3 scripts/auth_log_monitor.py --once --threshold 3
```

---

## 🚀 Quick Start

### Prerequisites
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) with WSL2 backend
- Gmail account with [App Password](https://myaccount.google.com/apppasswords) (requires 2-Step Verification)

### 1. Clone
```bash
git clone https://github.com/ashishSoni1234/local-monitoring-stack.git
cd local-monitoring-stack
```

### 2. Configure Environment
```bash
cp .env.example .env
# Edit .env with your Gmail credentials
```

```env
GMAIL_USER=your-email@gmail.com
GMAIL_APP_PASSWORD=xxxxxxxxxxxx     # 16-char, no spaces
ALERT_RECEIVER_EMAIL=your-email@gmail.com
GRAFANA_ADMIN_USER=admin
GRAFANA_ADMIN_PASSWORD=your-secure-password
```

### 3. Configure Alertmanager (fill in your credentials)
Edit `alertmanager/alertmanager.yml` and replace the placeholder values:
```yaml
smtp_from: 'your-email@gmail.com'
smtp_auth_username: 'your-email@gmail.com'
smtp_auth_password: 'your-app-password'
```
Also update the `to:` fields under `receivers`.

### 4. Windows Users — Apply Override
```bash
cp docker-compose.windows.yml docker-compose.override.yml
```

### 5. Launch
```bash
docker compose --project-name monitoring up -d
```

### 6. Verify
```bash
docker compose --project-name monitoring ps
# All services should show "healthy"
```

---

## 🔗 Service URLs

| Service | URL |
|---------|-----|
| 📊 Grafana | http://localhost:3000 |
| 🧠 Prometheus | http://localhost:9090 |
| 🚨 Alertmanager | http://localhost:9093 |
| 📡 Node Exporter Metrics | http://localhost:9100/metrics |
| ⚙️ Process Exporter Metrics | http://localhost:9256/metrics |

---

## 🧪 Testing

### Send a Test Alert (PowerShell)
```powershell
Invoke-RestMethod -Method POST -Uri "http://localhost:9093/api/v2/alerts" `
  -ContentType "application/json" `
  -Body '[{"labels":{"alertname":"TestAlert","severity":"warning","instance":"local-machine","category":"cpu"},"annotations":{"summary":"Test Alert","description":"Alerting pipeline is working end-to-end."}}]'
```

### Simulate CPU Spike
```bash
python scripts/simulate_high_cpu.py --duration 300
```
Then check http://localhost:9090/alerts — `HighCPUUsage` will transition to **FIRING** after 2 minutes.

### Query Metrics Directly (PromQL examples)
```promql
# Current CPU usage %
(1 - avg(rate(node_cpu_seconds_total{mode="idle"}[2m]))) * 100

# Available RAM %
node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes * 100

# Top 5 processes by CPU
topk(5, rate(namedprocess_namegroup_cpu_seconds_total[1m]) * 100)
```

---

## 🛑 Operations

```bash
# Stop (preserves data)
docker compose --project-name monitoring stop

# Restart
docker compose --project-name monitoring restart

# View logs
docker compose --project-name monitoring logs -f

# Full teardown (removes volumes)
docker compose --project-name monitoring down -v
```

---

## ⚠️ Security Notes

- `.env` is in `.gitignore` — **never commit it**
- Do not hardcode real credentials in `alertmanager.yml` before committing
- Gmail App Passwords are account-specific and can be revoked anytime at [myaccount.google.com/apppasswords](https://myaccount.google.com/apppasswords)

---

## 🪟 Windows / Docker Desktop Notes

On Windows with Docker Desktop (WSL2 backend):
- Metrics are collected from the **WSL2 Linux VM** (not the Windows host)
- Disk metrics show "No data" — rootfs mount is disabled to avoid NTFS permission conflicts
- CPU and RAM metrics accurately represent Docker workload resource usage
- Process metrics show Linux-side processes (dockerd, containerd, etc.)

---

## 📁 Project Structure

```
.
├── alertmanager/
│   └── alertmanager.yml          # Alert routing, grouping, Gmail config
├── grafana/
│   ├── dashboards/               # Pre-built dashboard JSON files
│   │   ├── system-metrics.json
│   │   └── process-monitoring.json
│   └── provisioning/             # Auto-load datasource + dashboards
│       ├── datasources/
│       └── dashboards/
├── prometheus/
│   ├── prometheus.yml            # Scrape config, Alertmanager target
│   └── alert.rules.yml           # 12 alert rules across 5 categories
├── process-exporter/
│   └── config.yml                # Named process group definitions
├── scripts/
│   ├── simulate_high_cpu.py      # CPU stress test for alert validation
│   └── auth_log_monitor.py       # SSH brute-force detection
├── docker-compose.yml            # Main stack definition
├── docker-compose.windows.yml    # Windows/WSL2 override
├── .env.example                  # Credential template (safe to commit)
└── Makefile                      # Convenience targets (start/stop/logs)
```

---

## 🛠️ Tech Stack

`Prometheus` · `Grafana` · `Alertmanager` · `Docker Compose` · `Python 3` · `PromQL` · `Node Exporter` · `Process Exporter` · `Gmail SMTP` · `YAML` · `Bash/Make`
