# AirPodsSettings 0.1.0 (experimental, never compiled or device-tested)

## Get the .deb
1. Create a new GitHub repository.
2. Upload the CONTENTS of this folder, including the hidden `.github` folder
   (on a Mac press Cmd+Shift+. in Finder to see it).
3. Open the Actions tab, wait for "Build deb", download AirPodsSettings-deb and unzip it.

## Install
Move the .deb to the iPhone, open it with Sileo, install, then close and reopen Settings.

## Disable / uninstall / recover
- Disable: Settings > AirPodsSettings switch off, then reopen Settings.
- Uninstall: Sileo > Installed > AirPodsSettings > Remove.
- If Settings crashes: remove it in Sileo. It only loads into Settings, so SpringBoard is unaffected.

## Compatibility
| Item | Status |
|---|---|
| iOS 15.0-15.x, Dopamine rootless, arm64/arm64e | Targeted, untested |
| Row above Airplane Mode, appear/disappear | Implemented, untested |
| Name, icon, connection status | Implemented, untested |
| Battery | Implemented; per-bud and case values may not be available to Settings |
| Noise Control (Off/ANC/Transparency) | Experimental; mode numbers and write access unverified |
| Ear detection | Read-only |
| AirPods Pro 3 model name | Not shown: PodsGrant may translate the product ID |
| Adaptive selection, Live Translation, animations, renaming | Not implemented |

Only the first connected AirPods set is shown. No networking, analytics or daemons.

## Test results
None on device. See the chat for the static checks that were run.
