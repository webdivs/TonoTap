import SwiftUI

/// Minimal in-app localization layer.
///
/// The app ships as a hand-rolled SPM bundle (no Xcode project), so instead of
/// `.xcstrings` resource catalogs: whose `Bundle.module` lookup is fragile in
/// our custom `.app` assembly: every user-facing string is declared inline in
/// both languages at the call site: `L10n.t("History", "السجلّ")`.
///
/// `lang` is kept in sync with `AppSettings.uiLanguage` by `AppState`; changing
/// it triggers `objectWillChange` on AppState, so every observing view re-renders
/// and re-evaluates its `t(...)` calls.
enum L10n {
    /// Current UI language code: "en" or "ar".
    /// Main-thread only (set from AppState, read from SwiftUI body evaluations).
    nonisolated(unsafe) static var lang: String = "en"

    static var isArabic: Bool { lang == "ar" }

    /// Returns the Arabic variant when the UI language is Arabic, else English.
    static func t(_ english: String, _ arabic: String) -> String {
        isArabic ? arabic : english
    }

    /// SwiftUI layout direction for the current UI language.
    static var layoutDirection: LayoutDirection {
        isArabic ? .rightToLeft : .leftToRight
    }

    /// Locale used for date/relative-time formatting in the UI.
    static var locale: Locale {
        Locale(identifier: isArabic ? "ar" : "en_US")
    }
}
