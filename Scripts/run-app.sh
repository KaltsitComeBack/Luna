#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
bundle="$root/dist/LumaView.app"
executable="$bundle/Contents/MacOS/LumaView"

# Keep the current viewer open if the new build fails.
/bin/bash "$root/Scripts/build-app.sh"

# Match this checkout's app by executable path so other copies stay open.
processes="$(/bin/ps -axww -o pid= -o comm=)"
while read -r pid path; do
    [[ "$path" == "$executable" ]] || continue
    if kill -TERM "$pid" 2>/dev/null; then
        for attempt in {1..50}; do
            if ! kill -0 "$pid" 2>/dev/null; then break; fi
            /bin/sleep 0.1
        done
        if kill -0 "$pid" 2>/dev/null; then
            echo "LumaView did not exit. Close this checkout's viewer and run again." >&2
            exit 1
        fi
    fi
done <<< "$processes"

if (( $# )); then
    /usr/bin/open -n -a "$bundle" -- "$@"
else
    /usr/bin/open -n "$bundle"
fi
