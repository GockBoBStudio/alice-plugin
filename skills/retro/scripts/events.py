"""events.py <clone> [--start YYYY-MM-DD] [--end YYYY-MM-DD] [--project name]...
Both dates are inclusive and in UTC. Stdout gets one JSON record per incident. Stderr gets skipped paths and counts. Argument errors exit 2.
"""
import argparse
from collections import Counter
from datetime import date
import json
from pathlib import Path
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("clone", type=Path)
    parser.add_argument("--start", type=date.fromisoformat, default=date.min)
    parser.add_argument("--end", type=date.fromisoformat, default=date.max)
    parser.add_argument("--project", action="append")
    args = parser.parse_args()
    if args.start > args.end or not (args.clone / "events").is_dir():
        parser.error("Check the date range and the events/ directory")
    counts = {key: Counter() for key in ("kind", "category", "stage", "executor", "project", "resolution")}
    for path in sorted(args.clone.glob("events/*/*/*.md")):
        if path.is_symlink():
            continue
        try:
            # Read only ap-report YAML headers with one JSON value per line.
            start, header, _ = path.read_text().split("---\n", 2)
            if start:
                raise ValueError
            row = dict()
            for line in header.splitlines():
                key, value = line.split(": ", 1)
                row[key] = json.loads(value)
            day = date.fromisoformat(row["ts"][:10])
            if not args.start <= day <= args.end:
                continue
            if args.project and row.get("project") not in args.project:
                continue
        except (ValueError, TypeError, KeyError, OSError):
            print("Skipped", path, file=sys.stderr)
            continue
        for key, counter in counts.items():
            counter[str(row.get(key) or "(unknown)")] += 1
        row["file"] = str(path.relative_to(args.clone))
        print(json.dumps(row, ensure_ascii=False))
    print(json.dumps(counts, ensure_ascii=False, indent=2), file=sys.stderr)


if __name__ == "__main__":
    main()
