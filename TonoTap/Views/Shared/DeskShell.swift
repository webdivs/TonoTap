import AppKit
import SwiftUI

// Desktop shell: sidebar on the window canvas, one content panel with
// a header (title, sub line, page actions, Dictate).

/// Sidebar: brand, grouped navigation, status line. Collapses to an icon rail
/// when the window is narrow (no toggle, nothing saved).
struct DeskSidebar: View {
    @ObservedObject var appState: AppState
    @Binding var selection: SettingsTab
    let rail: Bool

    var body: some View {
        VStack(alignment: rail ? .center : .leading, spacing: 0) {
            brand
                .padding(.top, 44)  // clear of the window buttons (LTR) and aligned in RTL
                .padding(.bottom, 14)
            ScrollView {
                VStack(alignment: rail ? .center : .leading, spacing: 2) {
                    ForEach(SettingsTab.Section.allCases, id: \.self) { section in
                        if rail {
                            Divider().padding(.vertical, 8).frame(width: 28)
                                .opacity(section == SettingsTab.Section.allCases.first ? 0 : 1)
                        } else {
                            Text(section.title.uppercased())
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 14)
                                .padding(.bottom, 4)
                        }
                        ForEach(section.tabs, id: \.self) { tab in
                            navItem(tab)
                        }
                    }
                }
                .padding(.horizontal, rail ? 0 : 10)
            }
            Spacer(minLength: 0)
            Divider().padding(.horizontal, rail ? 12 : 10)
            status
        }
        .frame(width: rail ? AppMetrics.railWidth : AppMetrics.sidebarWidth)
        .frame(maxHeight: .infinity)
    }

    private var brand: some View {
        HStack(spacing: 8) {
            BrandMark(size: 24)
            if !rail {
                Text("TonoTap").font(.system(size: 15, weight: .semibold))
            }
        }
        .padding(.horizontal, rail ? 0 : 20)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("TonoTap")
    }

    private func navItem(_ tab: SettingsTab) -> some View {
        let selected = selection == tab
        return Button {
            selection = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(selected ? AppColors.brand : .secondary)
                if !rail {
                    Text(tab.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, rail ? 0 : 10)
            .frame(width: rail ? 40 : nil, height: 32)
            .frame(maxWidth: rail ? nil : .infinity, alignment: .leading)
            .background(
                selected ? AppColors.brandTint : .clear,
                in: RoundedRectangle(cornerRadius: AppMetrics.rowRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(rail ? tab.title : "")
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var status: some View {
        let provider = ProviderRegistry.shared.descriptor(for: appState.settings.activeProviderID).displayName
        return Group {
            if rail {
                Circle().fill(PipelineStatusLabel(state: appState.pipelineState).color)
                    .frame(width: 8, height: 8)
                    .help(PipelineStatusLabel(state: appState.pipelineState).title + " · " + provider)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    PipelineStatusLabel(state: appState.pipelineState)
                        .font(.system(size: 12, weight: .medium))
                    Text(provider)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 13)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, rail ? 0 : 20)
        .padding(.vertical, 12)
    }
}

/// Panel header: page title and its sub line on the leading side, page
/// actions and the Dictate button on the trailing side. The whole header is
/// part of the window's drag area (empty title bar region).
struct DeskHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            actions()
        }
        .frame(minHeight: 56)
    }
}

/// Search box for page headers (replaces `.searchable`, whose toolbar
/// placement has no toolbar to live in with the hidden title bar).
struct DeskSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .labelsHidden()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("Clear search", "مسح البحث"))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(width: 200, height: 28)
        .background(AppColors.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(AppColors.line, lineWidth: 1))
    }
}

extension View {
    /// Page padding shared by the header and the content so both edges line
    /// up. When the window buttons sit over the panel (UI language and system
    /// language read in opposite directions) the trailing side keeps room for
    /// them. `scrolls` trims the width a visible (legacy) scroll bar takes;
    /// the inner values subtract padding a child view already has on that edge.
    func deskPagePadding(
        rtl: Bool, scrolls: Bool = false, leadingInner: CGFloat = 0,
        trailingInner: CGFloat = 0
    ) -> some View {
        let buttonsOverPanel = rtl == (NSApp.userInterfaceLayoutDirection == .leftToRight)
        let scroller =
            scrolls && NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return self.padding(.leading, AppMetrics.pagePad - leadingInner)
            .padding(
                .trailing,
                AppMetrics.pagePad - scroller - trailingInner
                    + (buttonsOverPanel ? AppMetrics.windowButtonsInset : 0))
    }

    /// Placement of a page header inside the panel.
    func deskHeaderPlacement() -> some View {
        self.deskPagePadding(rtl: L10n.isArabic).padding(.top, 4)
    }
}

/// Settings page container. The grouped `Form` caps its cards at ~700 pt and
/// centres them, which breaks the owner's alignment note (cards must meet the
/// header edges). On macOS 15+ the Sections are drawn as flat full-width cards;
/// macOS 14 keeps the native grouped Form.
struct DeskForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 15, *) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections: content) { section in
                        DeskFormSection(section: section)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .deskPagePadding(rtl: L10n.isArabic, scrolls: true)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .toggleStyle(DeskSwitchToggleStyle())
            .labeledContentStyle(DeskLabeledContentStyle())
        } else {
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
        }
    }
}

@available(macOS 15, *)
private struct DeskFormSection: View {
    let section: SectionConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !section.header.isEmpty {
                ForEach(section.header) { $0 }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 2)
            }
            VStack(spacing: 0) {
                ForEach(section.content) { row in
                    if row.id != section.content.first?.id {
                        Divider().padding(.leading, 12)
                    }
                    row
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
            }
            .background(AppColors.card, in: RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
                    .stroke(AppColors.line, lineWidth: 1))
            if !section.footer.isEmpty {
                ForEach(section.footer) { $0 }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }
        }
    }
}

/// Row label: first text as the title, any following text as the grey sub line.
struct DeskRowLabel<Label: View>: View {
    let label: Label

    var body: some View {
        if #available(macOS 15, *) {
            Group(subviews: label) { parts in
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(parts) { part in
                        if part.id == parts.first?.id {
                            part
                        } else {
                            part.font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            label
        }
    }
}

/// Label on the leading side, switch on the trailing side (Form behaviour).
struct DeskSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            DeskRowLabel(label: configuration.label)
                .layoutPriority(1)
            Spacer(minLength: 12)
            Toggle("", isOn: configuration.$isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

/// Label on the leading side, control on the trailing side (Form behaviour).
struct DeskLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            DeskRowLabel(label: configuration.label)
                .layoutPriority(1)
            Spacer(minLength: 12)
            configuration.content
        }
    }
}

/// A Picker laid out like a Form row (title leading, popup trailing) outside a Form.
struct DeskPicker<SelectionValue: Hashable, Content: View, Label: View>: View {
    @Binding var selection: SelectionValue
    @ViewBuilder var content: Content
    var label: Label

    init(
        selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content,
        @ViewBuilder label: () -> Label
    ) {
        self._selection = selection
        self.content = content()
        self.label = label()
    }

    var body: some View {
        LabeledContent {
            Picker(selection: $selection) {
                content
            } label: {
                label
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            label
        }
    }
}

extension DeskPicker where Label == Text {
    init(_ title: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}
