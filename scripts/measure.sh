#!/usr/bin/env bash
# Samples CPU and resident memory of one process once per second.
# Usage: scripts/measure.sh <pid> [seconds]
set -euo pipefail
pid=$1
secs=${2:-60}
sum=0; max_cpu=0; max_rss=0; n=0
for ((i = 0; i < secs; i++)); do
  read -r cpu rss < <(ps -o %cpu=,rss= -p "$pid")
  sum=$(echo "$sum + $cpu" | bc)
  if (( $(echo "$cpu > $max_cpu" | bc) )); then max_cpu=$cpu; fi
  if (( rss > max_rss )); then max_rss=$rss; fi
  n=$((n + 1))
  sleep 1
done
echo "samples=$n avg_cpu=$(echo "scale=1; $sum / $n" | bc)% max_cpu=${max_cpu}% max_rss_mb=$((max_rss / 1024))"
