# =============================================================================
# Makefile — System Monitoring Stack
# Targets wrap common Docker Compose and maintenance operations
# =============================================================================

# Shell to use
SHELL := /bin/bash

# Compose project name (also prefixes container names)
PROJECT := monitoring

# .env file that must exist before most targets
ENV_FILE := .env

# Colours for output
RED    := \033[0;31m
GREEN  := \033[0;32m
YELLOW := \033[1;33m
CYAN   := \033[0;36m
RESET  := \033[0m

.PHONY: help setup start stop restart status logs clean hard-clean \
        test-alert test-alert-stop verify-email reload-prometheus \
        open-grafana open-prometheus open-alertmanager

# ---------------------------------------------------------------------------
help: ## Show this help message
	@echo ""
	@echo "  $(CYAN)System Monitoring Stack$(RESET)"
	@echo ""
	@awk 'BEGIN {FS = ":.*##"; printf "  %-28s %s\n", "Target", "Description\n  " \
	} /^[a-zA-Z_-]+:.*?##/ { printf "  $(GREEN)%-28s$(RESET) %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@echo ""

# ---------------------------------------------------------------------------
setup: ## First-time setup: copy .env.example → .env and validate
	@if [ ! -f $(ENV_FILE) ]; then \
	  cp .env.example $(ENV_FILE); \
	  echo "$(YELLOW)✔ Created $(ENV_FILE) from .env.example$(RESET)"; \
	  echo "$(RED)  ⚠  Edit $(ENV_FILE) with your Gmail credentials before running 'make start'$(RESET)"; \
	else \
	  echo "$(GREEN)✔ $(ENV_FILE) already exists$(RESET)"; \
	fi
	@mkdir -p prometheus alertmanager process-exporter grafana/provisioning/datasources \
	  grafana/provisioning/dashboards grafana/dashboards scripts

# ---------------------------------------------------------------------------
start: check-env ## Start all monitoring services
	@echo "$(CYAN)▶ Starting monitoring stack …$(RESET)"
	docker compose --project-name $(PROJECT) up -d --remove-orphans
	@echo ""
	@echo "$(GREEN)✔ Stack is up:$(RESET)"
	@echo "   Grafana       → http://localhost:3000   (admin / see .env)"
	@echo "   Prometheus    → http://localhost:9090"
	@echo "   Alertmanager  → http://localhost:9093"
	@echo "   Node Exporter → http://localhost:9100/metrics"
	@echo "   Process Exp.  → http://localhost:9256/metrics"

# ---------------------------------------------------------------------------
stop: ## Stop all monitoring services (data preserved)
	@echo "$(YELLOW)■ Stopping monitoring stack …$(RESET)"
	docker compose --project-name $(PROJECT) stop

# ---------------------------------------------------------------------------
restart: ## Restart all monitoring services
	@echo "$(YELLOW)↺ Restarting monitoring stack …$(RESET)"
	docker compose --project-name $(PROJECT) restart

# ---------------------------------------------------------------------------
status: ## Show running container status
	docker compose --project-name $(PROJECT) ps

# ---------------------------------------------------------------------------
logs: ## Follow logs for all services (Ctrl-C to exit)
	docker compose --project-name $(PROJECT) logs -f

# ---------------------------------------------------------------------------
reload-prometheus: ## Hot-reload Prometheus configuration without restart
	@echo "$(CYAN)↺ Reloading Prometheus config …$(RESET)"
	curl -s -X POST http://localhost:9090/-/reload && echo "$(GREEN)✔ Reloaded$(RESET)"

# ---------------------------------------------------------------------------
test-alert: ## Simulate high CPU to trigger HighCPUUsage alert (300s)
	@echo "$(YELLOW)🔥 Starting CPU stress test (300 s) …$(RESET)"
	@echo "   Monitor: http://localhost:9090/alerts"
	@echo "   Email alert will arrive ~2 minutes into the test."
	python3 scripts/simulate_high_cpu.py --duration 300

# ---------------------------------------------------------------------------
verify-email: ## Send a test alert directly via Alertmanager API
	@echo "$(CYAN)📧 Sending test alert to Alertmanager …$(RESET)"
	curl -s -X POST http://localhost:9093/api/v2/alerts \
	  -H 'Content-Type: application/json' \
	  -d '[{"labels":{"alertname":"TestAlert","severity":"warning","instance":"test-instance","category":"test"},"annotations":{"summary":"Manual test alert","description":"This is a test alert fired via make verify-email."}}]'
	@echo ""
	@echo "$(GREEN)✔ Alert sent. Check your inbox in ~30 seconds.$(RESET)"

# ---------------------------------------------------------------------------
clean: ## Stop and remove containers (volumes preserved)
	@echo "$(RED)▼ Removing containers …$(RESET)"
	docker compose --project-name $(PROJECT) down

# ---------------------------------------------------------------------------
hard-clean: ## Remove containers AND all persistent volumes (data loss!)
	@echo "$(RED)▼ Removing containers and volumes …$(RESET)"
	docker compose --project-name $(PROJECT) down -v --remove-orphans

# ---------------------------------------------------------------------------
open-grafana: ## Open Grafana in the default browser
	@command -v xdg-open &>/dev/null && xdg-open http://localhost:3000 || \
	 command -v open      &>/dev/null && open      http://localhost:3000 || \
	 echo "Open http://localhost:3000 in your browser"

open-prometheus: ## Open Prometheus in the default browser
	@command -v xdg-open &>/dev/null && xdg-open http://localhost:9090 || \
	 command -v open      &>/dev/null && open      http://localhost:9090 || \
	 echo "Open http://localhost:9090 in your browser"

open-alertmanager: ## Open Alertmanager in the default browser
	@command -v xdg-open &>/dev/null && xdg-open http://localhost:9093 || \
	 command -v open      &>/dev/null && open      http://localhost:9093 || \
	 echo "Open http://localhost:9093 in your browser"

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------
check-env:
	@if [ ! -f $(ENV_FILE) ]; then \
	  echo "$(RED)✘ $(ENV_FILE) not found. Run 'make setup' first.$(RESET)"; \
	  exit 1; \
	fi
