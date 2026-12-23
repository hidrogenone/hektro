#!/bin/sh
# HidroVibeUITests/Fixtures/standin-agent.sh — a fake "claude" for UI tests: logs every line it
# receives to $HV_DATA_DIR/standin-<console id>.log and never exits on its own.
log="${HV_DATA_DIR:-/tmp}/standin-${HIDROVIBE_CONSOLE_ID:-unknown}.log"
printf 'stand-in ready\n'
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$log"
done
sleep 86400
