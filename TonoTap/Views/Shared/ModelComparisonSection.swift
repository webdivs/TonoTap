import SwiftUI

/// Every model of one provider with its price, measured quality and speed,
/// so the user can see what each choice trades. Tapping a row selects it.
struct ModelComparisonSection: View {
    let providerID: String
    let models: [String]
    @Binding var selection: String
    var name: (String) -> String = { ModelCatalog.displayName(for: $0) }
    var hint: (String) -> String? = { ModelCatalog.hint(for: $0) }

    var body: some View {
        Section {
            ForEach(models, id: \.self) { model in
                row(model)
            }
        } header: {
            Text(L10n.t("Compare models", "مقارنة الموديلات"))
        } footer: {
            FormFooter(
                L10n.t(
                    "Quality is word accuracy on the same two Arabic dictations (Egyptian dialect), run through TonoTap in October 2026. Price is the provider's list price per hour of audio.",
                    "الجودة هي دقة الكلمات على نفس تسجيلين عربيين (لهجة مصرية) عبر TonoTap في أكتوبر 2026. السعر هو السعر الرسمي لكل ساعة صوت."))
        }
    }

    private func row(_ model: String) -> some View {
        let rating = ModelRatings.rating(provider: providerID, model: model)
        let isSelected = model == selection
        return Button {
            selection = model
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AppColors.brand : .secondary)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(name(model)).fontWeight(isSelected ? .semibold : .regular)
                        ForEach(badges(for: model), id: \.self) { badge in
                            StatusChip(text: badge)
                        }
                    }
                    if let hint = hint(model) {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    QualityMeter(score: rating?.quality ?? 0)
                    Text(ModelRatings.costText(rating?.costPerHour))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let seconds = rating?.seconds {
                        Text(L10n.t("\(Self.format(seconds)) s per 13 s clip", "\(Self.format(seconds)) ث لكل مقطع 13 ث"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// "Most accurate" / "Cheapest" / "Fastest" within this provider's list.
    private func badges(for model: String) -> [String] {
        let rated = models.compactMap { m in ModelRatings.rating(provider: providerID, model: m).map { (m, $0) } }
        guard rated.count > 1 else { return [] }
        var result: [String] = []
        let bestQuality = rated.map(\.1.quality).max() ?? 0
        if bestQuality > 0, rated.filter({ $0.1.quality == bestQuality }).count < rated.count,
            ModelRatings.rating(provider: providerID, model: model)?.quality == bestQuality
        {
            result.append(L10n.t("Most accurate", "الأدق"))
        }
        let costs = rated.compactMap { $0.1.costPerHour }
        if let cheapest = costs.min(), costs.contains(where: { $0 > cheapest }),
            ModelRatings.rating(provider: providerID, model: model)?.costPerHour == cheapest
        {
            result.append(L10n.t("Cheapest", "الأرخص"))
        }
        return result
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

/// Five dots for a 1...5 score; "Not tested" for 0.
struct QualityMeter: View {
    let score: Int

    var body: some View {
        if score == 0 {
            Text(L10n.t("Not tested", "لم يُختبر")).font(.caption).foregroundStyle(.tertiary)
        } else {
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { index in
                    Circle()
                        .fill(index <= score ? AppColors.brand : Color.secondary.opacity(0.25))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(L10n.t("Quality \(score) of 5", "الجودة \(score) من 5"))
        }
    }
}
