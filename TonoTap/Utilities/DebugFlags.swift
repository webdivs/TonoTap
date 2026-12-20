import AppKit

#if DEBUG
    /// Debug-build switches for visual checks of the window (never in release).
    /// TONOTAP_DEBUG_READONLY=1 skips the Keychain and blocks settings writes, so an
    /// unsigned dev build never prompts and never changes the owner's data.
    enum DebugFlags {
        private static var env: [String: String] { ProcessInfo.processInfo.environment }
        static var readOnly: Bool { env["TONOTAP_DEBUG_READONLY"] == "1" }
        /// TONOTAP_DEBUG_NO_KEYCHAIN=1 only skips the Keychain (for `swift test`:
        /// tests that build a real AppState would otherwise wait on a Keychain prompt).
        static var noKeychain: Bool { readOnly || AppPaths.isRunningTests || env["TONOTAP_DEBUG_NO_KEYCHAIN"] == "1" }
        /// TONOTAP_DEBUG_KEEP_LAST_RECORDING=1 keeps the latest recording as
        /// `last_recording.wav` in the support folder. Off by default.
        static var keepLastRecording: Bool { env["TONOTAP_DEBUG_KEEP_LAST_RECORDING"] == "1" }
        static var lang: String? { env["TONOTAP_DEBUG_LANG"] }
        static var tab: String? { env["TONOTAP_DEBUG_TAB"] }
        static var window: String? { env["TONOTAP_DEBUG_WINDOW"] }
        /// TONOTAP_DEBUG_PROVIDER=azure-openai opens Providers on that provider.
        static var provider: String? { env["TONOTAP_DEBUG_PROVIDER"] }
        /// TONOTAP_DEBUG_SETTINGS=/path/settings.json loads that file instead of the
        /// real one (only with READONLY, so it is never written back).
        static var settingsPath: String? { readOnly ? env["TONOTAP_DEBUG_SETTINGS"] : nil }
        /// TONOTAP_DEBUG_THEME=dark|light forces the app appearance.
        static var theme: String? { env["TONOTAP_DEBUG_THEME"] }
        /// When set, the main window draws itself into this PNG and the app quits.
        static var snapshotPath: String? { env["TONOTAP_DEBUG_SNAPSHOT"] }

        /// Renders the window (frame view, so the window buttons are included)
        /// without Screen Recording permission, then quits.
        @MainActor
        static func snapshotAndQuit(_ window: NSWindow, to path: String) {
            guard let view = window.contentView?.superview ?? window.contentView,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = rep.representation(using: .png, properties: [:])
            do { try data?.write(to: URL(fileURLWithPath: path)) } catch { exit(3) }
            exit(0)
        }
    }
#endif
