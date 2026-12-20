import CoreAudio
import Foundation

/// Microphone choice (General → Recording and the menu bar Microphone menu).
extension AppState {
    func refreshInputDevices() {
        inputDevices = AudioInputDevices.all()
        defaultInputDeviceID = AudioInputDevices.defaultInputID()
    }

    /// nil selects System Default. Applies from the next recording.
    func selectInputDevice(_ device: AudioInputDevice?) {
        settings.inputDeviceUID = device?.uid ?? ""
        settings.inputDeviceName = device?.name ?? ""
        saveSettings()
        appendLog("Microphone: \(device?.name ?? "System Default")", level: .info)
    }

    /// Name of the device macOS records from by default, for "System Default (…)".
    var defaultInputDeviceName: String? {
        inputDevices.first { $0.id == defaultInputDeviceID }?.name
    }

    /// The saved device when it is not connected (shown disabled, "Not connected").
    var disconnectedInputDeviceName: String? {
        guard case .missing = AudioInputDevices.resolve(savedUID: settings.inputDeviceUID, available: inputDevices)
        else { return nil }
        return settings.inputDeviceName.isEmpty ? settings.inputDeviceUID : settings.inputDeviceName
    }
}
