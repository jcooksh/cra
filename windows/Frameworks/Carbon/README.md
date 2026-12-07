# Windows keyboard compatibility

The Carbon adapter exposes the original `Carbon.HIToolbox` import to Swift.
The Windows build compiles the upstream keyboard services directly.

Keyboard lookup uses the foreground thread’s keyboard layout, or the current
thread layout when there is no foreground window. It converts Apple virtual key
positions to physical Windows scan codes and uses `ToUnicodeEx` without changing
the thread’s live keyboard state. Only registered `WM_HOTKEY` messages reach the
shortcut handler. The adapter maps Command to Ctrl, Option to Alt, Shift to Shift,
and Control to the Windows key. Windows may reject operating system or competing
application shortcuts. Changes to the active input layout notify the existing
Cra re-registration path on the UI thread.

Build the probe with `windows/build-carbon-probe.ps1`, pointing
`-FrameworkDirectory` at the AppKit module compiled by `windows/build.ps1`.
`-UpstreamSourceRoot` selects the release checkout used for the Swift inputs.
On the active Windows desktop the probe prompts for physical Ctrl+Alt+F9 and
checks layout lookup, `WM_HOTKEY` delivery and release. The optional
`--windows-input` mode submits the same keys through Windows `SendInput` for a
separate automated input check. Both accept `--result <path>`.
