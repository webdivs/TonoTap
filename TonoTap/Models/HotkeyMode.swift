import Foundation

enum HotkeyMode: String, Codable, CaseIterable, Sendable {
    case pushToTalk = "push_to_talk"
    case toggle = "toggle"

    var displayName: String {
        switch self {
        case .pushToTalk: "Push to Talk"
        case .toggle: "Toggle"
        }
    }

    /// UI-language-aware name (displayName stays English for logs).
    var localizedName: String {
        switch self {
        case .pushToTalk: L10n.t("Push to Talk", "اضغط مع الاستمرار")
        case .toggle: L10n.t("Toggle", "ضغطة تشغيل/إيقاف")
        }
    }
}
