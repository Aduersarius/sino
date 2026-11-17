# Plan 014: Fix fan helper rejecting Sino's own `.app` bundle path and surface helper errors

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, leave `plans/README.md` to your reviewer.
>
> **Drift check (run first)**: `git diff --stat 440025b..HEAD -- Sources/smcwrite.c Sources/SMC.h Sources/SinoApp.swift Sources/Settings.swift`
> Expected: empty diff. On mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW (relaxes `SecCodeCopyPath` only to `ALLOWED_APP_DIR`, while `proc_pidpath`, `SecCodeCheckValidity`, `ALLOWED_BUNDLE_ID`, and `peer_signer_matches_self` still enforce the exact signed `/Applications/Sino.app` binary)
- **Depends on**: none
- **Category**: bug
- **Planned at**: commit `440025b`, 2026-11-17

## Why this matters

Even after the user enters their admin password and installs `sino-smcwrite` v2, fan control still fails
and keeps re-prompting for admin privileges. Reason: for a bundled macOS `.app`, `SecCodeCopyPath(guest, ...)`
returns the bundle root `/Applications/Sino.app` (`ALLOWED_APP_DIR`), whereas `Sources/smcwrite.c:261`
requires exact equality with `/Applications/Sino.app/Contents/MacOS/Sino` (`ALLOWED_EXE_PATH`). So `peer_ok`
rejects Sino itself every time, `sino_fan_ctl_open()` fails, and `setFanMode` keeps calling `FanCtl.install()`
with zero error message.

## Current state

- `Sources/smcwrite.c:30-31`: `ALLOWED_APP_DIR "/Applications/Sino.app"`, `ALLOWED_EXE_PATH "/Applications/Sino.app/Contents/MacOS/Sino"`.
- `Sources/smcwrite.c:228-233`: `proc_pidpath` + `realpath` already verifies the kernel executable path equals `ALLOWED_EXE_PATH`.
- `Sources/smcwrite.c:258-262`:
  ```c
            if (SecCodeCopyPath(guest, kSecCSDefaultFlags, &code_url) == errSecSuccess && code_url) {
                if (CFURLGetFileSystemRepresentation(code_url, true, (UInt8 *)code_path, sizeof(code_path))) {
                    char code_real[PATH_MAX];
                    if (realpath(code_path, code_real) && strcmp(code_real, ALLOWED_EXE_PATH) == 0) {
  ```
- `Sources/SMC.h:3`: `#define SINO_HELPER_VERSION 2`.
- `Sources/SinoApp.swift:53-56`: `@Published var fanMode`, `fanTargets`, `@Published var fanCtlBusy = false`.
- `Sources/SinoApp.swift:441-462` (`setFanMode`): runs `FanCtl.install() && sino_fan_ctl_open() == 0 && sino_fan_ctl_version() >= SINO_HELPER_VERSION`; when `ok` is false, clears `fanCtlBusy` silently without surfacing any error.
- `Sources/SinoApp.swift:3301-3346` (`fansSection`): shows `FANS` card (`curve` or `sparkline + fans`).
- `Sources/Settings.swift:1589-1609` (`fansPage`): shows `Control` picker + `fanModeCaption`.

## Commands you will need

| Purpose | Command | Expected |
|---|---|---|
| Helper compile check | `cc -Wall -Wextra -O2 -o /tmp/sino-smcwrite-014 Sources/smcwrite.c -isysroot "$(xcrun --show-sdk-path)" -target arm64-apple-macos14.0 -framework IOKit -framework CoreFoundation -framework Security -lbsm && rm -f /tmp/sino-smcwrite-014` | exit 0, zero warnings |
| Swift typecheck | `swiftc -typecheck -parse-as-library -module-name Sino -target arm64-apple-macos14.0 -sdk "$(xcrun --show-sdk-path)" -import-objc-header Sources/Bridging.h Sources/*.swift` | exit 0 |
| Tests | `./tests.sh` | exit 0 |

## Scope

**In scope**: `Sources/smcwrite.c` (line 261), `Sources/SMC.h` (line 3), `Sources/SinoApp.swift` (`fanCtlError` + `releaseFans` + `setFanMode` + `fansSection`), `Sources/Settings.swift` (`fansPage` error caption).

**Out of scope**: replacing `osascript` with `SMAppService`; changing `peer_signer_matches_self`; `Sources/SMC.c`.

## Git workflow

- Branch `advisor/014-fix-helper-bundle-path`; commit `fix(fans): accept Sino.app bundle path from SecCodeCopyPath and surface errors`. Do not push.

## Steps

### Step 1: Accept `ALLOWED_APP_DIR` in `peer_ok` and bump `SINO_HELPER_VERSION`
- In `Sources/smcwrite.c:261`, replace:
  `if (realpath(code_path, code_real) && strcmp(code_real, ALLOWED_EXE_PATH) == 0) {`
  with:
  ```c
                    /* SecCodeCopyPath returns the .app bundle root for app bundles; proc_pidpath already verified ALLOWED_EXE_PATH. */
                    if (realpath(code_path, code_real) &&
                        (strcmp(code_real, ALLOWED_APP_DIR) == 0 || strcmp(code_real, ALLOWED_EXE_PATH) == 0)) {
  ```
- In `Sources/SMC.h:3`, bump `#define SINO_HELPER_VERSION 2` to `#define SINO_HELPER_VERSION 3`.

**Verify**: Helper compile check (`-Wall -Wextra`) → exit 0, zero warnings; `rg -n "SINO_HELPER_VERSION" Sources/SMC.h` → `3`.

### Step 2: Surface helper failure in `App` and UI instead of failing silently
- In `Sources/SinoApp.swift`:
  - Add `@Published var fanCtlError: String? = nil` right after `fanCtlBusy`.
  - In `releaseFans(sync:)`: set `fanCtlError = nil`.
  - In `setFanMode(_:)`: set `fanCtlError = nil` at start; inside `DispatchQueue.main.async`, if `self.fanGen == gen`: if `ok`, call `self.armFans(mode)`; else set `self.fanCtlError = "Fan helper did not authorize or start."`.
  - In `fansSection` (`SinoApp.swift:3301`, inside the `Card("FANS", ...)` body before `if app.fanMode == .curve`):
    ```swift
                if let err = app.fanCtlError {
                    Text(err)
                        .font(Palette.tiny)
                        .foregroundStyle(.red)
                }
    ```
- In `Sources/Settings.swift` (`fansPage`, inside `section("Control")` right below `Text(fanModeCaption)`):
  ```swift
                    if let err = app.fanCtlError {
                        Text(err)
                            .font(Chrome.caption)
                            .foregroundStyle(.red)
                    }
  ```

**Verify**: Swift typecheck → exit 0; `./tests.sh` → exit 0; `rg -n "fanCtlError" Sources` → matches in `SinoApp.swift` and `Settings.swift`.

## Test plan

- Gates: `-Wall -Wextra` C helper build, Swift typecheck, `./tests.sh`.
- Live check (operator-approved `./build.sh`): toggle Manual/Curve once (upgrades to v3 helper), verify fans hold Manual/Curve and subsequent switches do not re-prompt.

## Done criteria

- [ ] Helper compile check exits 0 with zero warnings
- [ ] Swift typecheck and `./tests.sh` exit 0
- [ ] `git diff --stat` touches only the 4 in-scope files (+ `plans/README.md`)

## STOP conditions

- Any quoted line in `smcwrite.c`, `SMC.h`, `SinoApp.swift`, or `Settings.swift` has drifted.
