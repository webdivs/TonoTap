import XCTest

@testable import TonoTap

final class MicrophoneSelectionTests: XCTestCase {
    private let devices = [
        AudioInputDevice(id: 41, uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
        AudioInputDevice(id: 77, uid: "AppleUSBAudioEngine:Shure:MV7", name: "Shure MV7"),
    ]

    func testEmptyChoiceFollowsTheSystem() {
        XCTAssertEqual(AudioInputDevices.resolve(savedUID: "", available: devices), .systemDefault)
    }

    func testConnectedDeviceIsUsedByUIDNotByID() {
        XCTAssertEqual(
            AudioInputDevices.resolve(savedUID: "AppleUSBAudioEngine:Shure:MV7", available: devices),
            .device(77))
    }

    /// An unplugged microphone must not block recording: it falls back to the default.
    func testDisconnectedDeviceFallsBack() {
        XCTAssertEqual(AudioInputDevices.resolve(savedUID: "AirPods-Pro-UID", available: devices), .missing)
        XCTAssertEqual(AudioInputDevices.resolve(savedUID: "AirPods-Pro-UID", available: []), .missing)
    }

    /// Settings saved before this build have no microphone keys and keep System Default.
    func testOldSettingsDecodeToSystemDefault() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.inputDeviceUID, "")
        XCTAssertEqual(settings.inputDeviceName, "")
    }

    func testChoiceRoundTripsWithSnakeCaseKeys() throws {
        var settings = AppSettings.default
        settings.inputDeviceUID = "AppleUSBAudioEngine:Shure:MV7"
        settings.inputDeviceName = "Shure MV7"
        let data = try JSONEncoder().encode(settings)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"input_device_uid\""))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.inputDeviceUID, settings.inputDeviceUID)
        XCTAssertEqual(decoded.inputDeviceName, "Shure MV7")
    }
}
