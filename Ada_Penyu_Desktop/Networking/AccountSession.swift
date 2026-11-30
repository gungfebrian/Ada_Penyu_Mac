import Foundation

enum AuthError: LocalizedError {
    case invalidCredentials
    case custom(String)
    var errorDescription: String? {
        switch self {
        case .invalidCredentials: "Enter your email and password."
        case .custom(let message): message
        }
    }
}

struct TokenPair: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresIn: Int
    let refreshExpiresAt: Date
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", tokenType = "token_type"
        case expiresIn = "expires_in", refreshExpiresAt = "refresh_expires_at"
    }
}

enum AdaPenyuLinks {
    static let officialWebsiteURL = URL(string: "https://www.adapenyu.com")!
    static let officialWebsiteDisplay = "adapenyu.com"
}

enum UserRole: String, Decodable, Equatable {
    case owner
    case ranger
    case admin

    var isAdmin: Bool {
        self == .admin || self == .owner
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch raw {
        case "owner":
            self = .owner
        case "ranger":
            self = .ranger
        case "admin", "superadmin", "super_admin":
            self = .admin
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported user role: \(raw)"
            )
        }
    }
}

struct AppUser {
    let id: UUID
    let email: String
    let displayName: String
    let role: UserRole
    let organisationID: UUID?
    let organisationName: String

    var isAdmin: Bool { role.isAdmin }
}

struct AuthSession { let user: AppUser }

struct AccountDTO: Decodable {
    let id: UUID
    let organizationID: UUID
    let fullName: String
    let email: String
    let status: String
    let role: UserRole
    let pendingEmail: String?
    let isSelf: Bool
    let canRemove: Bool?
    enum CodingKeys: String, CodingKey {
        case id, email, status, role
        case organizationID = "organization_id", fullName = "full_name"
        case pendingEmail = "pending_email", isSelf = "is_self", canRemove = "can_remove"
    }
}

struct OrganizationDTO: Decodable {
    let id: UUID
    let name: String
    let email: String?
    let location: String?
    let ownerUserID: UUID
    let membersCount: Int?
    enum CodingKeys: String, CodingKey {
        case id, name, email, location
        case ownerUserID = "owner_user_id", membersCount = "members_count"
    }
}

enum CurrentAccountPolicy {
    static func session(account: AccountDTO, organization: OrganizationDTO) throws -> AuthSession {
        let roleMatchesOwner: Bool
        switch account.role {
        case .owner:
            roleMatchesOwner = (organization.ownerUserID == account.id)
        case .ranger:
            roleMatchesOwner = (organization.ownerUserID != account.id)
        case .admin:
            roleMatchesOwner = true
        }
        guard account.isSelf, account.status == "active", account.organizationID == organization.id,
              roleMatchesOwner else {
            throw AuthError.custom("The server returned an inconsistent account context.")
        }
        return AuthSession(user: AppUser(id: account.id, email: account.email, displayName: account.fullName,
            role: account.role, organisationID: organization.id, organisationName: organization.name))
    }
}
