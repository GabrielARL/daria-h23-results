# Current offline runners after the reviewed status repair

The original job.json and source_snapshot remain immutable evidence of queue 001. The registered amendment is repair-002/registration.json, also recorded in the S2 output's resume-002/registration.json. The active entry points below supersede the old launcher command without changing the scientific source, range, native budgets or handoff gates.

Run from C:\Users\Admin\Documents\Codex\2026-12-08\do-x20 using outputs/daria-windows/runtime/python/python.exe:

| Purpose | Script | Behavior |
| --- | --- | --- |
| Current S2 controller | work/h3_half_resume002_controller.py | Already launched; refuses another launch without explicit review. Preserves 4005 verified cases, validates eight workers and solves the remaining 1995. |
| Offline IRIS queue | work/iris_h3_handoff_v2.py | Already running. Waits for verified 6000-case S2 completion and stopped workers/free locks before tests, preflight and IRIS production. An exclusive lock prevents duplicates. |
| Safe status display | work/h3_status.py | Reads the latest authenticated status snapshot and closes file handles before printing. Safe to use while campaigns run. |

Avoid streaming live status.json with PowerShell Get-Content: a Windows reader that denies deletion can block the conventional status mirror. Progress is now persisted first in immutable status.json.journal snapshots, so a blocked mirror does not abort the numerical campaign. The status script and the repaired queue read those snapshots.

All runtime packages, canonical inputs and references are local. Internet is needed only to publish evidence. Keep the computer awake. The original queue's CANCEL file still cancels a waiting watcher, and the campaign output's STOP file requests a graceful pause after receiver execution starts. Failures are preserved and never automatically retried.
