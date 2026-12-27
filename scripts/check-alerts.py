"""Read one management metrics snapshot on stdin. Exit 0 healthy, 1 alert, 2 invalid."""
import json
import os
import sys


def alerts(snapshot):
    thresholds = {
        "oldestDueLagSeconds": int(os.getenv("LAG_SECONDS", "60")),
        "callbackFailuresLast5m": int(os.getenv("FAILURES_5M", "1")),
        "exhausted": int(os.getenv("EXHAUSTED_COUNT", "1")),
    }
    for name, limit in thresholds.items():
        value = snapshot[name]
        if type(value) is not int or value < 0 or limit < 1:
            raise ValueError(name)
        if value >= limit:
            yield f"{name}={value} (threshold {limit})"


if __name__ == "__main__":
    try:
        triggered = list(alerts(json.load(sys.stdin)))
    except (ValueError, TypeError, KeyError):
        sys.exit(2)
    print("ALERT " + ", ".join(triggered) if triggered else "OK")
    sys.exit(int(bool(triggered)))
