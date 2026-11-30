import MapKit
import SwiftUI

struct MapPageView: View {
    enum DisplayMode: String, CaseIterable, Identifiable {
        case pins = "Pins"
        case h3Grid = "H3 Grid"
        var id: String { rawValue }
    }

    let turtles: [Turtle]
    let sightings: [Sighting]
    @Binding var selectedPeriod: MapPeriod
    @Binding var selectedSpecies: TurtleSpecies?
    @Binding var selectedCondition: TurtleCondition?
    var alwaysShowHexagons: Bool = false
    let onReload: () -> Void
    let onSelect: (Turtle) -> Void
    var focusTurtleID: String? = nil
    var onFocusConsumed: (() -> Void)? = nil
    var onOpenSighting: ((Sighting) -> Void)? = nil

    @State private var displayMode: DisplayMode = .pins
    @State private var selectedSightingID: String?
    @State private var selectedClusterSightings: [Sighting] = []
    @State private var selectedH3Index: UInt64?
    @State private var consumedFocusID: String?
    @State private var hasFittedInitial = false
    @State private var cameraPosition: MapCameraPosition = .region(MapSightingLayout.defaultRegion)
    @State private var debouncedRegion = MapSightingLayout.defaultRegion
    @State private var visibleMapRect = ViewportSightingClustering.mapRect(
        for: MapSightingLayout.defaultRegion,
        viewport: CGSize(width: 900, height: 640)
    )
    @State private var mapSize = CGSize(width: 900, height: 640)
    @State private var uniqueTurtleTotal: Int = 0
    @State private var resolvedCountryCount: Int = 0
    @State private var liveCamera = LiveCameraRegion()
    @State private var cameraDebounceTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    private final class LiveCameraRegion {
        var region: MKCoordinateRegion = MapSightingLayout.defaultRegion
    }

    private var activeLanguage: AppLanguage {
        locale.language.languageCode?.identifier == "id" ? .id : .en
    }

    private var selected: Sighting? { sightings.first { $0.id == selectedSightingID } }

    /// Active H3 resolution based on debounced zoom level (`nil` when zoomed in tightly enough for penyu pins
    /// in Normal Mode; always non-nil in Showcase Mode so hexagons stay visible at every zoom level).
    private var activeH3Resolution: Int? {
        guard displayMode == .h3Grid else { return nil }
        return H3SpatialIndex.resolution(for: debouncedRegion, alwaysShowHexagons: alwaysShowHexagons)
    }

    private var showsH3HexGrid: Bool {
        activeH3Resolution != nil && !sightings.isEmpty
    }

    private var h3Cells: [H3CellAggregate] {
        guard let res = activeH3Resolution else { return [] }
        let viewport = H3ViewportQuery(region: debouncedRegion, resolution: res, paddingFactor: 0.35)
        return H3SpatialIndex.aggregate(sightings: sightings, resolution: res, viewport: viewport)
    }

    private var selectedH3Cell: H3CellAggregate? {
        guard let selectedH3Index else { return nil }
        return h3Cells.first { $0.index == selectedH3Index }
    }

    private var pinClusters: [MapSightingLayout.Cluster] {
        guard !showsH3HexGrid else { return [] }
        let computed = MapSightingLayout.clusters(for: sightings, visibleRect: visibleMapRect, viewport: mapSize)
        guard let selectedSightingID else { return computed }
        return computed.filter { !$0.sightings.contains(where: { $0.id == selectedSightingID }) }
            + computed.filter { $0.sightings.contains(where: { $0.id == selectedSightingID }) }
    }

    private var hasMergedClusters: Bool {
        pinClusters.contains(where: \.isMerged)
    }

    private var related: [Sighting] {
        guard let selected else { return [] }
        return sightings.filter { $0.turtleID == selected.turtleID }.sorted {
            let lhs = APIFormatters.display.date(from: $0.date) ?? .distantPast
            let rhs = APIFormatters.display.date(from: $1.date) ?? .distantPast
            return lhs > rhs
        }
    }

    private var selectedTurtleTrack: [CLLocationCoordinate2D] {
        related.reversed().map { .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
            .filter { CLLocationCoordinate2DIsValid($0) }
    }

    var body: some View {
        GeometryReader { geometry in
            MapReader { mapProxy in
                Map(position: $cameraPosition) {
                    if showsH3HexGrid {
                        ForEach(h3Cells) { cell in
                            let isSelected = cell.index == selectedH3Index
                            MapPolygon(coordinates: cell.boundary)
                                .foregroundStyle(h3FillColor(for: cell, selected: isSelected))
                                .stroke(
                                    h3StrokeColor(for: cell, selected: isSelected),
                                    lineWidth: isSelected ? 2.8 : (cell.densityRatio >= 0.74 ? 1.9 : 1.65)
                                )

                            Annotation(cell.countryDisplayName(for: activeLanguage), coordinate: cell.center, anchor: .center) {
                                Button {
                                    if selectedH3Index == cell.index {
                                        zoomIntoCell(cell)
                                    } else {
                                        selectedH3Index = cell.index
                                        selectedSightingID = nil
                                        selectedClusterSightings = []
                                    }
                                } label: {
                                    H3CellBadge(
                                        cell: cell,
                                        countryLabel: cell.resolution <= 3 ? cell.countryDisplayName(for: activeLanguage) : nil,
                                        isSelected: isSelected
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("\(cell.countryDisplayName(for: activeLanguage)) · \(cell.uniqueTurtleCount) unique turtles · \(cell.sightingCount) sightings (H3 Res \(cell.resolution))")
                                .accessibilityLabel("\(cell.countryDisplayName(for: activeLanguage)), \(cell.uniqueTurtleCount) unique turtles, \(cell.sightingCount) sightings")
                                .accessibilityHint("Inspect this H3 cell or click again to zoom in")
                            }
                            .annotationTitles(.hidden)
                        }
                    } else {
                        if selectedTurtleTrack.count >= 2 {
                            MapPolyline(coordinates: selectedTurtleTrack)
                                .stroke(AdaColors.navy.opacity(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 5]))
                        }

                        ForEach(pinClusters) { cluster in
                            if let sighting = representative(for: cluster) {
                                Annotation(
                                    cluster.isGroup ? "\(cluster.count) sightings" : sighting.location,
                                    coordinate: cluster.coordinate,
                                    anchor: .bottom
                                ) {
                                    Button {
                                        if cluster.isGroup {
                                            handleClusterTap(cluster)
                                        } else {
                                            selectSingleLocationCluster(cluster, sighting: sighting)
                                        }
                                    } label: {
                                        TurtleMapPin(
                                            state: cluster.isGroup
                                                ? (isClusterSelected(cluster) ? .selected : .other)
                                                : pinState(for: sighting),
                                            count: cluster.count,
                                            showsCount: cluster.isGroup
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .help(cluster.isGroup
                                        ? clusterHelpText(for: cluster)
                                        : "\(sighting.displayName) · \(sighting.location)")
                                    .accessibilityLabel(cluster.isGroup
                                        ? "\(cluster.count) sightings across \(cluster.distinctLocationCount) locations"
                                        : "\(sighting.displayName), \(sighting.date), \(sighting.location)")
                                    .accessibilityHint(cluster.isGroup
                                        ? (cluster.canSplit ? "Zoom in to expand cluster" : "Open sightings at this location")
                                        : (cluster.count > 1 ? "Open sightings at this location" : "Open sighting overview"))
                                }
                                .annotationTitles(.hidden)
                            }
                        }
                    }
                }
                .onTapGesture { screenPoint in
                    guard showsH3HexGrid,
                          let res = activeH3Resolution,
                          let coord = mapProxy.convert(screenPoint, from: .local),
                          let tappedIndex = H3SpatialIndex.cell(for: coord, resolution: res) else {
                        return
                    }
                    if h3Cells.contains(where: { $0.index == tappedIndex }) {
                        selectedH3Index = tappedIndex
                        selectedSightingID = nil
                        selectedClusterSightings = []
                    } else {
                        selectedH3Index = nil
                    }
                }
            }
            .onAppear {
                if geometry.size.width > 0 && geometry.size.height > 0 {
                    mapSize = geometry.size
                }
            }
            .onChange(of: geometry.size) { _, newSize in
                if newSize.width > 0 && newSize.height > 0 {
                    mapSize = newSize
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        .onMapCameraChange(frequency: .continuous) { context in
            liveCamera.region = context.region
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            let nextRegion = context.region
            let nextRect = context.rect
            let byUser = cameraPosition.positionedByUser
            liveCamera.region = nextRegion
            cameraDebounceTask?.cancel()
            if showsH3HexGrid {
                cameraDebounceTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    applySettledRegion(nextRegion, visibleRect: nextRect, positionedByUser: byUser)
                }
            } else {
                applySettledRegion(nextRegion, visibleRect: nextRect, positionedByUser: byUser)
            }
        }
        .overlay(alignment: .topLeading) { controls.padding(18) }
        .overlay(alignment: .topTrailing) {
            if let cell = selectedH3Cell {
                h3Inspector(for: cell).padding(18)
            } else if let selected {
                inspector(for: selected).padding(18)
            }
        }
        .overlay(alignment: .bottomLeading) { legend.padding(18) }
        .overlay(alignment: .bottomTrailing) { zoomControls.padding(18) }
        .overlay {
            if sightings.isEmpty {
                ContentUnavailableView {
                    Label("No sightings in this range", systemImage: "map")
                } description: {
                    Text("Try All Time or clear filters.")
                } actions: {
                    HStack(spacing: 8) {
                        Button("Reset filters") {
                            selectedPeriod = .allTime
                            selectedSpecies = nil
                            selectedCondition = nil
                        }
                        .buttonStyle(AdaPillButtonStyle())
                        Button("Reload map", action: onReload)
                            .buttonStyle(AdaPillButtonStyle(secondary: true))
                    }
                }
                .frame(width: 340, height: 185)
                .background(AdaColors.card, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .onAppear {
            if alwaysShowHexagons {
                displayMode = .h3Grid
            }
            refreshSightingMetrics()
            updateSightings()
        }
        .onChange(of: alwaysShowHexagons) { _, enabled in
            withAnimation(.easeOut(duration: 0.18)) {
                displayMode = enabled ? .h3Grid : .pins
            }
            if enabled {
                selectedSightingID = nil
                selectedClusterSightings = []
                if hasSouthBaliSightings {
                    move(to: Self.southBaliShowcaseRegion)
                }
            } else {
                selectedH3Index = nil
            }
        }
        .onDisappear { cameraDebounceTask?.cancel() }
        .onChange(of: sightings) { _, _ in
            refreshSightingMetrics()
            updateSightings()
        }
        .onChange(of: activeLanguage) { _, _ in
            refreshSightingMetrics()
        }
        .onChange(of: focusTurtleID) { _, _ in
            consumedFocusID = nil
            updateSightings()
        }
        .onChange(of: displayMode) { _, newMode in
            if newMode == .pins {
                selectedH3Index = nil
            } else {
                if activeH3Resolution != nil {
                    selectedSightingID = nil
                    selectedClusterSightings = []
                }
            }
        }
    }

    private func refreshSightingMetrics() {
        uniqueTurtleTotal = Set(sightings.map(\.turtleID)).count
        resolvedCountryCount = H3SpatialIndex.resolvedCountryCounts(for: sightings, language: activeLanguage)
            .filter { !$0.isoCode.isEmpty }
            .count
    }

    private func applySettledRegion(_ region: MKCoordinateRegion, visibleRect: MKMapRect, positionedByUser: Bool) {
        let previousResolution = activeH3Resolution
        debouncedRegion = region
        visibleMapRect = visibleRect

        if activeH3Resolution != previousResolution {
            selectedH3Index = nil
        }
        if activeH3Resolution != nil {
            selectedSightingID = nil
            selectedClusterSightings = []
        } else if positionedByUser, let selectedSightingID {
            let updatedClusters = MapSightingLayout.clusters(for: sightings, visibleRect: visibleRect, viewport: mapSize)
            if let containing = updatedClusters.first(where: { $0.sightings.contains(where: { $0.id == selectedSightingID }) }),
               containing.isGroup {
                self.selectedSightingID = nil
                selectedClusterSightings = []
            }
        }
    }

    private static let southBaliShowcaseRegion = MKCoordinateRegion(
        center: .init(latitude: -8.705, longitude: 115.325),
        span: .init(latitudeDelta: 0.44, longitudeDelta: 0.66)
    )

    private var hasSouthBaliSightings: Bool {
        sightings.contains { sighting in
            (-8.92 ... -8.48).contains(sighting.coordinate.latitude)
                && (115.02 ... 115.68).contains(sighting.coordinate.longitude)
        }
    }

    private func h3FillColor(for cell: H3CellAggregate, selected: Bool) -> Color {
        if selected {
            return Color(red: 22 / 255, green: 163 / 255, blue: 88 / 255).opacity(0.92)
        }
        // Game-inspired 5-step Glowing Cyan-Blue (not many) -> Ocean Teal -> Lush Teal-Green (many)
        switch cell.densityRatio {
        case ..<0.38:
            return Color(red: 2 / 255, green: 102 / 255, blue: 174 / 255).opacity(0.56)
        case 0.38..<0.58:
            return Color(red: 6 / 255, green: 138 / 255, blue: 204 / 255).opacity(0.64)
        case 0.58..<0.74:
            return Color(red: 10 / 255, green: 162 / 255, blue: 152 / 255).opacity(0.72)
        case 0.74..<0.88:
            return Color(red: 16 / 255, green: 168 / 255, blue: 118 / 255).opacity(0.80)
        default:
            return Color(red: 22 / 255, green: 163 / 255, blue: 88 / 255).opacity(0.86)
        }
    }

    private func h3StrokeColor(for cell: H3CellAggregate, selected: Bool) -> Color {
        if selected { return .white }
        switch cell.densityRatio {
        case ..<0.58:
            return Color(red: 56 / 255, green: 189 / 255, blue: 248 / 255).opacity(0.92)
        case 0.58..<0.74:
            return Color(red: 94 / 255, green: 234 / 255, blue: 212 / 255).opacity(0.94)
        default:
            return Color(red: 134 / 255, green: 239 / 255, blue: 172 / 255).opacity(0.96)
        }
    }

    private struct MapRegionPreset: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let region: MKCoordinateRegion
    }

    private var globalRegionPresets: [MapRegionPreset] {
        [
            .init(id: "world", title: "World", subtitle: "H3 Res 1 · All oceans", icon: "globe.americas",
                  region: MKCoordinateRegion(center: .init(latitude: 6, longitude: 40), span: .init(latitudeDelta: 115, longitudeDelta: 220))),
            .init(id: "indonesia", title: "Indonesia", subtitle: "H3 Res 3–4 · Coral Triangle", icon: "water.waves",
                  region: MKCoordinateRegion(center: .init(latitude: -3.2, longitude: 118.0), span: .init(latitudeDelta: 15, longitudeDelta: 30))),
            .init(id: "bali", title: "South Bali & Penida", subtitle: "H3 Res 7 · Coastal teal honeycomb", icon: "hexagon.fill",
                  region: Self.southBaliShowcaseRegion),
            .init(id: "indianOcean", title: "India & Indian Ocean", subtitle: "H3 Res 2–3 · Reefs & atolls", icon: "globe.asia.australia",
                  region: MKCoordinateRegion(center: .init(latitude: 6.5, longitude: 68.0), span: .init(latitudeDelta: 34, longitudeDelta: 48))),
            .init(id: "americas", title: "Americas & Caribbean", subtitle: "H3 Res 2–3 · Atlantic & Pacific", icon: "globe.americas",
                  region: MKCoordinateRegion(center: .init(latitude: 14.0, longitude: -80.0), span: .init(latitudeDelta: 36, longitudeDelta: 52))),
            .init(id: "mediterranean", title: "Atlantic & Mediterranean", subtitle: "H3 Res 2–3 · Nesting shores", icon: "globe.europe.africa",
                  region: MKCoordinateRegion(center: .init(latitude: 29.0, longitude: 5.0), span: .init(latitudeDelta: 28, longitudeDelta: 54))),
        ]
    }

    // MARK: - Top-Left Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("Where turtles were observed")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AdaColors.ink)
                    Spacer(minLength: 4)
                    if let res = activeH3Resolution {
                        Text("H3 R\(res)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 21)
                            .background(AdaColors.navy, in: Capsule())
                    }
                }
                Text(mapDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(AdaColors.secondaryInk)
                    .lineLimit(2)
            }
            .frame(width: 326, alignment: .leading)
            .adaCard(padding: 16, radius: 18)
            .shadow(color: AdaColors.navy.opacity(0.08), radius: 10, y: 3)

            HStack(spacing: 8) {
                modeToggle

                if resolvedCountryCount >= 4 {
                    ActionDropdown(
                        items: globalRegionPresets.map { preset in
                            DropdownAction(
                                title: preset.title,
                                subtitle: preset.subtitle,
                                icon: preset.icon,
                                selected: false,
                                action: {
                                    selectedH3Index = nil
                                    selectedSightingID = nil
                                    selectedClusterSightings = []
                                    if preset.id == "world" {
                                        fitAll()
                                    } else {
                                        move(to: preset.region)
                                    }
                                }
                            )
                        },
                        header: "Jump to region",
                        placement: .belowLeading,
                        minWidth: 236
                    ) {
                        ContextPill(title: "Regions", icon: "globe", chevron: true)
                    }
                    .fixedSize()
                }

                if selectedH3Index != nil || selectedSightingID != nil {
                    Button("Clear") {
                        selectedH3Index = nil
                        selectedSightingID = nil
                        selectedClusterSightings = []
                    }
                    .buttonStyle(AdaPillButtonStyle())
                }

                ConditionPicker(selection: $selectedCondition)
            }
        }
    }

    private var modeToggle: some View {
        HStack(spacing: 2) {
            ForEach(DisplayMode.allCases) { mode in
                let active = displayMode == mode
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        displayMode = mode
                    }
                    if mode == .h3Grid, H3SpatialIndex.resolution(for: debouncedRegion, alwaysShowHexagons: alwaysShowHexagons) == nil {
                        let fitted = MapSightingLayout.region(containing: sightings)
                        if H3SpatialIndex.resolution(for: fitted, alwaysShowHexagons: alwaysShowHexagons) != nil {
                            move(to: fitted)
                        } else {
                            move(to: MKCoordinateRegion(
                                center: debouncedRegion.center,
                                span: .init(
                                    latitudeDelta: max(debouncedRegion.span.latitudeDelta, 0.44),
                                    longitudeDelta: max(debouncedRegion.span.longitudeDelta, 0.66)
                                )
                            ))
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .h3Grid ? "hexagon.fill" : "mappin.and.ellipse")
                            .font(.system(size: 10, weight: .semibold))
                        Text(mode.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    }
                    .foregroundStyle(active ? .white : AdaColors.ink)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(active ? AdaColors.navy : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(AdaColors.card, in: Capsule())
        .overlay(Capsule().stroke(AdaColors.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 5, y: 1.5)
    }

    private var mapDescription: String {
        if let cell = selectedH3Cell {
            return "\(cell.countryDisplayName(for: activeLanguage)) · \(cell.uniqueTurtleCount) unique turtles · \(cell.sightingCount) sightings"
        }
        if let selected { return "\(selected.displayName) · \(selected.date) · \(related.count) linked sightings" }
        if let res = activeH3Resolution {
            return "H3 hex aggregation (Res \(res)) · Tap any hexagon to inspect or zoom in."
        }
        if hasMergedClusters {
            return "Pin clusters · Click a numbered cluster to zoom in, or a penyu pin to inspect."
        }
        return "Detailed reef markers · Select a penyu pin to trace resightings."
    }

    // MARK: - Bottom-Right Zoom Controls

    private var zoomControls: some View {
        HStack(spacing: 5) {
            Button(action: fitAll) {
                Label("Fit all", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                    .padding(.horizontal, 8).frame(height: 34)
            }
            .help("Fit all loaded sightings")

            Divider().frame(height: 18)

            Button { zoom(by: 2) } label: {
                Image(systemName: "minus").frame(width: 34, height: 34)
            }
            .accessibilityLabel("Zoom out")
            .help("Zoom out")

            Button { zoom(by: 0.5) } label: {
                Image(systemName: "plus").frame(width: 34, height: 34)
            }
            .accessibilityLabel("Zoom in")
            .help("Zoom in")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(AdaColors.ink)
        .buttonStyle(.plain)
        .padding(4)
        .background(AdaColors.card, in: Capsule())
        .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
    }

    // MARK: - Interactive H3 Cell Inspector

    private func h3Inspector(for cell: H3CellAggregate) -> some View {
        let countryTitle = cell.countryDisplayName(for: activeLanguage)
        let maxSpeciesCount = max(1, cell.speciesBreakdown.first?.sightingCount ?? 1)
        let sampleSightings = Array(cell.sightings.prefix(4))

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(countryTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(AdaColors.ink)
                        if let iso = cell.countryMatch?.isoCode, !iso.isEmpty {
                            Text(iso)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(AdaColors.navy)
                                .padding(.horizontal, 6)
                                .frame(height: 19)
                                .background(AdaColors.canvas, in: Capsule())
                                .overlay(Capsule().stroke(AdaColors.line, lineWidth: 1))
                        }
                    }

                    HStack(spacing: 6) {
                        Text("H3 Res \(cell.resolution)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AdaColors.navy)
                        Text("·")
                            .foregroundStyle(AdaColors.secondaryInk)
                        Text(cell.hexID)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(AdaColors.secondaryInk)
                            .textSelection(.enabled)
                    }

                    if let match = cell.countryMatch {
                        Text(match.isOffshore ? "Offshore waters · \(Int(match.distanceKm.rounded())) km from coast" : "Coastal waters · GPS resolved offline")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AdaColors.secondaryInk)
                    } else {
                        Text("International waters · GPS resolved offline")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AdaColors.secondaryInk)
                    }
                }

                Spacer(minLength: 4)

                Button { selectedH3Index = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(AdaColors.canvas, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close H3 cell inspector")
            }

            // Explicit distinction: Unique Turtles vs Total Sightings
            HStack(spacing: 10) {
                metricTile(
                    title: "Unique turtles",
                    value: "\(cell.uniqueTurtleCount)",
                    accent: true
                )
                metricTile(
                    title: "Total sightings",
                    value: "\(cell.sightingCount)",
                    accent: false
                )
            }

            if !cell.speciesBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Species observed")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AdaColors.secondaryInk)

                    ForEach(cell.speciesBreakdown) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                SpeciesLabel(species: row.species)
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Text("\(row.uniqueTurtleCount) indiv · \(row.sightingCount) sight.")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(AdaColors.secondaryInk)
                            }
                            GeometryReader { bar in
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(AdaColors.canvas)
                                    .overlay(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(AdaColors.navy)
                                            .frame(width: max(8, bar.size.width * CGFloat(row.sightingCount) / CGFloat(maxSpeciesCount)))
                                    }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }

            if !sampleSightings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Encounters in cell")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AdaColors.secondaryInk)

                    ForEach(sampleSightings) { item in
                        Button {
                            selectedH3Index = nil
                            focus(item)
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(item.condition.tint)
                                    .frame(width: 7, height: 7)
                                Text(item.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(AdaColors.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(item.location)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(AdaColors.secondaryInk)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(AdaColors.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                zoomIntoCell(cell)
            } label: {
                HStack(spacing: 6) {
                    Text(cell.resolution >= 6 ? "Show individual markers" : "Zoom into cell")
                    Image(systemName: "arrow.down.forward.and.arrow.up.backward")
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(AdaPillButtonStyle())
        }
        .foregroundStyle(AdaColors.ink)
        .padding(20)
        .frame(width: 324)
        .background(AdaColors.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(AdaColors.line, lineWidth: 1))
        .shadow(color: AdaColors.navy.opacity(0.14), radius: 18, y: 6)
    }

    private func metricTile(title: String, value: String, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(accent ? .white.opacity(0.78) : AdaColors.secondaryInk)
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(accent ? .white : AdaColors.ink)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent ? AdaColors.navy : AdaColors.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Individual Sighting Inspector

    private func inspector(for sighting: Sighting) -> some View {
        let turtle = turtles.first { $0.id == sighting.turtleID } ?? sighting.turtleReference
        let clusterPool = selectedClusterSightings.isEmpty
            ? sightings.filter { $0.coordinate == sighting.coordinate }
            : selectedClusterSightings
        let otherTurtlesHere = clusterPool.filter { $0.id != sighting.id && $0.turtleID != sighting.turtleID }
        let resolvedCountry = FrontendCountryResolver.shared.resolve(
            latitude: sighting.coordinate.latitude,
            longitude: sighting.coordinate.longitude
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sighting Overview").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button {
                    selectedSightingID = nil
                    selectedClusterSightings = []
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(AdaColors.canvas, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear selected sighting")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !turtle.identityPhotoPaths.isEmpty {
                        TurtlePhoto(paths: turtle.identityPhotoPaths, size: 268)
                            .frame(height: 112)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("Profile reference photo of \(turtle.displayName)")
                    }
                    Text(turtle.displayName).font(.system(size: 20, weight: .semibold))
                    SpeciesLabel(species: sighting.species).font(.system(size: 12))
                    if let profile = turtle.profileCode { fact("Turtle ID", profile) }

                    Divider()
                    fact("Date", sighting.date)
                    fact("Location", sighting.location)
                    if let resolvedCountry {
                        let suffix = resolvedCountry.isOffshore
                            ? " · Offshore (\(Int(resolvedCountry.distanceKm.rounded())) km)"
                            : ""
                        fact("Country (from GPS)", "\(resolvedCountry.localizedName(for: activeLanguage))\(suffix)")
                    }
                    fact("Condition at this sighting", sighting.condition.rawValue)

                    if related.count > 1 {
                        Text("Linked sightings").font(.system(size: 12, weight: .semibold))
                        ForEach(related) { item in
                            encounterButton(item, selected: item.id == sighting.id, showsName: false)
                        }
                    }

                    if !otherTurtlesHere.isEmpty {
                        Text("Other turtles at this location").font(.system(size: 12, weight: .semibold))
                        ForEach(otherTurtlesHere) { item in
                            encounterButton(item, selected: false, showsName: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 330)

            if let onOpenSighting {
                Button { onOpenSighting(sighting) } label: {
                    Text("View sighting details").frame(maxWidth: .infinity)
                }
                .buttonStyle(AdaPillButtonStyle())
            }

            Button { onSelect(turtle) } label: {
                Text("Open turtle profile").frame(maxWidth: .infinity)
            }
            .buttonStyle(AdaPillButtonStyle(secondary: onOpenSighting != nil))
        }
        .foregroundStyle(AdaColors.ink)
        .padding(18)
        .frame(width: 304)
        .background(AdaColors.card, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }

    private func encounterButton(_ sighting: Sighting, selected: Bool, showsName: Bool) -> some View {
        Button { focus(sighting) } label: {
            HStack(spacing: 8) {
                Text(showsName ? sighting.displayName : sighting.date)
                    .fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 12)
                Text(showsName ? sighting.date : sighting.location).lineLimit(1)
            }
            .font(.system(size: 11))
            .padding(8)
            .background(selected ? AdaColors.canvas : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10)).foregroundStyle(AdaColors.secondaryInk)
            Text(value).font(.system(size: 12))
        }
    }

    // MARK: - Bottom-Left Legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let res = activeH3Resolution, showsH3HexGrid {
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "hexagon.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 13 / 255, green: 148 / 255, blue: 136 / 255))
                        Text("H3 Res \(res) (\(H3SpatialIndex.nominalScaleLabel(for: res)))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(AdaColors.ink)
                    }
                    HStack(spacing: 3) {
                        Text("Low").font(.system(size: 9.5)).foregroundStyle(AdaColors.secondaryInk)
                        ForEach(Array([
                            Color(red: 2 / 255, green: 102 / 255, blue: 174 / 255).opacity(0.72),
                            Color(red: 6 / 255, green: 138 / 255, blue: 204 / 255).opacity(0.80),
                            Color(red: 10 / 255, green: 162 / 255, blue: 152 / 255).opacity(0.86),
                            Color(red: 16 / 255, green: 168 / 255, blue: 118 / 255).opacity(0.92),
                            Color(red: 22 / 255, green: 163 / 255, blue: 88 / 255).opacity(0.98)
                        ].enumerated()), id: \.offset) { _, swatch in
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(swatch)
                                .frame(width: 12, height: 8)
                        }
                        Text("Many").font(.system(size: 9.5)).foregroundStyle(AdaColors.secondaryInk)
                    }
                }
            } else {
                HStack(spacing: 16) {
                    if hasMergedClusters {
                        pinLegendItem("Cluster", fill: .white, showsCount: true)
                    }
                    pinLegendItem("Selected sighting", fill: Color(red: 0, green: 46 / 255, blue: 73 / 255))
                    pinLegendItem("Same turtle", fill: Color(red: 146 / 255, green: 167 / 255, blue: 175 / 255))
                    pinLegendItem("Other turtles", fill: .white)
                }
            }

            HStack(spacing: 6) {
                Text("\(uniqueTurtleTotal.formatted()) unique turtles · \(sightings.count.formatted()) sightings")
                if resolvedCountryCount > 0 {
                    Text("· \(resolvedCountryCount) \(resolvedCountryCount == 1 ? "country" : "countries")")
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(AdaColors.secondaryInk)
        }
        .adaCard(padding: 12, radius: 13)
        .shadow(color: AdaColors.navy.opacity(0.06), radius: 8, y: 2)
    }

    private func pinLegendItem(_ title: String, fill: Color, showsCount: Bool = false) -> some View {
        let navy = Color(red: 0, green: 46 / 255, blue: 73 / 255)
        return HStack(spacing: 6) {
            PenyuMapPinShape()
                .fill(fill)
                .overlay {
                    PenyuMapPinShape()
                        .stroke(fill == .white ? navy.opacity(0.35) : .clear, lineWidth: 0.75)
                }
                .overlay(alignment: .top) {
                    if showsCount {
                        Text("3")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(navy)
                            .frame(width: 13, height: 13)
                    }
                }
                .frame(width: 13, height: 16)
            Text(title).font(.system(size: 10.5))
        }
        .foregroundStyle(AdaColors.secondaryInk)
    }

    // MARK: - Helpers & Camera Navigation

    private func representative(for cluster: MapSightingLayout.Cluster) -> Sighting? {
        cluster.sightings.first { $0.id == selectedSightingID }
            ?? cluster.sightings.first { $0.turtleID == selected?.turtleID }
            ?? cluster.sightings.first
    }

    private func isClusterSelected(_ cluster: MapSightingLayout.Cluster) -> Bool {
        guard let selectedSightingID else { return false }
        return cluster.sightings.contains(where: { $0.id == selectedSightingID })
    }

    private func clusterHelpText(for cluster: MapSightingLayout.Cluster) -> String {
        let turtleLabel = cluster.uniqueTurtleCount == 1 ? "1 turtle" : "\(cluster.uniqueTurtleCount) turtles"
        return "\(cluster.count) sightings · \(turtleLabel)"
    }

    private func handleClusterTap(_ cluster: MapSightingLayout.Cluster) {
        selectedH3Index = nil
        if zoomToSplit(cluster.sightings) {
            selectedSightingID = nil
            selectedClusterSightings = []
        } else if let sighting = representative(for: cluster) {
            zoomClose(on: cluster.coordinate)
            selectSingleLocationCluster(cluster, sighting: sighting)
        }
    }

    private func selectSingleLocationCluster(_ cluster: MapSightingLayout.Cluster, sighting: Sighting) {
        selectedH3Index = nil
        selectedSightingID = sighting.id
        selectedClusterSightings = cluster.sightings
    }

    private func pinState(for sighting: Sighting) -> TurtleMapPin.PinState {
        if sighting.id == selectedSightingID { return .selected }
        return sighting.turtleID == selected?.turtleID ? .linked : .other
    }

    private func updateSightings() {
        if selected == nil {
            selectedSightingID = nil
            selectedClusterSightings = []
        }
        if let focusTurtleID, consumedFocusID != focusTurtleID {
            let latestMatch = sightings
                .filter { $0.turtleID == focusTurtleID }
                .sorted {
                    let lhs = APIFormatters.display.date(from: $0.date) ?? .distantPast
                    let rhs = APIFormatters.display.date(from: $1.date) ?? .distantPast
                    return lhs > rhs
                }
                .first
            if let record = latestMatch {
                consumedFocusID = focusTurtleID
                hasFittedInitial = true
                onFocusConsumed?()
                focus(record)
                return
            }
        }
        if !hasFittedInitial, !sightings.isEmpty {
            hasFittedInitial = true
            fitAll()
        }
    }

    private func focus(_ sighting: Sighting) {
        selectedH3Index = nil
        selectedSightingID = sighting.id
        if !selectedClusterSightings.contains(where: { $0.id == sighting.id }) {
            selectedClusterSightings = []
        }
        let currentSpan = liveCamera.region.span
        move(to: MKCoordinateRegion(
            center: .init(latitude: sighting.coordinate.latitude, longitude: sighting.coordinate.longitude),
            span: .init(latitudeDelta: min(currentSpan.latitudeDelta, 0.22),
                        longitudeDelta: min(currentSpan.longitudeDelta, 0.30))
        ))
    }

    private func zoomIntoCell(_ cell: H3CellAggregate) {
        selectedH3Index = nil
        selectedSightingID = nil
        selectedClusterSightings = []
        move(to: cell.drillInRegion)
    }

    private func zoom(by factor: Double) {
        let current = liveCamera.region
        let target = MKCoordinateRegion(
            center: current.center,
            span: .init(latitudeDelta: min(170, max(0.0005, current.span.latitudeDelta * factor)),
                        longitudeDelta: min(360, max(0.0005, current.span.longitudeDelta * factor)))
        )
        move(to: target)
    }

    private func zoomClose(on coordinate: CLLocationCoordinate2D) {
        move(
            to: MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.001, longitudeDelta: 0.001)
            ),
            duration: 0.45
        )
    }

    /// Frames a group's members with room around them so they separate into
    /// their own pins. Returns false when they share one spot and can't split.
    private func zoomToSplit(_ members: [Sighting]) -> Bool {
        let lats = members.map(\.coordinate.latitude)
        let lons = members.map(\.coordinate.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(),
              let minLon = lons.min(), let maxLon = lons.max() else { return false }

        let lonSpan: Double
        let centerLon: Double
        if maxLon - minLon > 180 {
            let shifted = lons.map { $0 < 0 ? $0 + 360 : $0 }
            let sMin = shifted.min() ?? minLon
            let sMax = shifted.max() ?? maxLon
            lonSpan = sMax - sMin
            let mid = (sMin + sMax) / 2
            centerLon = mid > 180 ? mid - 360 : mid
        } else {
            lonSpan = maxLon - minLon
            centerLon = (minLon + maxLon) / 2
        }

        // ~3 m: closer than this they stay one pin even fully zoomed in.
        guard maxLat - minLat > 0.00003 || lonSpan > 0.00003 else { return false }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: centerLon),
            span: MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 3, 0.0006),
                longitudeDelta: max(lonSpan * 3, 0.0006)
            )
        )
        move(to: region, duration: 0.45)
        return true
    }

    private func fitAll() {
        selectedSightingID = nil
        selectedClusterSightings = []
        selectedH3Index = nil
        if alwaysShowHexagons && displayMode == .h3Grid && hasSouthBaliSightings && resolvedCountryCount < 4 {
            move(to: Self.southBaliShowcaseRegion)
            return
        }
        move(to: MapSightingLayout.region(containing: sightings))
    }

    private func move(to region: MKCoordinateRegion, duration: Double = 0.25) {
        cameraDebounceTask?.cancel()
        liveCamera.region = region
        debouncedRegion = region
        visibleMapRect = ViewportSightingClustering.mapRect(for: region, viewport: mapSize)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: duration)) {
            cameraPosition = .region(region)
        }
    }
}

private struct H3CellBadge: View {
    let cell: H3CellAggregate
    let countryLabel: String?
    let isSelected: Bool

    private var badgeAccent: Color {
        switch cell.densityRatio {
        case ..<0.58:
            Color(red: 2 / 255, green: 124 / 255, blue: 196 / 255)
        case 0.58..<0.74:
            Color(red: 10 / 255, green: 152 / 255, blue: 142 / 255)
        default:
            Color(red: 18 / 255, green: 148 / 255, blue: 82 / 255)
        }
    }

    var body: some View {
        Group {
            if let countryLabel {
                HStack(spacing: 4) {
                    Text(countryLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : AdaColors.navy)
                        .lineLimit(1)

                    Text("\(cell.uniqueTurtleCount)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSelected ? badgeAccent : .white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16)
                        .frame(height: 15)
                        .background(isSelected ? .white : badgeAccent, in: Capsule())
                }
                .padding(.leading, 7)
                .padding(.trailing, 3)
                .frame(height: 20)
                .background(isSelected ? badgeAccent : Color.white.opacity(0.94), in: Capsule())
                .overlay(
                    Capsule().stroke(isSelected ? Color.white : badgeAccent.opacity(0.28), lineWidth: isSelected ? 1.5 : 0.9)
                )
            } else {
                // Compact minimal count pill so the bigger glowing Blue / Teal-Green hexagon stays the visual hero
                Text("\(cell.uniqueTurtleCount)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(isSelected ? badgeAccent : .white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 19)
                    .frame(height: 17)
                    .background(
                        isSelected ? Color.white : Color(red: 6 / 255, green: 24 / 255, blue: 38 / 255).opacity(0.72),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(isSelected ? badgeAccent : Color.white.opacity(0.55), lineWidth: isSelected ? 1.25 : 0.85)
                    )
            }
        }
        .shadow(color: Color.black.opacity(isSelected ? 0.24 : 0.16), radius: isSelected ? 6 : 3, y: 1.5)
        .contentShape(Capsule())
    }
}

#if DEBUG
#Preview("Map · World Pins") {
    @Previewable @State var period: MapPeriod = .allTime
    @Previewable @State var species: TurtleSpecies? = nil
    @Previewable @State var condition: TurtleCondition? = nil
    let world = DemoFixtures.worldSuperDataset

    MapPageView(
        turtles: world.turtles,
        sightings: world.sightings.filter {
            (species == nil || $0.species == species) && (condition == nil || $0.condition == condition)
        },
        selectedPeriod: $period,
        selectedSpecies: $species,
        selectedCondition: $condition,
        onReload: {},
        onSelect: { _ in }
    )
    .background(AdaColors.canvas)
    .environment(\.turtlePhotoLoader, PreviewFixtures.photoLoader)
    .frame(width: 1320, height: 840)
    .preferredColorScheme(.light)
}

#Preview("Map · Bali Local Pins") {
    @Previewable @State var period: MapPeriod = .allTime
    @Previewable @State var species: TurtleSpecies? = nil
    @Previewable @State var condition: TurtleCondition? = nil

    MapPageView(
        turtles: DemoFixtures.turtles,
        sightings: DemoFixtures.sightings.filter {
            (species == nil || $0.species == species) && (condition == nil || $0.condition == condition)
        },
        selectedPeriod: $period,
        selectedSpecies: $species,
        selectedCondition: $condition,
        onReload: {},
        onSelect: { _ in }
    )
    .background(AdaColors.canvas)
    .environment(\.turtlePhotoLoader, PreviewFixtures.photoLoader)
    .frame(width: 1320, height: 840)
    .preferredColorScheme(.light)
}
#endif
