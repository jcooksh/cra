import AppKit
import CraCEF
#if os(Windows)
import Sparkle
#endif

func runCraApplication(arguments: [String] = CommandLine.arguments, launchURLs: [URL] = []) {
    #if os(macOS)
    if arguments.dropFirst().first == ChromiumFilterLists.origin { ChromiumFilterLists.watch() }
    #endif
    // Chromium's DevTools pipe (extension buttons' popups) can only use descriptors 3 and 4: hold them before AppKit
    // or anything else opens a file, and let go just before Chromium starts (#752).
    let pipeDescriptorsAtLaunch = DevToolsPipeDescriptors.reserve()

    // A staged update run once before it is installed, so macOS has checked the new bundle by the
    // time the user starts it (UpdatePrewarm). Nothing else of Cra runs.
    if ProcessInfo.processInfo.environment[UpdatePrewarm.environmentKey] == "1" { exit(0) }

    if arguments.count == 3, arguments[1] == "--mcp" {
        MCPConnection.bridge(path: arguments[2])
    }

    MainActor.assumeIsolated {
        #if os(Windows)
        SPUWindowsLifecycle.initialize(allowsUpdates: !arguments.contains("--disable-software-updater")) {
            NSApp.terminate(nil)
        }
        #endif
        // Start-up phases count from here, before AppDelegate decodes the data folder's files.
        Perf.launch()
        // Order matters: the CefAppProtocol NSApplication must exist before Chromium
        // initializes, and Chromium must be initialized before any browser is made.
        let app = CraApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        if !launchURLs.isEmpty {
            // Queue before bootstrap so the original launch-mode decision sees the links.
            delegate.application(app, open: launchURLs)
        }
        Perf.phase("storeLoaded")

        #if os(macOS)
        // The newest copy of Cra runs: an older install opens a newer one, and an older
        // Cra holding the profile quits rather than receiving this launch (NewestCopy).
        NewestCopy.openNewerInstalledCopy()
        NewestCopy.replaceOlderRunningCopy()
        #endif

        // The icon picked in Settings, before the Dock first shows the running app.
        AppIconManager.shared.applyAtLaunch()

        #if os(Windows)
        let profileMaintenance = WindowsProfileMaintenance(profile: AppPaths.chromiumCache)
        let profileIsFree = profileMaintenance != nil
        let perfSessionOwner = profileIsFree // Windows session reports are scoped to this data folder.
        let useMockKeychain = false // Chromium owns the Windows profile's OS encryption.
        #else
        // Passwords and cookies staged by the import go into the profile while no
        // Chromium has it open: before initializing, and only when no other Cra runs.
        // The run loop has not started, so the list can still hold a Cra that just quit.
        let me = ProcessInfo.processInfo.processIdentifier
        // No other Cra runs at all: Cra's Keychain item and the performance recorder are the Mac's, not a folder's.
        let noOtherCra = !NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains(where: { $0.processIdentifier != me && kill($0.processIdentifier, 0) == 0 })
        // No other Cra has this data folder open (Chromium's profile lock in it): another Cra with a folder of its own,
        // such as a test copy while the installed Cra runs, leaves it to this one (DataFolderOwner, #299).
        let lockTarget = try? FileManager.default.destinationOfSymbolicLink(atPath: AppPaths.chromiumCache.appendingPathComponent("SingletonLock").path)
        var hostBytes = [CChar](repeating: 0, count: 256)
        let host = gethostname(&hostBytes, hostBytes.count) == 0 ? String(cString: hostBytes) : ""
        let profileIsFree = DataFolderOwner.isFree(lockTarget: lockTarget, host: host, me: me) { kill($0, 0) == 0 }
        let perfSessionOwner = profileIsFree && noOtherCra
        #endif
        CraLog.startSession(owner: profileIsFree)
        #if os(macOS)
        // Cookies and passwords move from the mock keychain to Cra's Keychain item first,
        // staged imports included, so everything below writes with the key Chromium reads.
        SafeStorage.prepare(profileIsFree: profileIsFree && noOtherCra)
        let useMockKeychain = !SafeStorage.usesKeychain
        #endif
        if profileIsFree {
            #if os(macOS)
            let profile = AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
            if CredentialImport.hasPending { CredentialImport.applyPending(root: AppPaths.chromiumCache) }
            CredentialImport.repairImportedCookies(profileDir: profile)
            // WebKit's data for a deleted profile goes with its Chromium folder (PageEngines).
            ProfileCleanup.removed = { name in MainActor.assumeIsolated { WebKitStores.removeProfile(folderName: name) } }
            #endif
            ProfileCleanup.run()
        }

        // Claude in Chrome pauses while only some profiles are open to agents (Discussion #1183).
        NativeMessagingHosts.setProfileAccess(MCPServer.shared.profileAccess)
        #if os(Windows)
        if profileIsFree { NativeMessagingHosts.link(into: AppPaths.chromiumCache) }
        #else
        NativeMessagingHosts.link(into: AppPaths.chromiumCache)
        #endif

        let extensions = ExtensionStore.loadList(profileIsFree: profileIsFree)
        #if os(macOS)
        var paths = extensions.paths
        var scopes = extensions.profiles
        if profileIsFree && EngineFramework.isChromiumEngine {
            do {
                paths.append(try ChromiumFilterLists.install())
                scopes = scopes.map { $0 + ",*" }
            } catch { CraLog.note("network filter setup failed: " + error.localizedDescription) }
        }
        #else
        // Enable the bundled filter only after validating the hosted browser
        // startup, per-profile acknowledgement and fallback together.
        let paths = extensions.paths
        let scopes = extensions.profiles
        profileMaintenance?.finish()
        #endif
        CraCEFRuntime.setExtensionPaths(paths, profiles: scopes)
        if let p = extensions.profiles { CraLog.note("extension profiles: \(p)") }

        // Chromium's language follows macOS as in Chrome and Arc: it picks the voice for speech
        // without a lang (#167), Chromium's own pages and dialogs, and pages' default date format.
        let locale = ChromiumLocale.pick(available: EngineFramework.localizations,
                                         preferredLanguages: Locale.preferredLanguages)
        CraLog.note("chromium locale: \(locale ?? "en-US (default)") for \(Locale.preferredLanguages.prefix(3).joined(separator: ","))")
        let useChromeStyle = ProcessInfo.processInfo.environment["CRA_CHROME_STYLE"] == "1"
        // Freed last, right before the pipe is made (in initialize on CEF, as runMessageLoop starts on the engine).
        let freed = DevToolsPipeDescriptors.release()
        CraLog.note(DevToolsPipeDescriptors.logLine(found: pipeDescriptorsAtLaunch, freed: freed))
        let started = CraCEFRuntime.initialize(withCachePath: AppPaths.chromiumCache.path,
                                               userAgentProduct: "",
                                               logPath: AppPaths.log.path,
                                               locale: locale,
                                               useChromeStyle: useChromeStyle,
                                               useMockKeychain: useMockKeychain)
        // Chromium didn't start: another Cra is running and got our command line (just activate it), or it failed.
        @MainActor func didNotStart() -> Never {
            if CraCEFRuntime.anotherInstanceWasNotified() {
                #if os(macOS)
                NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "dk.kildahl.cra")
                    .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
                    .activate()
                #endif
                exit(0)
            }
            let alert = AppDialog(title: "Cra could not start Chromium",
                                  message: "Chromium failed to initialize. See \(AppPaths.log.path).")
            alert.runModal()
            exit(1)
        }
        if !started { didNotStart() }

        // Once Chromium is up: at once with CEF, inside runMessageLoop with Chrome's framework.
        var ready = false
        CraCEFRuntime.whenReady {
            ready = true
            #if os(macOS)
            ChromiumFilterLists.finishStartupProfileInstall()
            ChromiumBluetoothCache.install()
            #endif
            #if os(macOS)
            ChromiumDockTile.install()
            #endif
            ChromiumHistorySwipe.install()
            #if os(Windows)
            guard ChromiumQuitCancel.install({ delegate.quitWasCancelled(byBrowser: $0) }) else {
                CraLog.note("quit: Chromium hosted quit bridge could not be installed")
                CraLog.flush()
                didNotStart()
            }
            #else
            ChromiumQuitCancel.install { delegate.quitWasCancelled() }
            #endif

            // Only now: the "another Cra is running" and failed-start exits above leave no session marker.
            Perf.phase("chromiumStarted")
            let info = Bundle.main.infoDictionary
            PerfRecorder.configure(owner: perfSessionOwner,
                                   recording: PerfSessionRules.recording(setting: delegate.store.settings.perfRecording,
                                                                         environment: ProcessInfo.processInfo.environment),
                                   config: .init(folder: AppPaths.file("Perf"), chromiumFolder: AppPaths.chromiumCache),
                                   craVersion: "\(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "?"))",
                                   chromiumVersion: CraCEFRuntime.chromiumVersion(), onboarding: delegate.needsOnboarding)

            // Belt and braces: Chromium's run loop drives NSApplication and should call
            // applicationDidFinishLaunching, but bootstrapping is idempotent either way.
            DispatchQueue.main.async { delegate.bootstrapIfNeeded() }
            HitchMonitor.startIfRequested()
        }
        // Chromium features for this macOS (ChromiumStartFeatures): no occlusion checker on 27 (#848), macOS's share
        // picker from 15 (#1194).
        #if os(macOS)
        let productVersion: String = {
            var size = 0
            guard sysctlbyname("kern.osproductversion", nil, &size, nil, 0) == 0, size > 0 else { return "" }
            var bytes = [CChar](repeating: 0, count: size)
            guard sysctlbyname("kern.osproductversion", &bytes, &size, nil, 0) == 0 else { return "" }
            return String(cString: bytes)
        }()
        let macOS = ChromiumStartFeatures.macOSMajor(environment: ProcessInfo.processInfo.environment,
                                                     actual: ChromiumStartFeatures.major(productVersion: productVersion)
                                                         ?? ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        CraCEFRuntime.setEnabledFeatures(ChromiumStartFeatures.all(macOSMajor: macOS))
        #endif
        CraCEFRuntime.runMessageLoop()
        if !ready { didNotStart() }
        PerfRecorder.quit()
        // A log that ends without this line ended in a crash or a forced quit.
        CraLog.note("Cra quits")
        CraLog.flush()
        delegate.applicationWillShutdown()
        CraCEFRuntime.shutdown()
        #if os(Windows)
        SPUWindowsLifecycle.applyApprovedUpdateBeforeTermination(relaunchIfInstalling: delegate.hasManualRelaunch)
        if !SPUWindowsLifecycle.hasQueuedInstaller { delegate.finishManualRelaunch() }
        #endif
    }
}

#if !os(Windows)
runCraApplication()
#endif
