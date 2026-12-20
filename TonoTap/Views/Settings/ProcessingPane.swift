import SwiftUI

/// Output-processing settings: the LLM pass and the replacement dictionary.
/// Both apply live (no pipeline restart) because the pipeline snapshots
/// settings at each recording.
internal struct ProcessingPane: View {
    @ObservedObject var appState: AppState
    @FocusState private var instructionFocused: Bool
    @FocusState private var rulesFocused: Bool

    private var mode: PostProcessingMode { appState.settings.postProcessing.mode }

    var body: some View {
        DeskForm {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(PostProcessingMode.allCases, id: \.self) { option in
                        ModeCard(mode: option, selected: option == mode) {
                            appState.settings.postProcessing.mode = option
                            appState.saveSettings()
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(L10n.t("AI post-processing", "معالجة ذكية بعد التفريغ"))
            } footer: {
                FormFooter(
                    L10n.t(
                        "Runs on Groq with your Groq key. If it fails, the raw transcript is pasted: dictation never waits on it.",
                        "تعمل عبر Groq بمفتاحك. إذا فشلت يُلصق النص الخام: الإملاء لا ينتظرها أبداً."))
            }

            if mode != .off {
                Section(L10n.t("\(mode.localizedName) settings", "إعدادات \(mode.localizedName)")) {
                    DeskPicker(
                        selection: Binding(
                            get: { appState.settings.postProcessing.model },
                            set: {
                                appState.settings.postProcessing.model = $0
                                appState.saveSettings()
                            }
                        )
                    ) {
                        ForEach(PostProcessingSettings.models, id: \.self) { id in
                            Text(ModelCatalog.displayName(for: id)).tag(id)
                        }
                    } label: {
                        Text(L10n.t("Model", "الموديل"))
                        Text(
                            L10n.t(
                                "Default: GPT-OSS 120B. 20B is cheaper but weaker at translation.",
                                "الافتراضي: GPT-OSS 120B. موديل 20B أرخص لكنه أضعف في الترجمة."))
                    }
                    DeskPicker(
                        selection: Binding(
                            get: { appState.settings.postProcessing.reasoningEffort },
                            set: {
                                appState.settings.postProcessing.reasoningEffort = $0
                                appState.saveSettings()
                            }
                        )
                    ) {
                        ForEach(PostProcessingReasoning.allCases, id: \.self) { effort in
                            Text(effort.localizedName).tag(effort)
                        }
                    } label: {
                        Text(L10n.t("Thinking", "التفكير"))
                        Text(
                            L10n.t(
                                "Default: Low. Higher can help long prompts but adds delay before pasting.",
                                "الافتراضي: منخفض. الأعلى قد يفيد النصوص الطويلة لكنه يؤخر اللصق."))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("Extra instructions", "تعليمات إضافية"))
                        TextEditor(text: $appState.settings.postProcessing.customInstruction)
                            .font(.body)
                            .frame(minHeight: 56)
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .background(
                                Color(nsColor: .textBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor))
                            )
                            .focused($instructionFocused)
                            .onChange(of: instructionFocused) {
                                if !instructionFocused { appState.saveSettings() }
                            }
                            .accessibilityLabel(L10n.t("Extra instructions", "تعليمات إضافية"))
                    }
                    if KeychainService.getAPIKey(for: "api_key") == nil {
                        Label(
                            L10n.t(
                                "Needs a Groq API key (Providers → Groq Whisper): the LLM runs on Groq.",
                                "يتطلب مفتاح Groq (المزوّدون ← Groq): المعالجة تعمل عبر Groq."),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                    }
                }
            }

            Section {
                if appState.settings.replacementRules.isEmpty {
                    Text(L10n.t("No rules yet.", "لا قواعد بعد."))
                        .foregroundStyle(.secondary)
                }
                ForEach($appState.settings.replacementRules) { $rule in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $rule.isEnabled)
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .onChange(of: rule.isEnabled) { appState.saveSettings() }
                            .accessibilityLabel(L10n.t("Rule enabled", "القاعدة مفعّلة"))
                        TextField("", text: $rule.from, prompt: Text(L10n.t("Heard", "المسموع")))
                            .labelsHidden()
                            .multilineTextAlignment(.leading)
                            .textFieldStyle(.roundedBorder)
                            .focused($rulesFocused)
                        Image(systemName: "arrow.forward")
                            .foregroundStyle(.tertiary)
                            .flipsForRightToLeftLayoutDirection(true)
                        TextField("", text: $rule.to, prompt: Text(L10n.t("Replace with", "الاستبدال")))
                            .labelsHidden()
                            .multilineTextAlignment(.leading)
                            .textFieldStyle(.roundedBorder)
                            .focused($rulesFocused)
                        Button {
                            appState.settings.replacementRules.removeAll { $0.id == rule.id }
                            appState.saveSettings()
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.t("Delete rule", "حذف القاعدة"))
                        .accessibilityLabel(L10n.t("Delete rule", "حذف القاعدة"))
                    }
                }
                Button {
                    appState.settings.replacementRules.append(ReplacementRule())
                } label: {
                    Label(L10n.t("Add Rule", "إضافة قاعدة"), systemImage: "plus")
                }
            } header: {
                Text(L10n.t("Replacement dictionary", "قاموس الاستبدالات"))
            } footer: {
                FormFooter(
                    L10n.t(
                        "Fixes words that are misheard again and again, e.g. \"ريأكت\" → \"React\". Rules run in order, before AI post-processing.",
                        "يصحّح الكلمات التي يُخطأ فيها مراراً: مثل «ريأكت» ← «React». تُطبَّق القواعد بالترتيب وقبل المعالجة الذكية."))
            }
            // Persist rule edits when leaving the fields, not per keystroke.
            .onChange(of: rulesFocused) {
                if !rulesFocused { appState.saveSettings() }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// One selectable post-processing mode: icon, name, one-line description.
private struct ModeCard: View {
    let mode: PostProcessingMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(selected ? AppColors.onBrand : AppColors.brand)
                Text(mode.localizedName).font(.headline)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(selected ? AppColors.onBrand.opacity(0.85) : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? AppColors.onBrand : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(12)
            // Approved selection: solid brand fill with a check (owner, 2026-12-17).
            .background(
                selected ? AppColors.brand : AppColors.card,
                in: RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.groupRadius, style: .continuous)
                    .strokeBorder(selected ? Color.clear : AppColors.line, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(AppColors.onBrand)
                        .padding(10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.24), value: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var icon: String {
        switch mode {
        case .off: "xmark.circle"
        case .cleanup: "sparkles"
        case .translateToEnglish: "globe"
        case .promptPolish: "text.bubble"
        }
    }

    private var hint: String {
        switch mode {
        case .off:
            L10n.t("Paste exactly what was recognized.", "يُلصق النص كما تعرّف عليه الموديل.")
        case .cleanup:
            L10n.t("Remove fillers, fix punctuation. Same language.", "يزيل الحشو ويضبط الترقيم. بنفس اللغة.")
        case .translateToEnglish:
            L10n.t("Speak Arabic, paste polished English.", "أملِ بالعربية ويُلصق إنجليزي مصقول.")
        case .promptPolish:
            L10n.t("Turn free speech into a clear AI prompt.", "يحوّل كلامك الحر إلى برومبت واضح.")
        }
    }
}
