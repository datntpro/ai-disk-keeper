# Battery and Maintenance (T68)

## Battery (free, read-only)
`SystemMonitor/BatteryHealth.swift` reads the `AppleSmartBattery` registry entry through IOKit (no subprocess, no root, no writes; the serial number is never read). Shown as a card on Storage and one line in the menu bar popover; a Mac without a battery shows nothing. "Maximum capacity" is `NominalChargeCapacity / DesignCapacity` (Apple silicon, what System Settings shows), else the raw full-charge value over the design capacity. Cached for 5 minutes, no polling.

## Maintenance (`ProFeature.maintenanceActions`)
`Maintenance/MaintenanceAction.swift` is the whole command path (about 100 lines):

| Action | Runs as administrator |
|---|---|
| Flush DNS cache | `/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder` |
| Rebuild Spotlight index | `/usr/bin/mdutil -E /` |

- A closed two-case enum: no initializer from text, no associated values, no argument of any kind. There is no user-controlled argv and nothing is interpolated.
- The only process ever started is `/usr/bin/osascript -e 'do shell script "<fixed command>" with administrator privileges'`, so macOS shows its own password prompt. No privileged helper, no `SMAppService`/`SMJobBless`, no stored credentials.
- UI: Run… → confirm sheet (shows the exact command) → prompt. "Copy command" puts `sudo /bin/sh -c '<command>'` on the pasteboard instead.
- Audit: `kind: "maintenance"` lines in `audit.jsonl`: an `intent` line is written *before* the prompt (if it cannot be written, nothing runs), then a `result` line (`succeeded`, `cancelled`, `failed`, `timedOut`) sharing a `flowID`. History ignores them for now.

Tests pin it: `MaintenanceActionTests` (allowlist is exactly two strings; argv is exactly `["-e", <fixed script>]`; a source scan bans interpolation, `Process(`, shells and helper APIs in the `Maintenance` folder), `MaintenanceRunnerTests` (fake runner, audit order, cancel, audit failure blocks the run), `MaintenanceModelTests` (nothing runs before the confirm button; Copy runs nothing).

Lab: `scripts/qa/T68.sh` (VM only).
