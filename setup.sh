#!/usr/bin/env bash
# =============================================================================
# setup.sh — One-shot bootstrap script for the monitoring stack
# Works on Linux and macOS. Run: bash setup.sh
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; RESET='\033[0m'

info()  { echo -e "${CYAN}[INFO]${RESET}  $*"; }
ok()    { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error() { echo -e "${RED}[ERROR]${RESET} $*"; exit 1; }

echo ""
echo -e "${CYAN}╔══════════════════════════════════════╗${RESET}"
echo -e "${CYAN}║   System Monitoring Stack — Setup    ║${RESET}"
echo -e "${CYAN}╚══════════════════════════════════════╝${RESET}"
echo ""

# ---------------------------------------------------------------------------
# 1. Verify prerequisites
# ---------------------------------------------------------------------------
info "Checking prerequisites …"

command -v docker  &>/dev/null || error "Docker not found. Install Docker Desktop first."
command -v docker compose &>/dev/null 2>&1 || \
  docker compose version &>/dev/null 2>&1 || \
  error "Docker Compose not found. Install Docker Compose v2."

ok "Docker $(docker --version | awk '{print $3}' | tr -d ',')"
ok "Docker Compose $(docker compose version --short)"

# ---------------------------------------------------------------------------
# 2. Create .env if it doesn't exist
# ---------------------------------------------------------------------------
info "Checking environment file …"

if [[ ! -f .env ]]; then
    cp .env.example .env
    warn ".env created from .env.example"
    warn ">>> EDIT .env then re-run this script or run: make start <<<"
    echo ""
    echo "  Required values in .env:"
    echo "    GMAIL_USER            — your Gmail address"
    echo "    GMAIL_APP_PASSWORD    — Gmail App Password (not your normal password)"
    echo "    ALERT_RECEIVER_EMAIL  — email that receives alerts"
    echo "    GRAFANA_ADMIN_PASSWORD — secure Grafana admin password"
    echo ""
    read -rp "Press Enter after editing .env, or Ctrl-C to abort …"
fi

# Validate required vars are not still placeholders
source .env
[[ "${GMAIL_USER:-}" == "YOUR_EMAIL@gmail.com" ]]     && error "Set GMAIL_USER in .env"
[[ "${GMAIL_APP_PASSWORD:-}" == "YOUR_APP_PASSWORD" ]] && error "Set GMAIL_APP_PASSWORD in .env"
[[ "${ALERT_RECEIVER_EMAIL:-}" == "YOUR_EMAIL@gmail.com" ]] && error "Set ALERT_RECEIVER_EMAIL in .env"

ok ".env looks good"

# ---------------------------------------------------------------------------
# 3. Create directory structure
# ---------------------------------------------------------------------------
info "Creating directory structure …"

mkdir -p prometheus \
         alertmanager \
         process-exporter \
         grafana/provisioning/datasources \
         grafana/provisioning/dashboards \
         grafana/dashboards \
         scripts

ok "Directory structure ready"

# ---------------------------------------------------------------------------
# 4. Pull Docker images (reduces startup time)
# ---------------------------------------------------------------------------
info "Pulling Docker images (this may take a few minutes on first run) …"
docker compose pull
ok "Images pulled"

# ---------------------------------------------------------------------------
# 5. Start the stack
# ---------------------------------------------------------------------------
info "Starting the monitoring stack …"
docker compose up -d --remove-orphans
ok "Stack started"

# ---------------------------------------------------------------------------
# 6. Wait for health checks
# ---------------------------------------------------------------------------
info "Waiting for services to become healthy …"

wait_for_health() {
    local url="$1"
    local name="$2"
    local retries=30

    for ((i=1; i<=retries; i++)); do
        if curl -sf "$url" -o /dev/null 2>/dev/null; then
            ok "$name is healthy"
            return 0
        fi
        sleep 2
    done
    warn "$name did not become healthy in time — check: docker compose logs $name"
}

wait_for_health "http://localhost:9090/-/healthy"  "Prometheus"
wait_for_health "http://localhost:9093/-/healthy"  "Alertmanager"
wait_for_health "http://localhost:9100/metrics"    "Node Exporter"
wait_for_health "http://localhost:9256/metrics"    "Process Exporter"
wait_for_health "http://localhost:3000/api/health" "Grafana"

# ---------------------------------------------------------------------------
# 7. Print summary
# ---------------------------------------------------------------------------
echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════════╗${RESET}"
echo -e "${GREEN}║              ✅  Stack is running!                   ║${RESET}"
echo -e "${GREEN}╠══════════════════════════════════════════════════════╣${RESET}"
echo -e "${GREEN}║${RESET}  Grafana       → http://localhost:3000               ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    Login: admin / ${GRAFANA_ADMIN_PASSWORD}           ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}  Prometheus    → http://localhost:9090               ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}  Alertmanager  → http://localhost:9093               ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}  Node Exporter → http://localhost:9100/metrics       ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}  Process Exp.  → http://localhost:9256/metrics       ${GREEN}║${RESET}"
echo -e "${GREEN}╠══════════════════════════════════════════════════════╣${RESET}"
echo -e "${GREEN}║${RESET}  Useful commands:                                    ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    make logs          — follow all service logs       ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    make status        — container status              ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    make test-alert    — trigger CPU stress test       ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    make verify-email  — send a test alert             ${GREEN}║${RESET}"
echo -e "${GREEN}║${RESET}    make stop          — stop the stack                ${GREEN}║${RESET}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════╝${RESET}"
echo ""
