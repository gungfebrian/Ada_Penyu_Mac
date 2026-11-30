import MapKit
import XCTest
@testable import Ada_Penyu_Desktop

@MainActor
final class MapSightingLayoutTests: XCTestCase {
    func testLocalMapKeepsEveryDistinctSightingLocationWithALargeResultSet() {
        let items = (0..<60).map { index in
            sighting("reef-\(index)", location: "Sanur Reef", latitude: -8.7, longitude: 115 + Double(index) * 0.001)
        }
        let localRegion = MKCoordinateRegion(
            center: .init(latitude: -8.7, longitude: 115.2),
            span: .init(latitudeDelta: 0.15, longitudeDelta: 0.3)
        )

        XCTAssertFalse(MapSightingLayout.showsCountryMarkers(in: localRegion))
        XCTAssertEqual(MapSightingLayout.locations(for: items).count, 60)
    }

    func testZoomedOutCountriesGroupSeparateIslandsAndKeepUnknownSitesSeparate() {
        let items = [
            sighting("bali", location: "Sanur Reef", latitude: -8.69, longitude: 115.27),
            sighting("misool", location: "Misool, Raja Ampat, Indonesia", latitude: -1.915, longitude: 130.145),
            sighting("malaysia", location: "Sipadan, Sabah, Malaysia", latitude: 4.115, longitude: 118.628),
            sighting("unknown", location: "Unnamed offshore station", latitude: 4.116, longitude: 118.63),
        ]

        let groups = MapSightingLayout.countries(for: items)
        XCTAssertEqual(groups.map(\.label), ["Indonesia", "Malaysia"])
        XCTAssertEqual(Set(groups.first?.sightings.map(\.id) ?? []), ["bali", "misool"])
        XCTAssertEqual(groups.last?.sightings.map(\.id), ["malaysia"])
        XCTAssertTrue(MapSightingLayout.showsCountryMarkers(in: MapSightingLayout.region(containing: items)))
    }

    func testDistinctTurtlesAndRepeatedEncountersAtIdenticalCoordinatesStayReachable() {
        let items = [
            sighting("first", turtle: "X", location: "Reef"),
            sighting("second", turtle: "Y", location: "Reef"),
            sighting("previous", turtle: "X", location: "Reef"),
        ]

        let locations = MapSightingLayout.locations(for: items)
        XCTAssertEqual(locations.count, 1)
        XCTAssertEqual(locations.first?.sightings.map(\.id), ["first", "second", "previous"])
    }

    func testFitUsesShortLongitudeSpanAcrossDateLine() {
        let items = [
            sighting("east", location: "East station", latitude: -16, longitude: 179.5),
            sighting("west", location: "West station", latitude: -16, longitude: -179.5),
        ]

        let region = MapSightingLayout.region(containing: items)
        XCTAssertEqual(abs(region.center.longitude), 180, accuracy: 0.0001)
        XCTAssertLessThan(region.span.longitudeDelta, 2)
    }

    func testZoomedOutBaliReefPinsMergeIntoSingleNumberedCluster() {
        let items = [
            sighting("kuta", turtle: "T1", location: "Kuta Beach", latitude: -8.7180, longitude: 115.1690),
            sighting("sanur-1", turtle: "T2", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("sanur-2", turtle: "T3", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("penida", turtle: "T4", location: "Nusa Penida", latitude: -8.7280, longitude: 115.5440),
        ]
        let zoomedOutRegion = MKCoordinateRegion(
            center: .init(latitude: -8.71, longitude: 115.30),
            span: .init(latitudeDelta: 3.5, longitudeDelta: 3.5)
        )

        let clusters = MapSightingLayout.clusters(for: items, in: zoomedOutRegion)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters.first?.count, 4)
        XCTAssertEqual(clusters.first?.uniqueTurtleCount, 4)
        XCTAssertEqual(clusters.first?.distinctLocationCount, 3)
        XCTAssertEqual(clusters.first?.isGroup, true)
        XCTAssertEqual(clusters.first?.isMerged, true)
        XCTAssertEqual(clusters.first?.canSplit, true)
    }

    func testZoomedInBaliReefPinsSplitIntoSeparateClusters() {
        let items = [
            sighting("kuta", turtle: "T1", location: "Kuta Beach", latitude: -8.7180, longitude: 115.1690),
            sighting("sanur-1", turtle: "T2", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("sanur-2", turtle: "T3", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("penida", turtle: "T4", location: "Nusa Penida", latitude: -8.7280, longitude: 115.5440),
        ]
        let zoomedInRegion = MKCoordinateRegion(
            center: .init(latitude: -8.71, longitude: 115.30),
            span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )

        let clusters = MapSightingLayout.clusters(for: items, in: zoomedInRegion)
        XCTAssertEqual(clusters.count, 3)
        XCTAssertTrue(clusters.allSatisfy { !$0.isGroup && !$0.isMerged })
        XCTAssertEqual(clusters.map(\.count), [1, 2, 1])
    }

    func testExactSameCoordinateSightingsStayGroupedAtMaxZoom() {
        let items = [
            sighting("first", turtle: "X", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("second", turtle: "Y", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
            sighting("repeat", turtle: "X", location: "Sanur Reef", latitude: -8.6870, longitude: 115.2620),
        ]
        let maxZoomRegion = MKCoordinateRegion(
            center: .init(latitude: -8.6870, longitude: 115.2620),
            span: .init(latitudeDelta: 0.0002, longitudeDelta: 0.0002)
        )

        let clusters = MapSightingLayout.clusters(for: items, in: maxZoomRegion)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters.first?.count, 3)
        XCTAssertEqual(clusters.first?.distinctLocationCount, 1)
        XCTAssertEqual(clusters.first?.isGroup, false)
        XCTAssertEqual(clusters.first?.isMerged, false)
        XCTAssertEqual(clusters.first?.canSplit, false)
    }

    func testClusteringIgnoresInvalidCoordinatesSafely() {
        let items = [
            sighting("valid-1", location: "Kuta", latitude: -8.7180, longitude: 115.1690),
            sighting("nan", location: "Broken NaN", latitude: .nan, longitude: 115.2),
            sighting("inf", location: "Broken Inf", latitude: -8.7, longitude: .infinity),
            sighting("out-of-range", location: "Out of bounds", latitude: 95.0, longitude: 115.2),
            sighting("valid-2", location: "Sanur", latitude: -8.6870, longitude: 115.2620),
        ]
        let region = MKCoordinateRegion(
            center: .init(latitude: -8.70, longitude: 115.21),
            span: .init(latitudeDelta: 2.5, longitudeDelta: 2.5)
        )

        let clusters = MapSightingLayout.clusters(for: items, in: region)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters.first?.sightings.map(\.id), ["valid-1", "valid-2"])
        XCTAssertTrue(clusters.first?.coordinate.latitude.isFinite == true)
        XCTAssertTrue(clusters.first?.coordinate.longitude.isFinite == true)
        XCTAssertTrue(MapSightingLayout.clusters(for: [], in: region).isEmpty)
    }

    func testClusteringAcrossDateLineMergesWithWrappedCentroid() {
        let items = [
            sighting("east", location: "East station", latitude: -16.0, longitude: 179.5),
            sighting("west", location: "West station", latitude: -16.0, longitude: -179.5),
        ]
        let wideRegion = MKCoordinateRegion(
            center: .init(latitude: -16.0, longitude: 180.0),
            span: .init(latitudeDelta: 25.0, longitudeDelta: 25.0)
        )

        let clusters = MapSightingLayout.clusters(for: items, in: wideRegion)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters.first?.count, 2)
        XCTAssertEqual(clusters.first?.canSplit, true)
        XCTAssertEqual(abs(clusters.first?.coordinate.longitude ?? 0), 180, accuracy: 0.001)
    }

    // MARK: - Mobile ViewportSightingClustering parity

    private let mobileViewport = CGSize(width: 390, height: 844)
    private let mobileCenter = MKMapPoint(CLLocationCoordinate2D(latitude: -8.72, longitude: 115.17))

    func testViewportNearbyPinsBecomeOneNumberedGroupAndSeparateWithZoom() {
        let sources = [viewportSource("a", xOffset: -100), viewportSource("b"), viewportSource("c", xOffset: 100)]
        let distant = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 100_000),
            viewport: mobileViewport
        )
        XCTAssertEqual(distant.count, 1)
        XCTAssertEqual(distant[0].count, 3)
        XCTAssertTrue(distant[0].isGroup)

        let close = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 400),
            viewport: mobileViewport
        )
        XCTAssertEqual(close.count, 3)
        XCTAssertTrue(close.allSatisfy { !$0.isGroup })
        XCTAssertEqual(Set(close.flatMap(\.sightings).map(\.id)), Set(sources.flatMap(\.sightings).map(\.id)))
    }

    func testViewportIdenticalCoordinatesStayAsOverlappingUnnumberedPinsAtEveryZoom() {
        let sources = [viewportSource("a"), viewportSource("b"), viewportSource("c")]
        let distant = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 100_000),
            viewport: mobileViewport
        )
        XCTAssertEqual(distant.count, 3)
        XCTAssertTrue(distant.allSatisfy { !$0.isGroup && $0.count == 1 && $0.isSpread })
        let projected = distant.map { MKMapPoint($0.coordinate).x }
        let stackWidth = (projected.max()! - projected.min()!) / viewportRect(width: 100_000).width * mobileViewport.width
        XCTAssertLessThan(stackWidth, 52)

        let close = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 1_000),
            viewport: mobileViewport
        )
        XCTAssertEqual(close.count, 3)
        XCTAssertTrue(close.allSatisfy(\.isSpread))
        XCTAssertEqual(Set(close.map { $0.coordinate.longitude }).count, 3)
        for pin in close {
            XCTAssertEqual(pin.members[0].coordinate.latitude, mobileCenter.coordinate.latitude, accuracy: 0.000001)
            XCTAssertEqual(pin.members[0].sightings[0].coordinate.longitude, mobileCenter.coordinate.longitude)
        }
    }

    func testViewportExactDuplicatesAreNotAbsorbedIntoNearbyNumberedGroups() {
        let sources = [
            viewportSource("same-a"),
            viewportSource("same-b"),
            viewportSource("near-a", xOffset: 100),
            viewportSource("near-b", xOffset: 200),
        ]
        let pins = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 100_000),
            viewport: mobileViewport
        )
        let stack = pins.filter(\.isSpread)
        XCTAssertEqual(Set(stack.map(\.id)), ["same-a", "same-b"])
        XCTAssertTrue(stack.allSatisfy { !$0.isGroup && $0.count == 1 })
        XCTAssertEqual(pins.first(where: \.isGroup)?.count, 2)
        XCTAssertEqual(pins.flatMap(\.sightings).count, 4)
    }

    func testViewportGroupIdentityDoesNotChangeWhenPanningOrInputOrderChanges() {
        let sources = [viewportSource("a"), viewportSource("b", xOffset: 20)]
        let original = ViewportSightingClustering.makeClusters(
            from: sources,
            visibleRect: viewportRect(width: 100_000),
            viewport: mobileViewport
        )
        let moved = ViewportSightingClustering.makeClusters(
            from: Array(sources.reversed()),
            visibleRect: viewportRect(width: 100_000).offsetBy(dx: 500, dy: 1_000),
            viewport: mobileViewport
        )
        XCTAssertEqual(original.map(\.id), moved.map(\.id))
        XCTAssertEqual(original[0].count, moved[0].count)
    }

    func testViewportEmptyDataAndInvalidViewportDoNotInventOrLoseSightings() {
        XCTAssertTrue(
            ViewportSightingClustering.makeClusters(
                from: [],
                visibleRect: viewportRect(width: 1_000),
                viewport: mobileViewport
            ).isEmpty
        )
        let sources = [viewportSource("a"), viewportSource("b")]
        let pins = ViewportSightingClustering.makeClusters(from: sources, visibleRect: .null, viewport: .zero)
        XCTAssertEqual(pins.count, 2)
        XCTAssertEqual(pins.flatMap(\.sightings).count, 2)
    }

    func testViewportTappingGroupProducesCloserCameraRect() throws {
        let current = viewportRect(width: 100_000)
        let sources = [viewportSource("a"), viewportSource("b", xOffset: 100)]
        let group = try XCTUnwrap(
            ViewportSightingClustering.makeClusters(from: sources, visibleRect: current, viewport: mobileViewport).first
        )
        let closer = ViewportSightingClustering.expansionRect(for: group, current: current)
        XCTAssertLessThan(closer.width, current.width)
        XCTAssertLessThan(closer.height, current.height)
        XCTAssertTrue(closer.contains(mobileCenter))
    }

    private func viewportRect(width: Double) -> MKMapRect {
        MKMapRect(x: mobileCenter.x - width / 2, y: mobileCenter.y - width, width: width, height: width * 2)
    }

    private func viewportSource(_ id: String, xOffset: Double = 0) -> ViewportSightingSource {
        let coordinate = MKMapPoint(x: mobileCenter.x + xOffset, y: mobileCenter.y).coordinate
        let point = TurtleCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let record = sighting(id, location: "Kuta", latitude: point.latitude, longitude: point.longitude)
        return ViewportSightingSource(id: id, coordinate: point, sightings: [record])
    }

    private func sighting(
        _ id: String, turtle: String? = nil, location: String,
        latitude: Double = -8.69, longitude: Double = 115.27
    ) -> Sighting {
        Sighting(
            id: id, turtleID: turtle ?? id, species: .green, location: location,
            date: "01 Nov 2026", condition: .unknown,
            coordinate: .init(latitude: latitude, longitude: longitude)
        )
    }
}
