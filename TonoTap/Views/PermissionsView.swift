import AppKit
import SwiftUI

struct PermissionsView: View {
    @ObservedObject var appState: AppState
    @State private var accessibilityGranted = PermissionService.isAccessibilityGranted
    @State private var microphoneGranted = PermissionService.isMicrophoneGranted
    @State private var timer: Timer?

    private var allGranted: Bool { accessibilityGranted && microphoneGranted }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 16)

            Divider()

            ScrollView {
                VStack(spacing: 14) {
                    permissionCard(
                        number: 1,
                        title: L10n.t("Accessibility", "إمكانية الوصول"),
                        purpose: L10n.t(
                            "Needed for global hotkey detection and paste simulation.",
                            "مطلوب لرصد الاختصار العام ومحاكاة اللصق."),
                        path: "System Settings → Privacy & Security → Accessibility",
                        sfSymbol: "accessibility",
                        granted: accessibilityGranted,
                        onGrant: { PermissionService.requestAccessibility() },
                        onOpenSettings: { PermissionService.openSystemSettings() }
                    )

                    permissionCard(
                        number: 2,
                        title: L10n.t("Microphone", "الميكروفون"),
                        purpose: L10n.t(
                            "Needed to capture your voice for transcription.",
                            "مطلوب لالتقاط صوتك من أجل التفريغ."),
                        path: "System Settings → Privacy & Security → Microphone",
                        sfSymbol: "mic.fill",
                        granted: microphoneGranted,
                        onGrant: {
                            Task { microphoneGranted = await PermissionService.requestMicrophone() }
                        },
                        onOpenSettings: { PermissionService.openMicrophoneSettings() }
                    )

                    stepsCard
                }
                .padding(18)
            }

            Divider()

            actionsSection
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 500, minHeight: 440)
        .environment(\.layoutDirection, L10n.layoutDirection)
        .onAppear { startPolling() }
        .onDisappear { timer?.invalidate() }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(AppColors.brand)
                    .frame(width: 48, height: 48)
                Image(systemName: allGranted ? "checkmark.shield.fill" : "lock.shield.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .contentTransition(.symbolEffect(.replace))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.t("Permissions Required", "أذونات مطلوبة"))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(
                    L10n.t(
                        "TonoTap needs two permissions to work.",
                        "يحتاج TonoTap إذنين ليعمل.")
                )
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            }

            Spacer()

            // Overall status pill
            HStack(spacing: 5) {
                Image(systemName: allGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.caption)
                Text(allGranted ? L10n.t("All granted", "كلها ممنوحة") : L10n.t("Action needed", "إجراء مطلوب"))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(allGranted ? AppColors.brand : Color.orange, in: Capsule())
            .animation(.easeOut(duration: 0.25), value: allGranted)
        }
    }

    // MARK: - Permission Card

    private func permissionCard(
        number: Int,
        title: String,
        purpose: String,
        path: String,
        sfSymbol: String,
        granted: Bool,
        onGrant: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Icon
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(granted ? AppColors.brand.opacity(0.15) : Color.secondary.opacity(0.10))
                    .frame(width: 42, height: 42)
                Image(systemName: sfSymbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(granted ? AppColors.brand : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("\(number). \(title)")
                        .font(.callout.weight(.semibold))
                    Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(granted ? Color.green : Color.red)
                        .font(.callout)
                        .contentTransition(.symbolEffect(.replace))
                }

                Text(purpose)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)

                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .padding(.top, 1)

                if !granted {
                    HStack(spacing: 8) {
                        Button {
                            onOpenSettings()
                        } label: {
                            Label(L10n.t("Open Settings", "افتح إعدادات النظام"), systemImage: "arrow.up.right.square")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            onGrant()
                        } label: {
                            Label(L10n.t("Grant Access", "منح الإذن"), systemImage: "lock.open.fill")
                                .font(.caption.weight(.medium))
                        }
                        .appProminentButton()
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                }
            }

            Spacer()
        }
        .padding(14)
        .background(
            granted ? Color.green.opacity(0.06) : Color(NSColor.controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    granted ? Color.green.opacity(0.25) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
        .animation(.easeOut(duration: 0.25), value: granted)
    }

    // MARK: - Steps Card

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("How to grant permissions", "كيف تمنح الأذونات"), systemImage: "info.circle")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.secondary)

            VStack(alignment: .leading, spacing: 10) {
                if L10n.isArabic {
                    step(n: 1, text: "افتح قائمة آبل ← **إعدادات النظام**.")
                    step(n: 2, text: "من الشريط الجانبي اختر **الخصوصية والأمن**.")
                    step(n: 3, text: "ابحث عن **إمكانية الوصول** ← فعّلها وأضف هذا التطبيق.")
                    step(n: 4, text: "ابحث عن **الميكروفون** ← فعّله وأضف هذا التطبيق.")
                    step(n: 5, text: "عُد هنا واضغط **إعادة الفحص** ثم **متابعة**.")
                } else {
                    step(n: 1, text: "Open the Apple menu → **System Settings**.")
                    step(n: 2, text: "In the sidebar, tap **Privacy & Security**.")
                    step(n: 3, text: "Find **Accessibility** → enable it and add this app.")
                    step(n: 4, text: "Find **Microphone** → enable it and add this app.")
                    step(n: 5, text: "Return here and tap **Re-check**, then **Continue**.")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func step(n: Int, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(.caption2, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 20, height: 20)
                .background(AppColors.brand, in: Circle())
            Text(text)
                .font(.subheadline)
        }
    }

    // MARK: - Actions

    private var actionsSection: some View {
        HStack {
            Button {
                checkPermissions()
            } label: {
                Label(L10n.t("Re-check", "إعادة الفحص"), systemImage: "arrow.clockwise")
                    .font(.callout)
            }
            .buttonStyle(.bordered)
            .tint(AppColors.brand)

            Spacer()

            Button {
                appState.showPermissions = false
                closePermissionsWindow()
            } label: {
                Label(
                    allGranted ? L10n.t("Continue", "متابعة") : L10n.t("Skip for Now", "تخطٍّ الآن"),
                    systemImage: allGranted ? "checkmark" : "forward"
                )
                .font(.callout.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(allGranted ? AppColors.brand : Color.secondary)
            .keyboardShortcut(allGranted ? .defaultAction : .cancelAction)
            .animation(.easeOut(duration: 0.2), value: allGranted)
        }
    }

    // MARK: - Helpers

    private func checkPermissions() {
        withAnimation {
            accessibilityGranted = PermissionService.isAccessibilityGranted
            microphoneGranted = PermissionService.isMicrophoneGranted
        }
    }

    private func startPolling() {
        let t = Timer(timeInterval: 3.0, repeats: true) { _ in
            Task { @MainActor in self.checkPermissions() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func closePermissionsWindow() {
        // Matched by scene identifier, not title: titles get localized.
        NSApplication.shared.windows
            .first { $0.identifier?.rawValue == "permissions" }?
            .close()
    }
}
