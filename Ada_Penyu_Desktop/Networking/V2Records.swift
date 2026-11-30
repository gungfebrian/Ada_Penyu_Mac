import Foundation

struct V2Page<Value: Decodable>: Decodable {
    let items: [Value]
    let total: Int
    let limit: Int
    let offset: Int
}

struct IndividualDraft: Encodable {
    var id = UUID()
    let profileCode: String
    let name: String
    let species: String
    let sex: String
    let firstSeenAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, species, sex, profileCode = "profile_code", firstSeenAt = "first_seen_at"
    }

    func validate() throws {
        guard profileCode.count == 6, profileCode.utf8.allSatisfy({ (48...57).contains($0) }),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ["unknown", "male", "female"].contains(sex) else {
            throw APIError.validation("Enter a name, a six-digit profile code, sex, and first-seen date.")
        }
    }
}

typealias V2Photo = PhotoReference

struct V2Location: Decodable {
    let name: String
    let coordinates: Coordinates?
    struct Coordinates: Decodable { let latitude: Double; let longitude: Double }
    var coordinate: TurtleCoordinate? { coordinates.map { TurtleCoordinate(latitude: $0.latitude, longitude: $0.longitude) } }
}

struct V2Condition: Decodable {
    let status: String?
    let notes: String?
    let markings: [Marking]?
    struct Marking: Decodable {
        let id: UUID
        let region: String
        let kind: String
        let severity: String?
        let notes: String?
    }
}

struct V2BodySpot: Decodable {
    let id: UUID
    let region: String
    let surface: String
    let x: Double
    let y: Double
    let condition: String?
    let commensal: String?
    let notes: String?

    var kindLabel: String {
        let conditionLabel = condition == "other" ? "Other condition" : condition?.capitalized
        let commensalLabel = commensal == "other" ? "Other attachment" : commensal?.capitalized
        return [conditionLabel, commensalLabel].compactMap { $0 }.joined(separator: " · ")
    }

    var healthCondition: TurtleCondition? {
        condition == "fibropapilloma" ? .injured : TurtleCondition(apiValue: condition)
    }
}

struct V2LogPhoto: Decodable {
    let url: String
    let downloadURL: String?
    let markingId: UUID?
    let bodySpotId: UUID?
    enum CodingKeys: String, CodingKey {
        case url, downloadURL = "download_url", markingId = "marking_id", bodySpotId = "body_spot_id"
    }

    /// The bytes the desktop can actually fetch. A signed download URL wins
    /// over the stable object URL when both are present.
    var fetchPath: String {
        if let downloadURL {
            let trimmed = downloadURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return url.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct V2Sighting: Decodable {
    let id: UUID
    let observedAt: Date
    let event: Event
    let location: V2Location
    let condition: V2Condition?
    let measurements: Measurements?
    let notes: String?
    let photos: [V2LogPhoto]
    let bodySpots: [V2BodySpot]
    struct Event: Decodable { let type: String }
    struct Measurements: Decodable {
        let length: Double?
        let width: Double?
        let weight: Double?
        enum CodingKeys: String, CodingKey { case length = "carapace_length_cm", width = "carapace_width_cm", weight = "weight_kg" }
    }
    enum CodingKeys: String, CodingKey {
        case id, event, location, condition, measurements, notes, photos, observedAt = "observed_at", bodySpots = "body_spots"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        observedAt = try container.decode(Date.self, forKey: .observedAt)
        event = try container.decode(Event.self, forKey: .event)
        location = try container.decode(V2Location.self, forKey: .location)
        condition = try container.decodeIfPresent(V2Condition.self, forKey: .condition)
        measurements = try container.decodeIfPresent(Measurements.self, forKey: .measurements)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        photos = try container.decodeIfPresent([V2LogPhoto].self, forKey: .photos) ?? []
        bodySpots = try container.decodeIfPresent([V2BodySpot].self, forKey: .bodySpots) ?? []
    }

    var measurement: TurtleMeasurement? {
        guard let value = measurements, value.length != nil || value.width != nil || value.weight != nil else { return nil }
        return TurtleMeasurement(id: id.uuidString, date: APIFormatters.display.string(from: observedAt),
            length: value.length, width: value.width, weight: value.weight)
    }

    var logs: [TurtleLogSummary] {
        let date = APIFormatters.display.string(from: observedAt)
        let allPhotoPaths = photos.map(\.fetchPath).filter { !$0.isEmpty }
        let encounter = TurtleLogSummary(id: id.uuidString, date: date, location: location.name,
            status: event.type.replacingOccurrences(of: "_", with: " ").capitalized,
            condition: TurtleCondition(apiValue: condition?.status), notes: notes, coordinate: location.coordinate,
            sourceSightingID: id.uuidString, photoPaths: allPhotoPaths, observedAt: observedAt)
        let parts: [String: TurtleBodyPart] = ["head": .head, "carapace": .carapace, "plastron": .carapace,
            "front_flipper_left": .flipperLeft, "front_flipper_right": .flipperRight,
            "rear_flipper_left": .footLeft, "rear_flipper_right": .footRight, "tail": .tail]
        let spotLogs = bodySpots.compactMap { spot -> TurtleLogSummary? in
            guard let part = parts[spot.region], let surface = TurtleBodySurface(rawValue: spot.surface) else { return nil }
            let position = TurtleBodySpot(
                surface: surface, x: min(max(spot.x, 0), 1), y: min(max(spot.y, 0), 1),
                condition: spot.condition, commensal: spot.commensal
            )
            let attached = photos.filter { $0.bodySpotId == spot.id }.map(\.fetchPath).filter { !$0.isEmpty }
            return TurtleLogSummary(id: spot.id.uuidString, date: date, location: location.name,
                status: spot.kindLabel, condition: spot.healthCondition, notes: spot.notes,
                coordinate: location.coordinate, bodyPart: part, bodySpot: position,
                sourceSightingID: id.uuidString, photoPaths: attached, observedAt: observedAt)
        }
        let spotIDs = Set(spotLogs.map(\.id))
        let untagged = photos.filter { $0.markingId == nil && $0.bodySpotId == nil }
            .map(\.fetchPath).filter { !$0.isEmpty }
        // The encounter status stays on the sighting row. Each marking is tinted
        // from its own kind, and only inherits photos that were not tagged to a part.
        let legacyLogs = (condition?.markings ?? []).compactMap { marking -> TurtleLogSummary? in
            guard !spotIDs.contains(marking.id.uuidString), let part = parts[marking.region] else { return nil }
            let tagged = photos.filter { $0.markingId == marking.id }.map(\.fetchPath).filter { !$0.isEmpty }
            return TurtleLogSummary(id: marking.id.uuidString, date: date, location: location.name,
                status: marking.kind.replacingOccurrences(of: "_", with: " ").capitalized,
                condition: TurtleCondition(markingKind: marking.kind), notes: marking.notes,
                coordinate: location.coordinate, bodyPart: part, markingSeverity: marking.severity,
                sourceSightingID: id.uuidString,
                photoPaths: tagged.isEmpty ? untagged : tagged, observedAt: observedAt)
        }
        return [encounter] + spotLogs + legacyLogs
    }
}

struct V2Profile: Decodable {
    let id: UUID
    let name: String
    let species: String
    let profileCode: String
    let firstSeenAt: Date
    let identityPhotos: IdentityPhotos
    let summary: Summary
    struct IdentityPhotos: Decodable { let left: V2Photo?; let right: V2Photo? }
    struct Summary: Decodable {
        let totalSightings: Int
        let latestSighting: Preview?
        let lastRecordedCondition: RecordedCondition?
        struct RecordedCondition: Decodable { let status: String }
        struct Preview: Decodable {
            let observedAt: Date
            let location: V2Location
            enum CodingKeys: String, CodingKey { case location, observedAt = "observed_at" }
        }
        enum CodingKeys: String, CodingKey {
            case totalSightings = "total_sightings", latestSighting = "latest_sighting", lastRecordedCondition = "last_recorded_condition"
        }
    }
    enum CodingKeys: String, CodingKey {
        case id, name, species, summary, profileCode = "profile_code", firstSeenAt = "first_seen_at", identityPhotos = "identity_photos"
    }

    func turtle() -> Turtle {
        let latest = summary.latestSighting
        return Turtle(id: id.uuidString, species: TurtleSpecies(apiValue: species),
            location: latest?.location.name ?? "Not recorded",
            lastSeen: latest.map { APIFormatters.display.string(from: $0.observedAt) } ?? "Not recorded",
            sightings: summary.totalSightings,
            condition: TurtleCondition(apiValue: summary.lastRecordedCondition?.status) ?? .unknown,
            firstRecorded: APIFormatters.display.string(from: firstSeenAt), isFavorite: false,
            coordinate: latest?.location.coordinate, backendID: id,
            leftPhotoURL: identityPhotos.left?.url, rightPhotoURL: identityPhotos.right?.url,
            name: name.isEmpty ? profileCode : name, profileCode: profileCode)
    }
}
