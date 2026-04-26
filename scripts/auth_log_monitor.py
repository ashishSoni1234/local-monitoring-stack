#!/usr/bin/env python3
"""
auth_log_monitor.py
====================
Parses /var/log/auth.log (Linux) to detect brute-force SSH login attempts.

Detection logic:
  - Groups failed login attempts by source IP address within a sliding 60-second window
  - If any IP exceeds THRESHOLD failed attempts in that window → fires an alert

Usage:
  sudo python3 auth_log_monitor.py                  # monitor live (watch mode)
  sudo python3 auth_log_monitor.py --file /path/to/auth.log   # custom log file
  sudo python3 auth_log_monitor.py --once            # parse once and exit

Environment:
  ALERT_THRESHOLD  — number of failures before alerting  (default: 5)
  ALERT_WEBHOOK    — optional HTTP webhook URL to POST alerts to
  LOG_FILE         — path to auth log                   (default: /var/log/auth.log)

Note: On macOS the auth log is at /var/log/system.log
      On Windows this script is for informational purposes only;
      Windows event logs require a different approach.
"""

import re
import sys
import time
import argparse
import logging
import signal
import os
from collections import defaultdict
from datetime import datetime, timedelta
from typing import Optional

try:
    import requests
    REQUESTS_AVAILABLE = True
except ImportError:
    REQUESTS_AVAILABLE = False

# ---------------------------------------------------------------------------
# Configuration (can be overridden via environment variables)
# ---------------------------------------------------------------------------
DEFAULT_LOG_FILE = os.environ.get("LOG_FILE", "/var/log/auth.log")
ALERT_THRESHOLD  = int(os.environ.get("ALERT_THRESHOLD", "5"))
WINDOW_SECONDS   = 60          # sliding window width in seconds
SLEEP_INTERVAL   = 5           # seconds between tail polls in watch mode
ALERT_WEBHOOK    = os.environ.get("ALERT_WEBHOOK", "")

# ---------------------------------------------------------------------------
# Regex patterns
# ---------------------------------------------------------------------------
# Matches lines like:
#   Apr 26 10:05:23 hostname sshd[1234]: Failed password for root from 1.2.3.4 port 54321 ssh2
FAILED_LOGIN_RE = re.compile(
    r"(\w{3}\s+\d+\s[\d:]+)"           # timestamp: "Apr 26 10:05:23"
    r"\s+\S+"                           # hostname
    r"\s+sshd\[\d+\]:"                  # sshd[pid]:
    r"\s+Failed\s+(?:password|publickey)"  # failure type
    r".*?from\s+([\d.a-fA-F:]+)"        # source IP (supports IPv4 + IPv6)
)

# ---------------------------------------------------------------------------
# Logging setup
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
logger = logging.getLogger("auth_monitor")


# ---------------------------------------------------------------------------
# Alert functions
# ---------------------------------------------------------------------------
def fire_alert(ip: str, count: int, recent_times: list) -> None:
    """Print alert to console and optionally POST to a webhook."""
    message = (
        f"🚨 BRUTE-FORCE ALERT: IP {ip} made {count} failed SSH login "
        f"attempts in the last {WINDOW_SECONDS}s "
        f"(threshold: {ALERT_THRESHOLD}). "
        f"Last attempt: {recent_times[-1]}"
    )
    logger.warning(message)
    print(f"\n{'='*70}")
    print(message)
    print(f"{'='*70}\n")

    # Optional webhook notification (e.g. ntfy.sh, Slack, custom endpoint)
    if ALERT_WEBHOOK and REQUESTS_AVAILABLE:
        try:
            resp = requests.post(
                ALERT_WEBHOOK,
                json={
                    "alert": "BruteForceAttempt",
                    "ip": ip,
                    "count": count,
                    "threshold": ALERT_THRESHOLD,
                    "window_seconds": WINDOW_SECONDS,
                    "last_attempt": str(recent_times[-1]),
                },
                timeout=5,
            )
            logger.info(f"Webhook response: HTTP {resp.status_code}")
        except Exception as exc:
            logger.error(f"Webhook delivery failed: {exc}")


# ---------------------------------------------------------------------------
# Core parser
# ---------------------------------------------------------------------------
class AuthLogMonitor:
    """
    Watches an auth.log file for failed SSH logins and fires alerts
    when a single source IP exceeds ALERT_THRESHOLD failures within
    WINDOW_SECONDS.
    """

    def __init__(self, log_file: str):
        self.log_file = log_file
        # ip → list of datetime objects for each failure
        self.failures: dict[str, list[datetime]] = defaultdict(list)
        # IPs we have already alerted about in the current window (avoids spam)
        self.alerted_ips: set[str] = set()

    def _parse_timestamp(self, raw: str) -> Optional[datetime]:
        """Convert 'Apr 26 10:05:23' into a datetime (year = current year)."""
        try:
            now = datetime.now()
            dt = datetime.strptime(f"{now.year} {raw.strip()}", "%Y %b %d %H:%M:%S")
            # Handle year roll-over (e.g. log from Dec parsed in Jan)
            if dt > now + timedelta(days=1):
                dt = dt.replace(year=now.year - 1)
            return dt
        except ValueError:
            return None

    def _prune_old_failures(self, cutoff: datetime) -> None:
        """Remove failure timestamps older than the sliding window."""
        for ip in list(self.failures.keys()):
            self.failures[ip] = [t for t in self.failures[ip] if t >= cutoff]
            if not self.failures[ip]:
                del self.failures[ip]
                self.alerted_ips.discard(ip)

    def process_line(self, line: str) -> None:
        """Process a single log line and update failure tracking."""
        match = FAILED_LOGIN_RE.search(line)
        if not match:
            return

        raw_ts, ip = match.group(1), match.group(2)
        ts = self._parse_timestamp(raw_ts) or datetime.now()

        logger.debug(f"Failed login from {ip} at {ts}")
        self.failures[ip].append(ts)

        # Prune old records
        cutoff = datetime.now() - timedelta(seconds=WINDOW_SECONDS)
        self._prune_old_failures(cutoff)

        # Check threshold
        count = len(self.failures.get(ip, []))
        if count >= ALERT_THRESHOLD and ip not in self.alerted_ips:
            self.alerted_ips.add(ip)
            fire_alert(ip, count, self.failures[ip])

    def parse_file_once(self) -> dict:
        """Parse the entire log file once and return a summary."""
        logger.info(f"Parsing {self.log_file} …")
        stats = {"lines": 0, "failures": 0, "alerts": 0, "ips": set()}

        try:
            with open(self.log_file, "r", errors="replace") as fh:
                for line in fh:
                    stats["lines"] += 1
                    if FAILED_LOGIN_RE.search(line):
                        stats["failures"] += 1
                    self.process_line(line)

            stats["ips"] = set(self.failures.keys())
            stats["alerts"] = len(self.alerted_ips)
        except PermissionError:
            logger.error(f"Permission denied: {self.log_file}. Try running with sudo.")
            sys.exit(1)
        except FileNotFoundError:
            logger.error(f"Log file not found: {self.log_file}")
            sys.exit(1)

        logger.info(
            f"Done. Lines={stats['lines']}, Failures={stats['failures']}, "
            f"Alerts fired={stats['alerts']}, Unique IPs={len(stats['ips'])}"
        )
        return stats

    def watch(self) -> None:
        """Tail the log file continuously, processing new lines as they appear."""
        logger.info(f"Watching {self.log_file} (Ctrl-C to stop) …")
        try:
            with open(self.log_file, "r", errors="replace") as fh:
                # Start at end of file (only watch new events)
                fh.seek(0, 2)
                while True:
                    line = fh.readline()
                    if line:
                        self.process_line(line)
                    else:
                        time.sleep(SLEEP_INTERVAL)
        except PermissionError:
            logger.error(f"Permission denied: {self.log_file}. Try running with sudo.")
            sys.exit(1)
        except FileNotFoundError:
            logger.error(f"Log file not found: {self.log_file}")
            sys.exit(1)
        except KeyboardInterrupt:
            logger.info("Monitoring stopped by user.")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main() -> None:
    parser = argparse.ArgumentParser(
        description="Detect failed SSH login attempts in auth.log",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--file", "-f",
        default=DEFAULT_LOG_FILE,
        help="Path to the auth log file",
    )
    parser.add_argument(
        "--once",
        action="store_true",
        help="Parse the file once then exit (default: watch mode)",
    )
    parser.add_argument(
        "--threshold", "-t",
        type=int,
        default=ALERT_THRESHOLD,
        help="Number of failures per IP within the window to trigger an alert",
    )
    parser.add_argument(
        "--window", "-w",
        type=int,
        default=WINDOW_SECONDS,
        help="Sliding window in seconds",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Enable debug logging",
    )
    args = parser.parse_args()

    if args.verbose:
        logging.getLogger().setLevel(logging.DEBUG)

    # Allow CLI overrides of module-level constants
    global ALERT_THRESHOLD, WINDOW_SECONDS
    ALERT_THRESHOLD = args.threshold
    WINDOW_SECONDS = args.window

    monitor = AuthLogMonitor(log_file=args.file)

    # Graceful shutdown on SIGTERM (e.g. from Docker)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    if args.once:
        summary = monitor.parse_file_once()
        sys.exit(0 if summary["alerts"] == 0 else 1)
    else:
        monitor.watch()


if __name__ == "__main__":
    main()
