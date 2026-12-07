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

The runner validates HTTPS with a disposable loopback CA in the account's own root store, checks the signed full update, and observes the original automatic restart. Both versions exercise live DOM and compositor pixels, history, renderer tokens and clean shutdown. The replacement must restore the Chromium preference and updater restart state. The component also writes and reopens tabs, spaces, window selections and settings through the production CraCore models and JSON stores. It checks that the incognito window stays out of the saved profile. The runner keeps receipts and removes the temporary account, profile, test CA, processes and run directory.


## Full application acceptance

Pass `-FullProduct -BaselineSourceRoot $olderCheckout -BaselineEngineDirectory $olderEngine -SourceRoot $newerCheckout` to the build command. `-EngineDirectory` is the replacement engine. Each checkout builds the full Windows app using its own compatibility code and verified upstream source pin. The older pin must be an ancestor of the newer pin. Both apps use the same disposable signed feed, with package versions 0.0.101 and 0.0.102. The runner records the upstream commit and verifies the installed application DLL hash for each package.

Run the same foreground runner. It opens tabs, creates a space, and changes settings through Cra's existing command-file input and SidebarStore. The runner checks matching Space, tab, window, and selection identities on disk across the automatic installed update. On both versions it also switches away and back using Cra’s Next Tab and Previous Tab actions and reads each active Chromium document’s title. The replacement must show the restored selection, tab order, and sidebar side before those actions.
