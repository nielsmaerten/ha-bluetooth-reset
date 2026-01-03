# Home Assistant Bluetooth Dongle Reset Automation

My Home Assistant runs inside Docker and uses a USB Bluetooth dongle. But sometimes Bluetooth gets stuck in a *degraded/passive scanning state* and only recovers after a full power-cycle of the dongle. This repo contains a solution I came up with: 

Give Home Assistant a way to request a full power-cycle of the USB Bluetooth dongle from the host, using a shared signal file and a host-side checker script.

## Initial issue
Home Assistant’s Bluetooth stack occasionally gets stuck in a degraded/passive scanning state. When this happens, scans degrade or fail until the Bluetooth dongle is power-cycled.

## Solution (high level)
Create a reliable, low-touch recovery pipeline:
- Home Assistant detects degraded Bluetooth messages in logs.
- HA writes a timestamp “signal” file to a shared path.
- The Proxmox host checks for fresh signals and power-cycles the USB Bluetooth dongle.
- HA keeps re-signaling while the issue persists, clears the signal after recovery, and alerts if it persists too long.

## Pipeline review
Signal flow:
1) HA detects degraded Bluetooth logs.
2) HA writes timestamp to `/run/ha-signals/bluetooth-reset`.
3) Host timer runs the checker every minute.
4) Checker validates timestamp freshness and cooldown.
5) Host power-cycles the USB Bluetooth dongle.
6) HA keeps re-signaling until logs stop, then clears the signal.
7) If degraded > 30 minutes, HA sends ntfy alert.

## What was built (with some help from Codex 5.2)

### 1) Signal path and mounts
We standardized on a runtime signal path:
- **Host signal directory:** `/run/ha-signals` (tmpfs)
- **LXC 111 bind mount:** `/run/ha-signals` → `/run/ha-signals`
- **HA container mount (Docker):** `/run/ha-signals` → `/run/ha-signals`

Host tmpfiles rule ensures the directory exists on boot:
- `/etc/tmpfiles.d/ha-signals.conf`
  - `d /run/ha-signals 0755 root root -`

### 2) Home Assistant configuration
Shell commands write/clear/touch the signal file in `/run/ha-signals`:
- `configs/shell_command.yaml`
  - `bt_signal_request_reset: date +%s > /run/ha-signals/bluetooth-reset`
  - `bt_signal_clear_reset: rm -f /run/ha-signals/bluetooth-reset`
  - `bt_signal_touch_reset: date +%s > /run/ha-signals/bluetooth-reset`

Helpers created:
- `input_boolean.bt_issue_active`
- `input_boolean.bt_alarm_sent`
- `input_datetime.bt_issue_start`
- `input_datetime.bt_last_problem`
- `input_datetime.bt_last_signal`

Automations:
1) **Detect degraded mode and request host reset**
2) **Keepalive reset request while degraded**
3) **Clear reset signal after recovery**
4) **Alarm if degraded > 30 minutes**

Automation YAML is included in `automations/bluetooth-health-monitor.yaml`.

### 3) Host-side reset pipeline (Proxmox)
Scripts:
- `scripts/reset-bt-dongle.sh`
  - Resolves dongle by USB identifiers (VID/PID + product)
  - Deauthorizes then reauthorizes the USB device

- `scripts/ha-signal-bluetooth-reset-check.sh`
  - Watches `/run/ha-signals/bluetooth-reset`
  - Only acts if timestamp is fresh (<= 5 min)
  - Cooldown 55s to avoid double taps
  - Uses lock + last-run files in `/run`
  - Logs with `ha-bt-reset` tag

Systemd:
- `systemd/ha-signal-bluetooth-reset.service`
- `systemd/ha-signal-bluetooth-reset.timer`

### 4) End-to-end tests
- Manual host test by writing `/run/ha-signals/bluetooth-reset` and starting the service.
- HA test using `shell_command.bt_signal_request_reset`.
- Both confirmed by host log entries from `ha-bt-reset`.

## Installation snippet (Home Assistant)

Add this to your `shell_command.yaml` (or merge into `configuration.yaml`):

```yaml
shell_command:
  bt_signal_request_reset: "date +%s > /run/ha-signals/bluetooth-reset"
  bt_signal_clear_reset: "rm -f /run/ha-signals/bluetooth-reset"
  bt_signal_touch_reset: "date +%s > /run/ha-signals/bluetooth-reset"
```

Restart Home Assistant after adding these.

## Improvements / remaining issues

Potential improvements:
- Add a dedicated “Test Bluetooth Reset” HA script/button (templated notify + signal write) for future diagnostics.
- Add more robust detection triggers if HA log messages change.
- Add optional metrics (e.g., count resets) for reporting/alerting.

Known remaining constraints:
- HA still doesn’t expose a stable “active scanning restored” entity, so recovery is inferred by lack of log warnings.
- `/run/ha-signals` is tmpfs; a reboot clears signals (desired in this case).
- The reset script requires the dongle to be uniquely identifiable by VID/PID/product; if multiple identical dongles are present, add a serial match.

## Files and locations
Host:
- `/usr/local/sbin/reset-bt-dongle.sh`
- `/usr/local/sbin/ha-signal-bluetooth-reset-check.sh`
- `/etc/systemd/system/ha-signal-bluetooth-reset.service`
- `/etc/systemd/system/ha-signal-bluetooth-reset.timer`
- `/etc/tmpfiles.d/ha-signals.conf`

LXC:
- `/opt/stacks/home-assistant/compose.yaml`
  - Mount: `/run/ha-signals:/run/ha-signals`

HA config:
- `/root/home-assistant/home-assistant/configs/shell_command.yaml`
- Automations + helpers stored in HA storage
