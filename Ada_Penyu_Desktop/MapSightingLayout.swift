import MapKit

struct ViewportSightingSource: Identifiable {
    let id: String
    let coordinate: TurtleCoordinate
    let sightings: [Sighting]

    var count: Int { sightings.count }
}

/// Display-only grouping matching Mobile `ViewportSightingCluster`.
/// Original sightings and their coordinates stay unchanged.
struct ViewportSightingCluster: Identifiable {
    let members: [ViewportSightingSource]
    let coordinate: CLLocationCoordinate2D
    var isSpread = false

    var id: String {
        if members.count == 1 { return members[0].id }
        return "viewport-" + members.map(\.id).sorted().joined(separator: "|")
    }

    var sightings: [Sighting] { members.flatMap(\.sightings) }
    var count: Int { sightings.count }
    var isGroup: Bool { members.count > 1 }
}

/// Exact port of Mobile `ViewportSightingClustering`.
enum ViewportSightingClustering {
    /// A little larger than the 52 × 64 pt artwork to avoid overlapping shadows.
    static let separation = CGSize(width: 60, height: 72)

    static func makeClusters(
        from sources: [ViewportSightingSource],
        visibleRect: MKMapRect,
        viewport: CGSize
    ) -> [ViewportSightingCluster] {
        guard !sources.isEmpty else { return [] }
        guard viewport.width > 0, viewport.height > 0,
              visibleRect.size.width > 0, visibleRect.size.height > 0,
              visibleRect.size.width.isFinite, visibleRect.size.height.isFinite else {
            return sources.map { ViewportSightingCluster(members: [$0], coordinate: coordinate($0)) }
        }

        let xScale = visibleRect.width / viewport.width
        let yScale = visibleRect.height / viewport.height
        let points = sources.map { MKMapPoint(coordinate($0)) }

        // Exact duplicates remain separate, overlapping pins at every zoom.
        let identicalGroups = Dictionary(grouping: sources.indices, by: { sources[$0].coordinate })
            .values.filter { $0.count > 1 }
        let stackedIndices = Set(identicalGroups.flatMap { $0 })
        let stackedPins = identicalGroups.flatMap { indices in
            let ordered = indices.sorted { sources[$0].id < sources[$1].id }
            return ordered.enumerated().map { position, index in
                let offset = stackOffset(index: position, count: ordered.count)
                let point = MKMapPoint(
                    x: points[index].x + offset.x * xScale,
                    y: points[index].y + offset.y * yScale
                )
                return ViewportSightingCluster(members: [sources[index]], coordinate: point.coordinate, isSpread: true)
            }
        }

        var parents = Array(sources.indices)
        func root(_ value: Int) -> Int {
            var current = value
            while parents[current] != current {
                parents[current] = parents[parents[current]]
                current = parents[current]
            }
            return current
        }

        let worldWidth = MKMapSize.world.width
        let gridColumns = max(1, Int(ceil(worldWidth / xScale / separation.width)))
        func wrappedColumn(_ raw: Int) -> Int {
            let mod = raw % gridColumns
            return mod < 0 ? mod + gridColumns : mod
        }

        struct Cell: Hashable { let x: Int; let y: Int }
        var cells: [Cell: [Int]] = [:]
        for index in sources.indices where !stackedIndices.contains(index) {
            let point = points[index]
            let cellX = Int(floor(point.x / xScale / separation.width))
            let cellY = Int(floor(point.y / yScale / separation.height))
            let neighborColumns = gridColumns <= 3
                ? Array(0..<gridColumns)
                : [wrappedColumn(cellX - 1), wrappedColumn(cellX), wrappedColumn(cellX + 1)]

            for wrappedX in neighborColumns {
                for dy in -1...1 {
                    for other in cells[Cell(x: wrappedX, y: cellY + dy)] ?? [] {
                        let rawDX = abs(point.x - points[other].x)
                        let wrappedDX = min(rawDX, worldWidth - rawDX)
                        if wrappedDX / xScale < separation.width,
                           abs(point.y - points[other].y) / yScale < separation.height {
                            let a = root(index)
                            let b = root(other)
                            if a != b { parents[max(a, b)] = min(a, b) }
                        }
                    }
                }
            }
            cells[Cell(x: wrappedColumn(cellX), y: cellY), default: []].append(index)
        }

        let groups = Dictionary(grouping: sources.indices.filter { !stackedIndices.contains($0) }, by: root)
            .values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        let clusteredPins = groups.map { indices -> ViewportSightingCluster in
            let members = indices.map { sources[$0] }
            let groupPoints = indices.map { points[$0] }
            let center = meanMapPoint(groupPoints, worldWidth: worldWidth)
            return ViewportSightingCluster(members: members, coordinate: center.coordinate)
        }

        let sourceOrder = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($0.element.id, $0.offset) })
        return (clusteredPins + stackedPins).sorted {
            (sourceOrder[$0.members[0].id] ?? 0) < (sourceOrder[$1.members[0].id] ?? 0)
        }
    }

    /// Zoom at least twice as close; repeat taps keep drilling into dense groups.
    static func expansionRect(for group: ViewportSightingCluster, current: MKMapRect) -> MKMapRect {
        let points = group.members.map { MKMapPoint(coordinate($0)) }
        let x = points.map(\.x)
        let y = points.map(\.y)
        let center = MKMapPoint(x: (x.min()! + x.max()!) / 2, y: (y.min()! + y.max()!) / 2)
        let width = min(current.width * 0.5, max((x.max()! - x.min()!) * 2.5, current.width * 0.2, 1))
        let height = min(current.height * 0.5, max((y.max()! - y.min()!) * 2.5, current.height * 0.2, 1))
        return MKMapRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    static func mapRect(for region: MKCoordinateRegion) -> MKMapRect {
        let clampedLatSpan = min(170.0, max(0.0, region.span.latitudeDelta.isFinite ? region.span.latitudeDelta : 0.25))
        let clampedLonSpan = min(360.0, max(0.0, region.span.longitudeDelta.isFinite ? region.span.longitudeDelta : 0.32))
        let northWest = MKMapPoint(CLLocationCoordinate2D(
            latitude: min(85, region.center.latitude + clampedLatSpan / 2),
            longitude: region.center.longitude - clampedLonSpan / 2
        ))
        let southEast = MKMapPoint(CLLocationCoordinate2D(
            latitude: max(-85, region.center.latitude - clampedLatSpan / 2),
            longitude: region.center.longitude + clampedLonSpan / 2
        ))
        let worldWidth = MKMapSize.world.width
        let rawWidth = southEast.x - northWest.x
        let width = rawWidth > 0 ? rawWidth : max(1, worldWidth * clampedLonSpan / 360.0)
        return MKMapRect(
            x: northWest.x,
            y: northWest.y,
            width: max(1, width),
            height: max(1, southEast.y - northWest.y)
        )
    }

    /// Aspect-fitted `MKMapRect` matching MapKit's viewport framing for a region.
    static func mapRect(for region: MKCoordinateRegion, viewport: CGSize) -> MKMapRect {
        let base = mapRect(for: region)
        guard viewport.width > 0, viewport.height > 0, viewport.width.isFinite, viewport.height.isFinite else {
            return base
        }
        let targetAspect = Double(viewport.width) / Double(viewport.height)
        let baseAspect = base.width / base.height
        let fittedWidth: Double
        let fittedHeight: Double
        if baseAspect < targetAspect {
            fittedHeight = base.height
            fittedWidth = min(MKMapSize.world.width, base.height * targetAspect)
        } else {
            fittedWidth = base.width
            fittedHeight = base.width / targetAspect
        }
        return MKMapRect(
            x: base.midX - fittedWidth / 2,
            y: base.midY - fittedHeight / 2,
            width: max(1, fittedWidth),
            height: max(1, fittedHeight)
        )
    }

    private static func coordinate(_ source: ViewportSightingSource) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: source.coordinate.latitude, longitude: source.coordinate.longitude)
    }

    private static func meanMapPoint(_ points: [MKMapPoint], worldWidth: Double) -> MKMapPoint {
        guard let anchor = points.first else { return MKMapPoint() }
        var sumX = 0.0
        var sumY = 0.0
        for point in points {
            var dx = point.x - anchor.x
            if dx > worldWidth / 2 { dx -= worldWidth }
            if dx < -worldWidth / 2 { dx += worldWidth }
            sumX += anchor.x + dx
            sumY += point.y
        }
        var meanX = (sumX / Double(points.count)).truncatingRemainder(dividingBy: worldWidth)
        if meanX < 0 { meanX += worldWidth }
        return MKMapPoint(x: meanX, y: sumY / Double(points.count))
    }

    /// A compact diagonal stack: enough offset to expose the neighbouring pin,
    /// with no connector and no change to the sighting's original coordinates.
    private static func stackOffset(index: Int, count: Int) -> CGPoint {
        let centeredIndex = Double(index) - Double(count - 1) / 2
        let step = min(12, 40 / Double(max(1, count - 1)))
        return CGPoint(x: centeredIndex * step, y: -centeredIndex * step / 4)
    }
}

/// Presentation over the sightings returned for the current filters.
enum MapSightingLayout {
    struct Location: Identifiable {
        let coordinate: TurtleCoordinate
        let sightings: [Sighting]
        var id: TurtleCoordinate { coordinate }
        var mapCoordinate: CLLocationCoordinate2D {
            .init(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
    }

    struct Country: Identifiable {
        let label: String
        let sightings: [Sighting]
        let anchor: CLLocationCoordinate2D
        let region: MKCoordinateRegion
        var id: String { label }
        var turtleCount: Int { Set(sightings.map(\.turtleID)).count }
    }

    struct Cluster: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let sightings: [Sighting]
        let distinctLocationCount: Int

        var count: Int { sightings.count }
        var uniqueTurtleCount: Int { Set(sightings.map(\.turtleID)).count }
        var primarySighting: Sighting { sightings[0] }
        var isGroup: Bool { distinctLocationCount > 1 }
        var isMerged: Bool { isGroup }

        var coordinateSpan: MKCoordinateSpan {
            let latitudes = sightings.map(\.coordinate.latitude)
            let longitudes = sightings.map(\.coordinate.longitude)
            guard let minLat = latitudes.min(), let maxLat = latitudes.max(),
                  let minLon = longitudes.min(), let maxLon = longitudes.max() else {
                return .init(latitudeDelta: 0, longitudeDelta: 0)
            }
            let rawLonDelta = maxLon - minLon
            let wrappedLonDelta: Double
            if rawLonDelta > 180 {
                let shifted = longitudes.map { $0 < 0 ? $0 + 360 : $0 }
                wrappedLonDelta = (shifted.max() ?? maxLon) - (shifted.min() ?? minLon)
            } else {
                wrappedLonDelta = rawLonDelta
            }
            return .init(latitudeDelta: maxLat - minLat, longitudeDelta: wrappedLonDelta)
        }

        /// True when sightings span distinct coordinates far enough apart to split on zoom-in (~3 m).
        var canSplit: Bool {
            let span = coordinateSpan
            return span.latitudeDelta > 0.00003 || span.longitudeDelta > 0.00003
        }
    }

    static let defaultRegion = MKCoordinateRegion(
        center: .init(latitude: -8.72, longitude: 115.20),
        span: .init(latitudeDelta: 0.25, longitudeDelta: 0.32)
    )

    static func showsCountryMarkers(in region: MKCoordinateRegion) -> Bool {
        let latitudeScale = cos(region.center.latitude * .pi / 180)
        return region.span.latitudeDelta > 2.2 || region.span.longitudeDelta * latitudeScale > 3.4
    }

    static func locations(for sightings: [Sighting]) -> [Location] {
        let valid = sightings.filter { isValid($0.coordinate) }
        let groups = Dictionary(grouping: valid, by: \.coordinate)
        var seen = Set<TurtleCoordinate>()
        return valid.compactMap { sighting in
            let coordinate = sighting.coordinate
            guard seen.insert(coordinate).inserted, let records = groups[coordinate] else { return nil }
            return Location(coordinate: coordinate, sightings: records)
        }
    }

    static func clusters(
        for sightings: [Sighting],
        visibleRect: MKMapRect,
        viewport: CGSize = CGSize(width: 900, height: 640)
    ) -> [Cluster] {
        let atomicLocations = locations(for: sightings)
        guard !atomicLocations.isEmpty else { return [] }

        let sources = atomicLocations.map { location in
            ViewportSightingSource(
                id: "loc-\(location.coordinate.latitude)-\(location.coordinate.longitude)",
                coordinate: location.coordinate,
                sightings: location.sightings
            )
        }
        let safeViewport = (viewport.width > 0 && viewport.height > 0 && viewport.width.isFinite && viewport.height.isFinite)
            ? viewport
            : CGSize(width: 900, height: 640)
        let grouped = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: visibleRect,
            viewport: safeViewport
        )
        return grouped.map { cluster in
            Cluster(
                id: cluster.id,
                coordinate: cluster.coordinate,
                sightings: cluster.sightings,
                distinctLocationCount: cluster.members.count
            )
        }
    }

    static func clusters(
        for sightings: [Sighting],
        in region: MKCoordinateRegion,
        mapSize: CGSize = CGSize(width: 900, height: 640)
    ) -> [Cluster] {
        let safeViewport = (mapSize.width > 0 && mapSize.height > 0 && mapSize.width.isFinite && mapSize.height.isFinite)
            ? mapSize
            : CGSize(width: 900, height: 640)
        let visibleRect = ViewportSightingClustering.mapRect(for: region, viewport: safeViewport)
        return clusters(for: sightings, visibleRect: visibleRect, viewport: safeViewport)
    }

    static func countries(for sightings: [Sighting]) -> [Country] {
        var groups: [String: [Sighting]] = [:]
        for sighting in sightings {
            guard isValid(sighting.coordinate), let label = countryName(for: sighting) else { continue }
            groups[label, default: []].append(sighting)
        }
        return groups.map { label, records in
            let region = region(containing: records)
            // Keep the marker on an actual observed location even for an archipelago.
            let nearest = records.min {
                distance(from: region.center, to: $0.coordinate) < distance(from: region.center, to: $1.coordinate)
            }
            let anchor = nearest.map {
                CLLocationCoordinate2D(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
            } ?? region.center
            return Country(label: label, sightings: records, anchor: anchor, region: region)
        }.sorted { $0.label < $1.label }
    }

    static func region(containing sightings: [Sighting], minimumSpan: Double = 0.08) -> MKCoordinateRegion {
        let coordinates = sightings.map(\.coordinate).filter { isValid($0) }
        guard let south = coordinates.map(\.latitude).min(), let north = coordinates.map(\.latitude).max() else {
            return defaultRegion
        }

        // Cut the longitude circle at its largest empty arc, so observations on
        // either side of the date line fit into a single local view.
        let longitudes = coordinates.map { $0.longitude < 0 ? $0.longitude + 360 : $0.longitude }.sorted()
        var largestGap = -Double.infinity
        var first = longitudes[0]
        for index in longitudes.indices {
            let nextIndex = (index + 1) % longitudes.count
            let next = longitudes[nextIndex] + (nextIndex == 0 ? 360 : 0)
            let gap = next - longitudes[index]
            if gap > largestGap {
                largestGap = gap
                first = longitudes[nextIndex]
            }
        }
        let longitudeWidth = 360 - largestGap
        let longitudeCenter = (first + longitudeWidth / 2).truncatingRemainder(dividingBy: 360)
        return MKCoordinateRegion(
            center: .init(latitude: (south + north) / 2, longitude: longitudeCenter > 180 ? longitudeCenter - 360 : longitudeCenter),
            span: .init(latitudeDelta: min(170, max((north - south) * 1.42, minimumSpan)),
                        longitudeDelta: min(360, max(longitudeWidth * 1.42, minimumSpan)))
        )
    }

    private static let countryLabels: [String: String] = {
        let english = Locale(identifier: "en_US")
        return Locale.Region.isoRegions.reduce(into: [:]) { labels, region in
            if let name = english.localizedString(forRegionCode: region.identifier) {
                labels[name.lowercased()] = name
            }
        }
    }()

    private static let baliSiteNames: Set<String> = [
        "bali", "kuta beach", "nusa dua reef", "serangan island", "serangan coast", "serangan reef",
        "sanur flats", "sanur reef", "pantai timur", "jimbaran bay", "legian beach", "tuban beach",
        "nusa penida", "crystal bay",
    ]

    private static func countryName(for sighting: Sighting) -> String? {
        let names = sighting.location.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if let suffix = names.last, let country = countryLabels[suffix] { return country }

        // Existing Bali and Indian Ocean fixtures use these local names without
        // a country suffix. The coordinate check avoids matching another site
        // sharing a short name. All other sites remain individual markers.
        let coordinate = sighting.coordinate
        if (-9.1 ... -7.8).contains(coordinate.latitude), (114.3...115.9).contains(coordinate.longitude),
           !baliSiteNames.isDisjoint(with: names) {
            return "Indonesia"
        }
        if (8...14).contains(coordinate.latitude), (71...75).contains(coordinate.longitude),
           names.contains("lakshadweep") {
            return "India"
        }
        return nil
    }

    private static func isValid(_ coordinate: TurtleCoordinate) -> Bool {
        coordinate.latitude.isFinite
            && coordinate.longitude.isFinite
            && CLLocationCoordinate2DIsValid(.init(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    private static func distance(from center: CLLocationCoordinate2D, to coordinate: TurtleCoordinate) -> Double {
        let longitude = abs(center.longitude - coordinate.longitude)
        return hypot(center.latitude - coordinate.latitude, min(longitude, 360 - longitude))
    }
}
