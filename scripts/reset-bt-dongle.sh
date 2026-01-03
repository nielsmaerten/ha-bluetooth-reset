#!/usr/bin/env bash
set -euo pipefail

# Match the Bluetooth dongle by USB identifiers
VID="0a12"
PID="0001"
PRODUCT="CSR8510 A10"

candidates=()
for d in /sys/bus/usb/devices/*; do
  [[ -f "$d/idVendor" && -f "$d/idProduct" ]] || continue
  [[ "$(cat "$d/idVendor")" == "$VID" ]] || continue
  [[ "$(cat "$d/idProduct")" == "$PID" ]] || continue
  if [[ -n "$PRODUCT" ]]; then
    prod="$(cat "$d/product" 2>/dev/null || true)"
    [[ "$prod" == "$PRODUCT" ]] || continue
  fi
  candidates+=("$d")
done

if (( ${#candidates[@]} == 0 )); then
  echo "Bluetooth dongle not found (VID:PID ${VID}:${PID}, PRODUCT: ${PRODUCT})" >&2
  exit 1
fi

if (( ${#candidates[@]} > 1 )); then
  echo "Multiple matching Bluetooth dongles found: ${candidates[*]}" >&2
  exit 1
fi

DEV="$(basename "${candidates[0]}")"

# Simulate unplug/replug by deauthorizing then authorizing
echo 0 > "/sys/bus/usb/devices/${DEV}/authorized"
sleep 2
echo 1 > "/sys/bus/usb/devices/${DEV}/authorized"
