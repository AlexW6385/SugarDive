#!/bin/bash
# Builds SugarDive and starts it with a complete log of what it sees and decides, in ~/Library/Logs/SugarDive/history.log.
# The log holds the text on screen, so keep private windows out of the way.
set -eu
cd "$(dirname "$0")/.."
umask 077
mkdir -p Runs
Scripts/package 2>&1 | tee Runs/trace-build.log
[[ ${PIPESTATUS[0]} -eq 0 ]] || { echo 'FAILED to build, see Runs/trace-build.log'; exit 1; }
app="$PWD/SugarDive.app"
pkill -f "^$app/Contents/MacOS/SugarDive" || true
sleep 1
log="$HOME/Library/Logs/SugarDive/history.log"
open -n "$app" --args --trace
echo "STARTED $log" | tee -a Runs/trace-build.log
echo 'You can close this window.'
