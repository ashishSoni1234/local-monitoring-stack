#!/usr/bin/env python3
"""
simulate_high_cpu.py
====================
Burns CPU on N worker threads to trigger the HighCPUUsage Prometheus alert.

Usage:
  python3 simulate_high_cpu.py              # default: all cores, 5 minutes
  python3 simulate_high_cpu.py --cores 4 --duration 120
"""

import argparse
import multiprocessing
import signal
import sys
import time


def burn_cpu(stop_event):
    """Infinite tight loop — consumes 100% of one CPU core."""
    while not stop_event.is_set():
        # Pointless computation to keep the CPU busy
        _ = sum(i * i for i in range(10_000))


def main():
    parser = argparse.ArgumentParser(
        description="Simulate high CPU load to test Prometheus alerting",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument(
        "--cores", "-c",
        type=int,
        default=multiprocessing.cpu_count(),
        help="Number of CPU cores to saturate",
    )
    parser.add_argument(
        "--duration", "-d",
        type=int,
        default=300,
        help="Duration in seconds to run the load test",
    )
    args = parser.parse_args()

    print(f"🔥 Burning CPU on {args.cores} core(s) for {args.duration}s …")
    print("   Press Ctrl-C to stop early.\n")

    stop_event = multiprocessing.Event()
    workers = [
        multiprocessing.Process(target=burn_cpu, args=(stop_event,), daemon=True)
        for _ in range(args.cores)
    ]

    def shutdown(*_):
        print("\n⏹  Stopping CPU burn …")
        stop_event.set()
        for w in workers:
            w.join(timeout=2)
        sys.exit(0)

    signal.signal(signal.SIGINT, shutdown)
    signal.signal(signal.SIGTERM, shutdown)

    for w in workers:
        w.start()

    # Count down
    for remaining in range(args.duration, 0, -5):
        print(f"   {remaining}s remaining …", end="\r", flush=True)
        time.sleep(5)

    shutdown()


if __name__ == "__main__":
    main()
