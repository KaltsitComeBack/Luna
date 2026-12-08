#!/bin/bash
# Capture a process's CPU, physical footprint and RSS with macOS top.
# The first reading is excluded because it has no preceding interval.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 || ! $1 =~ ^[0-9]+$ || ${1:-0} == 0 || ! ${3:-8} =~ ^[1-9][0-9]*$ ]]; then
    echo "Usage: $0 PID OUTPUT.top [SECONDS]" >&2
    exit 2
fi
pid="$1"
output="$2"
seconds="${3:-8}"
mkdir -p "$(dirname "$output")"
/usr/bin/top -l "$((seconds + 1))" -s 1 -pid "$pid" -stats pid,cpu,mem,rsize,time > "$output"
/usr/bin/awk -v pid="$pid" '
    $1 == pid {
        if (++rows == 1) next
        cpu += $2
        footprint = $3
        resident = $4
    }
    END {
        if (rows < 2) exit 1
        printf "%d samples, mean CPU %.2f%%, final footprint %s, final RSS %s\n",
               rows - 1, cpu / (rows - 1), footprint, resident
    }
' "$output"
