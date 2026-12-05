# Installed Windows upgrade gate

This test uses the production launcher, patched Chromium, original Swift updater and native Velopack integration. It runs a browser component with an isolated localhost fixture in place of the full app UI. It requires a patched Chromium build compatible with the checked-out Swift bridge, Python 3, Swift and MSVC for Windows, and the pinned Velopack CLI and native library.

From Windows, build the two disposable releases in a short, existing scratch path.

```powershell
./windows/Tests/InstalledUpgrade/build.ps1 -EngineDirectory $engine -ScratchDirectory $scratch `
    -DotnetExecutable $dotnet -VelopackAssembly $vpk -VelopackArchive $velopackArchive
```

The build prints a new `CraDisposableRelease-*` directory. Pass that directory as `$runRoot` and use a new separate evidence directory. Run with the signed-in primary desktop available and with authorization to create and remove a temporary standard local account. The desktop task needs elevation to provision and clean up the account. The installer and browser run as the standard account.

```powershell
./windows/Tests/InstalledUpgrade/run.ps1 -RunRoot $runRoot -ReceiptDirectory $evidence
```

The runner validates HTTPS with a disposable loopback CA in the account's own root store, checks the signed full update, and observes the original automatic restart. Both versions exercise live DOM and compositor pixels, history, renderer tokens and clean shutdown. The replacement must observe the original profile and updater restart state. The runner keeps receipts and removes the temporary account, profile, test CA, processes and run directory.
