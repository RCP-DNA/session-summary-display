#!/usr/bin/env python3
"""Read timeline entries for the shared session-summary command.

Timestamp precision is deliberately permissive. A date-only entry is placed at
local midnight for ordering; entries with equal instants keep their file order.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone, tzinfo
import os
from pathlib import Path
import re
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError


ENTRY = re.compile(
    r"^- \[(?P<date>20\d{2}-\d{2}-\d{2})"
    r"(?:[ T](?P<clock>\d{2}:\d{2}(?::\d{2})?))?"
    r"(?:\s*(?P<zone>UTC|JST|Z|[+-]\d{2}:?\d{2}))?\]"
    r"(?:\s|$)",
    re.IGNORECASE,
)


def local_timezone() -> tzinfo:
    zone_name = os.environ.get("TZ", "").lstrip(":")
    if zone_name:
        try:
            return ZoneInfo(zone_name)
        except (ZoneInfoNotFoundError, ValueError):
            pass
    try:
        with open("/etc/localtime", "rb") as zone_file:
            return ZoneInfo.from_file(zone_file)
    except (OSError, ValueError):
        return datetime.now().astimezone().tzinfo or timezone.utc


def parse_time(match: re.Match[str], local_zone: tzinfo) -> datetime | None:
    clock = match.group("clock") or "00:00:00"
    if len(clock) == 5:
        clock += ":00"
    zone_label = (match.group("zone") or "").upper()
    try:
        if zone_label in ("UTC", "Z"):
            zone = timezone.utc
        elif zone_label == "JST":
            zone = timezone(timedelta(hours=9))
        elif zone_label:
            compact = zone_label.replace(":", "")
            sign = 1 if compact[0] == "+" else -1
            zone = timezone(sign * timedelta(hours=int(compact[1:3]), minutes=int(compact[3:5])))
        else:
            zone = local_zone
        return datetime.fromisoformat(f"{match.group('date')}T{clock}").replace(tzinfo=zone)
    except ValueError:
        return None


def entries(text: str, local_zone: tzinfo) -> list[tuple[datetime, int, str]]:
    result: list[tuple[datetime, int, str]] = []
    current: list[str] = []
    current_time: datetime | None = None
    current_index = 0

    def flush() -> None:
        if current and current_time is not None:
            result.append((current_time, current_index, "\n".join(current)))

    for index, line in enumerate(text.splitlines()):
        match = ENTRY.match(line)
        if match:
            flush()
            current_time = parse_time(match, local_zone)
            current = [line] if current_time is not None else []
            current_index = index
        elif current and (line.startswith((" ", "\t")) or not line.strip()):
            current.append(line)
        else:
            flush()
            current = []
            current_time = None
    flush()
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("timeline", type=Path)
    parser.add_argument("mode", choices=("last5", "last10", "filter"))
    parser.add_argument("mark", nargs="?", default="")
    args = parser.parse_args()
    if not args.timeline.is_file():
        return

    local_zone = local_timezone()
    records = sorted(
        entries(args.timeline.read_text(encoding="utf-8", errors="replace"), local_zone),
        key=lambda item: (item[0].astimezone(timezone.utc), item[1]),
    )
    if args.mode == "filter":
        try:
            mark = datetime.fromisoformat(args.mark)
            if mark.tzinfo is None:
                mark = mark.replace(tzinfo=local_zone)
            records = [item for item in records if item[0] > mark]
        except ValueError:
            records = records[-10:]
    else:
        records = records[-(5 if args.mode == "last5" else 10):]
    for _, _, block in records:
        print(block.rstrip() + "\n")


if __name__ == "__main__":
    main()
