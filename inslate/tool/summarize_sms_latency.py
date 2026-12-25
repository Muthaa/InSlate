"""Summarize SMS_LATENCY screen_updated lines from logcat or import.log.

Usage: python tool/summarize_sms_latency.py captured-log.txt
Same-session monotonic and background/resume wall-clock samples stay separate.
"""
import json
import math
import re
import sys
from pathlib import Path


def summarize(text):
    samples = {}
    for line in text.splitlines():
        if "SMS_LATENCY" not in line or "stage=screen_updated" not in line:
            continue
        fields = dict(re.findall(r"([a-z_]+)=([^\s]+)", line))
        try:
            sample = {"trace": fields["trace"], "screen": fields["screen"], "clock": fields["clock"]}
            for name in ("event_to_save", "save_to_screen", "event_to_screen"):
                sample[name + "_ms"] = int(fields[name + "_us"]) / 1000
        except (KeyError, ValueError):
            continue
        if any(value < 0 for name, value in sample.items() if name.endswith("_ms")):
            continue  # Wall-clock adjustments are not latency samples.
        samples[sample["trace"]] = sample
    groups = {}
    for clock in sorted({s["clock"] for s in samples.values()}):
        rows = [s for s in samples.values() if s["clock"] == clock]
        stats = {"count": len(rows)}
        for name in ("event_to_save_ms", "save_to_screen_ms", "event_to_screen_ms"):
            values = sorted(r[name] for r in rows)
            stats[name] = {"p50": values[math.ceil(len(values) * 0.5) - 1],
                           "p95": values[math.ceil(len(values) * 0.95) - 1]}
        groups[clock] = stats
    return {"groups": groups, "samples": list(samples.values()),
            "note": "Dart callback to refreshed visible frame. Resume samples include time away from the app; these are not carrier delivery timings."}


if __name__ == "__main__":
    text = Path(sys.argv[1]).read_text(encoding="utf-8-sig") if len(sys.argv) > 1 else sys.stdin.read()
    print(json.dumps(summarize(text), indent=2))
