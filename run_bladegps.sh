#!/usr/bin/env bash
# ============================================================
#  BladeGNSS launcher - reads bladegps.conf and runs bladeGPS
#  Works on Linux and on Windows (Git Bash).
#  Usage:   ./run_bladegps.sh            (default config)
#           ./run_bladegps.sh my.conf    (custom config)
#           ./run_bladegps.sh --dry-run  (print command, do not run)
# ============================================================
set -euo pipefail

cd "$(dirname "$0")"

DRY=0
CONF="bladegps.conf"
for a in "$@"; do
    if [ "$a" = "--dry-run" ]; then DRY=1; else CONF="$a"; fi
done

if [ ! -f "$CONF" ]; then
    echo "ERROR: config not found: $CONF" >&2
    exit 1
fi

# --- defaults ---
LAT=""; LON=""; HEIGHT="100"
EPHEMERIS=""; START_TIME=""
TX_GAIN="45"; DURATION="3600"; INTERACTIVE="0"
FREQUENCY="1575420000"; SAMPLERATE="2600000"; BANDWIDTH="2500000"

# --- load config ---
# shellcheck disable=SC1090
source "./$CONF"

# --- validation ---
[ -n "$LAT" ] && [ -n "$LON" ] || { echo "ERROR: LAT/LON not set in $CONF" >&2; exit 1; }
[ -n "$EPHEMERIS" ] || { echo "ERROR: EPHEMERIS not set in $CONF" >&2; exit 1; }
[ -f "$EPHEMERIS" ] || { echo "ERROR: ephemeris file not found: $EPHEMERIS" >&2; exit 1; }

# --- pick the binary (Linux: bladegps, Windows: bladegps.exe; root or SRC/) ---
if   [ -x "./bladegps" ];         then BIN="./bladegps"
elif [ -f "./bladegps.exe" ];     then BIN="./bladegps.exe"
elif [ -x "./SRC/bladegps" ];     then BIN="./SRC/bladegps"
elif [ -f "./SRC/bladegps.exe" ]; then BIN="./SRC/bladegps.exe"
else echo "ERROR: bladegps binary not found. Build it first (make / gcc)." >&2; exit 1; fi

# --- assemble arguments ---
ARGS=( -e "$EPHEMERIS" -l "${LAT},${LON},${HEIGHT}" -a "$TX_GAIN" )
ARGS+=( -f "$FREQUENCY" -s "$SAMPLERATE" -b "$BANDWIDTH" )
[ -n "$START_TIME" ] && ARGS+=( -t "$START_TIME" )
if [ "$INTERACTIVE" = "1" ]; then
    ARGS+=( -i )
else
    ARGS+=( -d "$DURATION" )
fi

echo "=============================================="
echo " Binary    : $BIN"
echo " Location  : ${LAT}, ${LON}, ${HEIGHT} m"
echo " Ephemeris : $EPHEMERIS"
echo " Start     : ${START_TIME:-<first in file>}"
echo " Frequency : ${FREQUENCY} Hz"
echo " Samplerate: ${SAMPLERATE} sps"
echo " Bandwidth : ${BANDWIDTH} Hz"
echo " TX gain   : ${TX_GAIN} dB"
echo " Mode      : $( [ "$INTERACTIVE" = "1" ] && echo 'interactive (N/S/E/W)' || echo "static, ${DURATION}s" )"
echo " Stop      : Ctrl+C  or  'q' key"
echo "=============================================="

if [ "$DRY" = "1" ]; then
    echo "DRY RUN, command:"
    echo "$BIN ${ARGS[*]}"
    exit 0
fi

exec "$BIN" "${ARGS[@]}"
