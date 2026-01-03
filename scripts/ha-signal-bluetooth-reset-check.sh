#!/usr/bin/env bash
set -euo pipefail

SIGNAL_DIR="/run/ha-signals"
SIGNAL_FILE="${SIGNAL_DIR}/bluetooth-reset"
MAX_AGE_SECONDS=300   # 5 minutes
COOLDOWN_SECONDS=55   # avoid double-taps (timer jitter)
LOCKFILE="/run/ha-bt-reset.lock"
LASTFILE="/run/ha-bt-reset.last"

exec 9>"${LOCKFILE}"
flock -n 9 || exit 0

if [[ ! -f "${SIGNAL_FILE}" ]]; then
  exit 0
fi

ts="$(tr -dc '0-9' < "${SIGNAL_FILE}" | head -c 20 || true)"
if [[ -z "${ts}" ]]; then
  logger -t ha-bt-reset "Signal file exists but timestamp is empty/invalid; ignoring"
  exit 0
fi

now="$(date +%s)"
age=$(( now - ts ))

if (( age < 0 )); then
  logger -t ha-bt-reset "Signal timestamp is in the future (${ts}); ignoring"
  exit 0
fi

if (( age > MAX_AGE_SECONDS )); then
  # Stale request; do nothing (prevents reboot loop if HA died)
  exit 0
fi

if [[ -f "${LASTFILE}" ]]; then
  last="$(cat "${LASTFILE}" 2>/dev/null || echo 0)"
  if [[ "${last}" =~ ^[0-9]+$ ]] && (( now - last < COOLDOWN_SECONDS )); then
    exit 0
  fi
fi

logger -t ha-bt-reset "Fresh reset request detected (age=${age}s). Resetting USB Bluetooth adapter."
/usr/local/sbin/reset-bt-dongle.sh
echo "${now}" > "${LASTFILE}"
