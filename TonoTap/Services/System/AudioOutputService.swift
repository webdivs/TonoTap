import CoreAudio
import os.log

@MainActor
final class AudioOutputService {
    private static let logger = Logger(subsystem: "com.webdivs.TonoTap", category: "AudioOutputService")

    /// Called on successful mute/restore so the activity log can show feedback.
    var onLog: ((String, LogEntry.Level) -> Void)?

    /// Non-nil only when `mute()` successfully applied a mute: used to gate `restore()`.
    private var savedMuteState: UInt32? = nil

    /// Saves the current mute state and mutes the default output device.
    /// Does nothing if the device doesn't support muting.
    func mute() {
        guard let deviceID = getDefaultOutputDevice() else {
            Self.logger.warning("Could not get default output device for muting")
            return
        }

        guard deviceSupportsMute(deviceID) else {
            Self.logger.info("Output device does not support mute: skipping")
            return
        }

        guard let currentState = getMuteState(deviceID) else { return }

        // Already muted: nothing to do, and nothing to restore
        if currentState == 1 {
            Self.logger.info("System audio already muted: skipping")
            return
        }

        setMuteState(deviceID, isMuted: true)
        savedMuteState = currentState
        Self.logger.info("System audio muted for recording")
        onLog?("System audio muted while recording.", .info)
    }

    /// Restores the device to the state saved during `mute()`.
    /// Safe to call even if `mute()` was never called or did nothing.
    func restore() {
        guard let previous = savedMuteState else { return }  // mute() was never applied
        savedMuteState = nil

        guard let deviceID = getDefaultOutputDevice() else {
            Self.logger.warning("Could not get default output device for restore")
            return
        }

        let wasMuted = previous == 1
        setMuteState(deviceID, isMuted: wasMuted)
        Self.logger.info("System audio restored to previous state: \(wasMuted ? "muted" : "unmuted")")
        onLog?("System audio restored.", .info)
    }

    // MARK: - Private Helpers

    private func deviceSupportsMute(_ deviceID: AudioDeviceID) -> Bool {
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectHasProperty(deviceID, &muteAddr)
    }

    private func getDefaultOutputDevice() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &size,
            &deviceID
        )

        guard status == noErr else {
            Self.logger.error("Failed to get default output device: \(status)")
            return nil
        }

        return deviceID
    }

    private func getMuteState(_ deviceID: AudioDeviceID) -> UInt32? {
        var muteValue: UInt32 = 0
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<UInt32>.size)

        let status = AudioObjectGetPropertyData(
            deviceID,
            &muteAddr,
            0,
            nil,
            &size,
            &muteValue
        )

        guard status == noErr else {
            Self.logger.error("Failed to get mute state: \(status)")
            return nil
        }

        return muteValue
    }

    private func setMuteState(_ deviceID: AudioDeviceID, isMuted: Bool) {
        var muteValue: UInt32 = isMuted ? 1 : 0
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectSetPropertyData(
            deviceID,
            &muteAddr,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &muteValue
        )

        guard status == noErr else {
            Self.logger.error("Failed to set mute state: \(status)")
            return
        }
    }
}
