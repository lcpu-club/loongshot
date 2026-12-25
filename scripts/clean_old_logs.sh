#!/usr/bin/env bash
# Iterate over first-level subdirectories of the current directory:
#   if a subdirectory holds more than 10 *.log files in its own level,
#   delete those whose mtime is older than 3 months (approximated as 90 days),
#   oldest first, always keeping at least 10 *.log files in that directory.
# Dry-run by default; pass --delete to actually remove files.

set -uo pipefail

DRY_RUN=1
case "${1:-}" in
    "")            ;;
    --delete)      DRY_RUN=0 ;;
    -h|--help)     echo "Usage: $0 [--delete]"; exit 0 ;;
    *)             echo "Unknown argument: $1" >&2; echo "Usage: $0 [--delete]" >&2; exit 1 ;;
esac

TOTAL_DELETED=0

shopt -s nullglob
for dir in */; do
    dir="${dir%/}"
    [[ -d "$dir" ]] || continue

    count=$(find "$dir" -maxdepth 1 -type f -name '*.log' -printf '.' | wc -c)
    if (( count <= 10 )); then
        continue
    fi

    # Never leave fewer than 10 .log files behind.
    budget=$(( count - 10 ))
    deleted=0

    while IFS= read -r -d '' entry; do
        if (( deleted >= budget )); then
            echo "[keep] $dir: keeping at least 10 .log files, remaining old ones left alone"
            break
        fi
        f="${entry#* }"
        if (( DRY_RUN )); then
            echo "[dry-run] would delete: $f"
            (( deleted++ ))
        elif rm -- "$f"; then
            echo "[deleted] $f"
            (( deleted++ ))
        fi
    done < <(find "$dir" -maxdepth 1 -type f -name '*.log' -mtime +90 -printf '%T@ %p\0' | sort -z -n)

    if (( deleted == 0 )); then
        echo "[skip] $dir: $count .log files, none older than 3 months"
    else
        echo "[process] $dir: $count .log files, $deleted old file(s) removed"
    fi
    TOTAL_DELETED=$(( TOTAL_DELETED + deleted ))
done

if (( DRY_RUN )); then
    echo "Dry-run finished, $TOTAL_DELETED file(s) matched. Re-run with --delete to remove them."
else
    echo "Done, $TOTAL_DELETED file(s) deleted."
fi
