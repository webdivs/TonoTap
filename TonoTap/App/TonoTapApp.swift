import AppKit
import SwiftUI

extension Notification.Name {
    static let appReadyToShowPermissions = Notification.Name("appReadyToShowPermissions")
    static let appShouldOpenMainWindow = Notification.Name("appShouldOpenMainWindow")
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Become a regular foreground app with a Dock icon. This is required so
        // the window can become key and receive keyboard events (the hotkey
        // recorder relies on a local NSEvent monitor, which only fires when the
        // app is active). We set it in code, not just via Info.plist's absent
        // LSUIElement, so it also works when running via `swift run`, where the
        // Info.plist is not applied at all.
        NSApp.setActivationPolicy(.regular)
        #if DEBUG
            if let theme = DebugFlags.theme {
                NSApp.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
            }
        #endif
        NSApp.activate(ignoringOtherApps: true)

        // Wait for SwiftUI Window scenes to be registered before trying to open them.
        // The 0.4s delay is a heuristic; the 1.2s retry covers slow launches
        // (openWindow on an already-open singleton window just focuses it).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotificationCenter.default.post(name: .appReadyToShowPermissions, object: nil)
            NotificationCenter.default.post(name: .appShouldOpenMainWindow, object: nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if !NSApp.windows.contains(where: { $0.identifier?.rawValue == "settings" && $0.isVisible }) {
                NotificationCenter.default.post(name: .appShouldOpenMainWindow, object: nil)
            }
        }
    }

    /// Clicking the Dock icon when all windows are closed re-opens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NotificationCenter.default.post(name: .appShouldOpenMainWindow, object: nil)
        }
        return true
    }

    /// Prevent the app from quitting when the main window (Settings) is closed.
    /// The menu bar extra keeps the app alive, and users can reopen the window via menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}

// MARK: - App

@main
struct TonoTapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(appState: appState)
        } label: {
            MenuBarIconView(appState: appState)
        }
        .menuBarExtraStyle(.menu)

        /// Main window: singleton, openWindow(id:) focuses existing window instead of spawning a copy.
        /// Closing this window does NOT quit the app (see AppDelegate.applicationShouldTerminateAfterLastWindowClosed).
        Window("TonoTap", id: "settings") {
            SettingsView(appState: appState)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 720)
        .defaultPosition(.center)
        .windowResizability(.contentSize)

        Window("Permissions", id: "permissions") {
            PermissionsView(appState: appState)
                .frame(minWidth: 520, minHeight: 420)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

// MARK: - Menu bar icon + launch handler

/// Shows the menu bar icon and opens the Permissions and Settings windows once the app is fully launched.
private struct MenuBarIconView: View {
    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow

    /// Template symbol that follows the dictation state (menu bar icons are monochrome).
    private var statusSymbol: String {
        switch appState.pipelineState {
        case .recording: return "record.circle"
        case .processing: return "waveform"
        case .error: return "exclamationmark.triangle"
        case .idle: return appState.isLocalModelLoading ? "arrow.down.circle" : "mic.fill"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: statusSymbol)
                .accessibilityHidden(true)
            Text(appState.settings.activeLanguageDisplay)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .accessibilityLabel("TonoTap \(appState.settings.activeLanguageDisplay)")
        .onReceive(NotificationCenter.default.publisher(for: .appReadyToShowPermissions)) { _ in
            if appState.showPermissions {
                openWindow(id: "permissions")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appShouldOpenMainWindow)) { _ in
            openWindow(id: "settings")
            // Bring the app forward and make the window key so it isn't buried
            // behind other apps and can receive keyboard focus immediately.
            // Matched by scene identifier, not title: titles get localized.
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "settings" }) {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        }
    }
}
