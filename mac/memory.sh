#!/bin/bash
set -eu
# WebKit helpers have launchd as parent. Match the app's resource coalition.
app=$(pgrep -x Betterspot | head -1)
if [[ -z "$app" ]]; then echo 'Open Betterspot first.' >&2; exit 1; fi
coalition() {
  launchctl print "pid/$1" 2>/dev/null | awk '/resource coalition =/{getline; print $3; exit}'
}
group=$(coalition "$app")
[[ -n "$group" ]] || exit 1
targets=(-p "$app")
for pid in $(ps -axo pid=,comm= | awk '/\/com.apple.WebKit\.[A-Za-z0-9.]+$/{print $1}'); do
  if [[ "$(coalition "$pid")" == "$group" ]]; then targets+=(-p "$pid"); fi
done
footprint --noCategories -f bytes "${targets[@]}" | awk '
  /64-bit.*Footprint:/ {print}
  /phys_footprint:/ {total += $2}
  END {if (!total) exit 1; printf "Summed physical footprint %.1f MiB\n", total/1048576}'
