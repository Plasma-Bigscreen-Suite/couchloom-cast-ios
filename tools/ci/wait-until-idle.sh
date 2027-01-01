#!/bin/bash
# Waits until this Mac has little to do, five minutes at most: the load of the last minute is below one
# for each processor.
set -euo pipefail
cores=$(sysctl -n hw.ncpu)
for ((second = 0; second < 300; second += 10)); do
  load=$(sysctl -n vm.loadavg | awk '{ print $2 }')
  if awk -v load="$load" -v cores="$cores" 'BEGIN { exit !(load < cores) }'; then break; fi
  if ((second % 60 == 0)); then echo "load $load after $second s"; fi
  sleep 10
done
echo "load $load on $cores processors after $second s"
