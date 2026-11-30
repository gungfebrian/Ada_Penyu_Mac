import SwiftUI

struct TurtleDetailView: View {
    let turtle: Turtle
    let detail: TurtleDetailData?
    let isFavorite: Bool
    let onToggleFavorite: () -> Void
    let onExport: () -> Void

    @State private var activeTab: DetailTab = .overview

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview
        case bodyCondition

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: "Overview"
            case .bodyCondition: "Body Condition"
            }
        }
    }

    private var measurements: [TurtleMeasurement] { detail?.measurements ?? [] }
    private var logs: [TurtleLogSummary] { detail?.logs ?? [] }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                TurtleSummaryCard(
                    turtle: turtle,
                    isFavorite: isFavorite,
                    onToggleFavorite: onToggleFavorite,
                    onExport: onExport
                )

                DetailTabBar(active: $activeTab, logCount: logs.filter(\.isBodyConditionRecord).count)

                switch activeTab {
                case .overview:
                    OverviewTab(logs: detail?.sightingLogs ?? [], measurements: measurements)
                case .bodyCondition:
                    BodyConditionTab(logs: logs, onExport: onExport)
                }
            }
            .padding(18)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Tab bar

private struct DetailTabBar: View {
    @Binding var active: TurtleDetailView.DetailTab
    let logCount: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TurtleDetailView.DetailTab.allCases) { tab in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { active = tab }
                } label: {
                    HStack(spacing: 6) {
                        Text(tab.title)
                            .font(.system(size: 12, weight: active == tab ? .semibold : .regular))
                            .foregroundStyle(active == tab ? AdaColors.ink : AdaColors.secondaryInk)
                        if tab == .bodyCondition {
                            Text("\(logCount)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(active == tab ? AdaColors.ink : AdaColors.tertiaryInk)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 20, minHeight: 16)
                                .background(active == tab ? Color.black.opacity(0.06) : Color.black.opacity(0.035))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(active == tab ? AdaColors.card : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active == tab ? .isSelected : [])
            }
            Spacer()
        }
        .padding(3)
        .background(Color.black.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Overview tab

private struct OverviewTab: View {
    let logs: [TurtleLogSummary]
    let measurements: [TurtleMeasurement]

    var body: some View {
        VStack(spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    SightingTrendPanel(logs: logs)
                        .frame(maxWidth: .infinity, minHeight: 215, maxHeight: 215, alignment: .topLeading)
                    MeasurementPanel(measurements: measurements)
                        .frame(width: 315)
                        .frame(minHeight: 215, maxHeight: 215, alignment: .topLeading)
                }
                VStack(spacing: 16) {
                    SightingTrendPanel(logs: logs)
                    MeasurementPanel(measurements: measurements)
                }
            }
            LocationPanel(logs: logs)
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        }
    }
}

// MARK: - Shared panels

private struct DetailTrendPoint: Identifiable {
    let date: String
    let count: Int
    var id: String { date }
}

private struct SightingTrendPanel: View {
    let logs: [TurtleLogSummary]

    private var points: [DetailTrendPoint] {
        Dictionary(grouping: logs, by: \.date)
            .map { DetailTrendPoint(date: $0.key, count: $0.value.count) }
            .sorted { lhs, rhs in
                let formatter = APIFormatters.display
                return (formatter.date(from: lhs.date) ?? .distantPast) < (formatter.date(from: rhs.date) ?? .distantPast)
            }
    }

    private var maximum: CGFloat {
        CGFloat(max(points.map(\.count).max() ?? 1, 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                SectionTitle("Sighting trend", subtitle: "Recorded observations for this individual")
                Spacer()
                Text("\(logs.count) total")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AdaColors.secondaryInk)
                    .padding(.horizontal, 9)
                    .frame(height: 25)
                    .background(AdaColors.navy.opacity(0.07))
                    .clipShape(Capsule())
            }

            if points.isEmpty {
                InlineEmptyState(text: "No sighting history recorded yet")
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(points) { point in
                        VStack(spacing: 6) {
                            Text("\(point.count)")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(AdaColors.secondaryInk)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(AdaColors.navy)
                                .frame(height: max(CGFloat(point.count) / maximum * 70, 5))
                            Text(shortDate(point.date))
                                .font(.system(size: 9))
                                .foregroundStyle(AdaColors.tertiaryInk)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 105, alignment: .bottom)
                .padding(.horizontal, 4)
                .background(alignment: .bottom) {
                    Rectangle().fill(AdaColors.line).frame(height: 1).offset(y: -21)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .adaCard(padding: 20)
    }

    private func shortDate(_ date: String) -> String {
        guard let value = APIFormatters.display.date(from: date) else { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d MMM"
        return formatter.string(from: value)
    }
}

private struct TurtleSummaryCard: View {
    let turtle: Turtle
    let isFavorite: Bool
    let onToggleFavorite: () -> Void
    let onExport: () -> Void

    var body: some View {
        HStack(spacing: 22) {
            TurtlePhoto(paths: turtle.identityPhotoPaths, size: 85)
            VStack(alignment: .leading, spacing: 7) {
                Text(turtle.species.rawValue).font(.system(size: 12, weight: .medium)).foregroundStyle(AdaColors.ink)
                Text(turtle.displayName).font(.system(size: 22, weight: .semibold)).foregroundStyle(AdaColors.ink)
                HStack(spacing: 7) {
                    DetailTag(text: "Unknown sex")
                    DetailTag(text: turtle.location)
                    ConditionPill(condition: turtle.condition)
                }
            }
            Spacer()
            Rectangle().fill(AdaColors.line).frame(width: 1, height: 75)
            HStack(spacing: 28) {
                DetailMetric(title: "First recorded", value: turtle.firstRecorded)
                DetailMetric(title: "Last seen", value: turtle.lastSeen)
                DetailMetric(title: "Total sightings", value: String(format: "%02d", turtle.sightings))
            }
            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isFavorite ? .white : AdaColors.ink)
                    .frame(width: 29, height: 29)
                    .background(isFavorite ? AdaColors.navy : Color.black.opacity(0.035))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Remove from watchlist" : "Add to watchlist")
            .accessibilityLabel(isFavorite ? "Remove from watchlist" : "Add to watchlist")

            Button(action: onExport) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaColors.ink)
                    .frame(width: 29, height: 29)
                    .background(Color.black.opacity(0.035))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Export individual")
            .accessibilityLabel("Export individual")
        }
        .adaCard(padding: 20)
    }
}

private struct DetailTag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10))
            .lineLimit(1)
            .foregroundStyle(AdaColors.secondaryInk)
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(Color.black.opacity(0.045))
            .clipShape(Capsule())
    }
}

private struct DetailMetric: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11)).foregroundStyle(AdaColors.tertiaryInk)
            Text(value).font(.system(size: 13, weight: .medium)).foregroundStyle(AdaColors.ink)
        }
    }
}

private struct MeasurementPanel: View {
    let measurements: [TurtleMeasurement]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Body measurements", subtitle: "Latest recorded values")
            if let latest = measurements.first {
                HStack(spacing: 22) {
                    MeasurementValue(label: "CCL", value: latest.length.map { String(format: "%.1f cm", $0) } ?? "—")
                    MeasurementValue(label: "CCW", value: latest.width.map { String(format: "%.1f cm", $0) } ?? "—")
                    MeasurementValue(label: "Weight", value: latest.weight.map { String(format: "%.1f kg", $0) } ?? "—")
                }
                Text("Measured \(latest.date)").font(.system(size: 11)).foregroundStyle(AdaColors.tertiaryInk)
            } else {
                InlineEmptyState(text: "No measurements recorded yet")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .adaCard(padding: 20)
    }
}

private struct MeasurementValue: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10)).foregroundStyle(AdaColors.tertiaryInk)
            Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(AdaColors.ink)
        }
    }
}

private struct LocationPanel: View {
    let logs: [TurtleLogSummary]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Known locations", subtitle: "Most recent monitoring sites")
            if logs.isEmpty {
                InlineEmptyState(text: "No location history recorded yet")
            } else {
                ForEach(Array(logs.prefix(3))) { log in
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(AdaColors.navySoft)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(log.location).font(.system(size: 13, weight: .medium)).foregroundStyle(AdaColors.ink)
                            Text(log.date).font(.system(size: 11)).foregroundStyle(AdaColors.tertiaryInk)
                        }
                        Spacer()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .adaCard(padding: 20)
    }
}

private struct InlineEmptyState: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(AdaColors.tertiaryInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
    }
}

#if DEBUG
#Preview("Turtle Detail · Overview & Body Condition") {
    @Previewable @State var isFavorite = true
    let detail = PreviewFixtures.makeSampleDetail()

    TurtleDetailView(
        turtle: PreviewFixtures.injuredTurtle,
        detail: detail,
        isFavorite: isFavorite,
        onToggleFavorite: { isFavorite.toggle() },
        onExport: {}
    )
    .background(AdaColors.canvas)
    .environment(\.turtlePhotoLoader, PreviewFixtures.photoLoader)
    .frame(width: 1120, height: 780)
    .preferredColorScheme(.light)
}

#Preview("Body Condition Diagram & History") {
    let detail = PreviewFixtures.makeSampleDetail()

    ScrollView {
        BodyConditionTab(logs: detail.logs, onExport: {}, onOpenSighting: { _ in })
            .padding(24)
    }
    .background(AdaColors.canvas)
    .environment(\.turtlePhotoLoader, PreviewFixtures.photoLoader)
    .frame(width: 1120, height: 740)
    .preferredColorScheme(.light)
}
#endif
