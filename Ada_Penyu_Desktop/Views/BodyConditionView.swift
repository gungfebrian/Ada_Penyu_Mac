import SwiftUI

enum BodyFindingKind: CaseIterable, Hashable {
    case scar, injury, fibropapilloma, otherCondition, barnacle, algae, mud, otherAttachment, healthy

    var label: String {
        switch self {
        case .scar: "Scar"
        case .injury: "Injury"
        case .fibropapilloma: "Suspected fibropapilloma"
        case .otherCondition: "Other condition"
        case .barnacle: "Barnacle"
        case .algae: "Algae"
        case .mud: "Mud"
        case .otherAttachment: "Other attachment"
        case .healthy: "Healthy"
        }
    }

    var tint: Color {
        let rgb: UInt32 = switch self {
        case .scar: 0xFFA347
        case .injury: 0xB93838
        case .fibropapilloma: 0x6939E0
        case .otherCondition, .otherAttachment: 0x9AA1AA
        case .barnacle: 0x0089CD
        case .algae: 0x00A135
        case .mud: 0x6E4800
        case .healthy: 0x177A4F
        }
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    var isAttachment: Bool {
        switch self {
        case .barnacle, .algae, .mud, .otherAttachment: true
        default: false
        }
    }

    var badgeInk: Color {
        switch self {
        case .scar, .barnacle, .algae, .otherCondition, .otherAttachment: .black
        default: .white
        }
    }

    init?(condition: String?) {
        guard let condition else { return nil }
        switch condition {
        case "scarred": self = .scar
        case "injured": self = .injury
        case "fibropapilloma": self = .fibropapilloma
        case "healthy": self = .healthy
        default: self = .otherCondition
        }
    }

    init?(attachment: String?) {
        guard let attachment else { return nil }
        switch attachment {
        case "barnacle": self = .barnacle
        case "algae": self = .algae
        case "mud": self = .mud
        default: self = .otherAttachment
        }
    }
}

enum BodyConditionScope: Equatable {
    case latestSighting
    case allSightings
    case kinds(Set<BodyFindingKind>)
}

struct BodyConditionFinding: Identifiable {
    let log: TurtleLogSummary
    let part: TurtleBodyPart
    let number: Int
    let date: Date?

    var id: String { log.id }
    var surface: TurtleBodySurface { log.bodySpot?.surface ?? .top }
    var region: String { part.conditionRegionLabel(on: surface) }

    var kinds: [BodyFindingKind] {
        if let spot = log.bodySpot {
            let types = [BodyFindingKind(condition: spot.condition), BodyFindingKind(attachment: spot.commensal)]
                .compactMap { $0 }
            if !types.isEmpty { return types }
        }
        let legacyKind = log.status.split(separator: "·").first?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch legacyKind {
        case "barnacle", "barnacles": return [.barnacle]
        case "fibropapilloma", "suspected fibropapilloma": return [.fibropapilloma]
        case "other": return [.otherCondition]
        default: return [BodyFindingKind(condition: (log.markingCondition ?? log.condition)?.apiValue) ?? .otherCondition]
        }
    }

    var classification: String {
        if log.bodySpot == nil { return log.status.components(separatedBy: " · ").first ?? log.status }
        return kinds.map(\.label).joined(separator: ", ")
    }

    var tint: Color { kinds[0].tint }
    var badgeInk: Color { kinds[0].badgeInk }
    var attachmentTint: Color? { kinds.dropFirst().first?.tint }

    private var sightingKey: String {
        log.sourceSightingID ?? log.date
    }

    static func history(from logs: [TurtleLogSummary]) -> [Self] {
        let sourceDates = Dictionary(logs.compactMap { log -> (String, Date)? in
            guard !log.isBodyConditionRecord, let date = log.observedAt ?? displayDate(log.date) else { return nil }
            return (log.id, date)
        }, uniquingKeysWith: { first, _ in first })
        var counts: [String: Int] = [:]
        var findings: [Self] = []
        for log in logs {
            guard let part = log.bodyPart else { continue }
            let key = log.sourceSightingID ?? log.date
            counts[key, default: 0] += 1
            let sourceDate = log.sourceSightingID.flatMap { sourceDates[$0] }
            findings.append(Self(
                log: log, part: part, number: counts[key, default: 0],
                date: log.observedAt ?? sourceDate ?? displayDate(log.date)
            ))
        }
        return findings.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static func displayDate(_ value: String) -> Date? {
        APIFormatters.display.date(from: value)
            ?? (try? Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash).parse(value))
    }

    static func visible(_ history: [Self], scope: BodyConditionScope) -> [Self] {
        switch scope {
        case .latestSighting:
            guard let latest = history.first else { return [] }
            return history.filter { $0.sightingKey == latest.sightingKey }
        case .allSightings:
            return history
        case .kinds(let kinds):
            return history.filter { !kinds.isDisjoint(with: $0.kinds) }
        }
    }
}

struct BodyConditionTab: View {
    let logs: [TurtleLogSummary]
    let onExport: () -> Void
    var onOpenSighting: ((String) -> Void)? = nil

    @State private var preferredSurface: TurtleBodySurface?
    @State private var scope: BodyConditionScope = .latestSighting
    @State private var focusedPart: TurtleBodyPart?
    @State private var showsFilter = false
    @State private var openedFinding: BodyConditionFinding?

    var body: some View {
        let history = BodyConditionFinding.history(from: logs)
        let shown = BodyConditionFinding.visible(history, scope: scope)
        let surface = preferredSurface ?? (shown.first?.surface == .bottom && !shown.contains { $0.surface == .top } ? .bottom : .top)
        let listed = shown.filter { finding in
            guard let focusedPart else { return true }
            return finding.part == focusedPart && (focusedPart != .carapace || finding.surface == surface)
        }

        VStack(alignment: .leading, spacing: 22) {
            diagramCard(shown: shown, history: history, surface: surface)
            historyList(listed, hasHistory: !history.isEmpty)
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .sheet(item: $openedFinding) { finding in
            BodyFindingDetail(finding: finding, onOpenSighting: onOpenSighting)
        }
    }

    private func diagramCard(
        shown: [BodyConditionFinding], history: [BodyConditionFinding], surface: TurtleBodySurface
    ) -> some View {
        let onSurface = shown.filter { $0.surface == surface }
        return VStack(spacing: 15) {
            ZStack(alignment: .trailing) {
                surfacePicker(surface)
                    .frame(maxWidth: .infinity)
                Button {
                    showsFilter = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(scope == .latestSighting ? AdaColors.ink : .white)
                        .frame(width: 38, height: 38)
                        .background(scope == .latestSighting ? AdaColors.canvas : AdaColors.navy, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Filter body condition")
                .accessibilityLabel("Filter body condition")
                .accessibilityValue(filterLabel)
                .disabled(history.isEmpty)
                .popover(isPresented: $showsFilter, arrowEdge: .bottom) {
                    filterPopover(history)
                }
            }

            TurtleBodyDiagram(surface: surface, findings: onSurface, focusedPart: focusedPart) { part in
                focusedPart = focusedPart == part ? nil : part
            }
            .frame(height: 236)
            .padding(.vertical, 7)

            if let focusedPart {
                Button {
                    self.focusedPart = nil
                } label: {
                    Label(focusedPart.conditionRegionLabel(on: surface), systemImage: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AdaColors.ink)
                }
                .buttonStyle(.plain)
                .help("Clear body part filter")
                .accessibilityHint("Clears the body part filter")
            } else {
                Text(history.isEmpty ? "No body condition recorded yet." : "Select a body part to see its records")
                    .font(.system(size: 13))
                    .foregroundStyle(AdaColors.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity)
        .adaCard(padding: 20)
    }

    private func surfacePicker(_ surface: TurtleBodySurface) -> some View {
        HStack(spacing: 0) {
            ForEach(TurtleBodySurface.allCases, id: \.self) { option in
                Button {
                    preferredSurface = option
                } label: {
                    Text(option.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AdaColors.ink)
                        .frame(width: 105, height: 32)
                        .background {
                            if surface == option {
                                Capsule().fill(.white).shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(surface == option ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color(white: 236 / 255), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Body surface")
    }

    private var filterLabel: String {
        switch scope {
        case .latestSighting: "Latest sighting"
        case .allSightings: "All sightings"
        case .kinds(let kinds): "\(kinds.count) finding types selected"
        }
    }

    private func filterPopover(_ history: [BodyConditionFinding]) -> some View {
        let present = Set(history.flatMap(\.kinds))
        let available = BodyFindingKind.allCases.filter(present.contains)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Body condition filter")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 2) {
                filterOption("Latest sighting", selected: scope == .latestSighting) { setScope(.latestSighting) }
                filterOption("All sightings", selected: scope == .allSightings) { setScope(.allSightings) }
            }
            filterSection("Condition", kinds: available.filter { !$0.isAttachment })
            filterSection("Attached organisms or material", kinds: available.filter(\.isAttachment))
        }
        .padding(18)
        .frame(width: 280)
        .foregroundStyle(AdaColors.ink)
        .background(AdaColors.card)
    }

    @ViewBuilder
    private func filterSection(_ title: String, kinds: [BodyFindingKind]) -> some View {
        if !kinds.isEmpty {
            Divider()
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AdaColors.secondaryInk)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 2) {
                ForEach(kinds, id: \.self) { kind in
                    filterOption(kind.label, selected: selectedKinds.contains(kind), tint: kind.tint) {
                        var selection = selectedKinds
                        if !selection.insert(kind).inserted { selection.remove(kind) }
                        setScope(selection.isEmpty ? .latestSighting : .kinds(selection))
                    }
                }
            }
        }
    }

    private var selectedKinds: Set<BodyFindingKind> {
        if case .kinds(let kinds) = scope { return kinds }
        return []
    }

    private func setScope(_ newScope: BodyConditionScope) {
        scope = newScope
        preferredSurface = nil
        focusedPart = nil
    }

    private func filterOption(
        _ title: String, selected: Bool, tint: Color? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let tint {
                    Circle().fill(tint).frame(width: 8, height: 8)
                }
                Text(title).font(.system(size: 13))
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                }
            }
            .padding(.horizontal, 7)
            .frame(minHeight: 26)
            .background(selected ? AdaColors.canvas : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func historyList(_ findings: [BodyConditionFinding], hasHistory: Bool) -> some View {
        if hasHistory {
            let years = Dictionary(grouping: findings) { finding in
                finding.date.map { Calendar.current.component(.year, from: $0) } ?? 0
            }
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("History").font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: onExport) {
                        Label("Export", systemImage: "arrow.down")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(AdaColors.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Export body condition history")
                }
                if years.isEmpty {
                    Text("No records match.").foregroundStyle(AdaColors.secondaryInk)
                }
                ForEach(years.keys.sorted(by: >), id: \.self) { year in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(year == 0 ? "Date unavailable" : String(year))
                            .font(.system(size: 14, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(years[year] ?? []) { finding in
                            Button {
                                openedFinding = finding
                            } label: {
                                BodyFindingHistoryRow(finding: finding)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .foregroundStyle(AdaColors.ink)
        }
    }
}

private struct BodyFindingHistoryRow: View {
    let finding: BodyConditionFinding

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 0) {
                if let date = finding.date {
                    Text(date, format: .dateTime.month(.abbreviated))
                        .font(.system(size: 12))
                        .foregroundStyle(AdaColors.secondaryInk)
                    Text(date, format: .dateTime.day())
                        .font(.system(size: 23, weight: .bold))
                        .monospacedDigit()
                } else {
                    Text(finding.log.date).font(.system(size: 11))
                }
            }
            .frame(width: 46)

            RoundedRectangle(cornerRadius: 1)
                .fill(finding.tint)
                .frame(width: 2, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(finding.classification)
                    .font(.system(size: 14, weight: .semibold))
                Text(finding.region + " · " + finding.surface.title)
                    .font(.system(size: 12))
                    .foregroundStyle(AdaColors.secondaryInk)
            }

            Spacer(minLength: 12)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AdaColors.secondaryInk)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdaColors.card, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

struct BodyFindingDetail: View {
    let finding: BodyConditionFinding
    var onOpenSighting: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("Body Condition")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(.white, in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    spotCard
                    notesCard
                    if !finding.log.photoPaths.isEmpty {
                        Text("Images").font(.system(size: 14, weight: .semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 10)], spacing: 10) {
                            ForEach(Array(finding.log.photoPaths.enumerated()), id: \.offset) { index, path in
                                TurtlePhoto(paths: [path], size: 128)
                                    .accessibilityLabel("Body condition photo \(index + 1)")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: finding.log.photoPaths.isEmpty ? 370 : 485)

            if let sourceID = finding.log.sourceSightingID, let onOpenSighting {
                Button("Open related sighting") {
                    dismiss()
                    onOpenSighting(sourceID)
                }
                .buttonStyle(AdaPillButtonStyle())
            }
        }
        .foregroundStyle(AdaColors.ink)
        .padding(24)
        .frame(width: 460)
        .background(AdaColors.canvas)
    }

    private var spotCard: some View {
        VStack(spacing: 12) {
            Text(finding.region + " · " + finding.surface.title)
                .font(.system(size: 13, weight: .semibold))
            TurtleBodyDiagram(surface: finding.surface, findings: [finding], focusedPart: nil)
                .frame(height: 182)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                ForEach(finding.kinds, id: \.self) { kind in
                    Label {
                        Text(kind.label).font(.system(size: 12, weight: .semibold))
                    } icon: {
                        Circle().fill(kind.tint).frame(width: 8, height: 8)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AdaColors.canvas, in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity)
        .adaCard(padding: 16)
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes").font(.system(size: 14, weight: .semibold))
            let note = finding.log.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Text(note.isEmpty ? "No notes recorded." : note)
                .font(.system(size: 13))
                .foregroundStyle(note.isEmpty ? AdaColors.secondaryInk : AdaColors.ink)
                .textSelection(.enabled)
            if let severity = finding.log.markingSeverity {
                Text("Severity: \(severity.capitalized)")
                    .font(.system(size: 12)).foregroundStyle(AdaColors.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .adaCard(padding: 16, radius: 18)
    }
}
