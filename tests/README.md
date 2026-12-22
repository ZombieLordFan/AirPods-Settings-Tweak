# Tests
WSL: `bash tests/run.sh` (static checks, Theos build, package listing).
GitHub: Actions > Tests (adds behaviour tests in the iOS Simulator).

| Test | Proves | Does not prove |
|---|---|---|
| Static checks | Defaults are off, ID list and filter are as intended | Any runtime behaviour |
| Product ID / unknown device | The matching code, on fake devices | What your AirPods or PodsGrant report |
| Row insert, remove, tap, missing specifier | The logic in Tweak.x, on a fake Settings list | That Apple's real controller behaves like the fake |
| Noise control defaults | No write happens on refresh | Real noise mode behaviour |
| Report and Copy | Text and clipboard logic, fake window and pasteboard | That the alert appears in real Settings |

Not covered: iOS 15.6 runtime (the Simulator is newer), Dopamine/ElleKit injection, arm64e,
connect/disconnect notifications, private framework entitlements, battery from BatteryCenter.
The harness overrides the iOS version check and skips loading private frameworks.
