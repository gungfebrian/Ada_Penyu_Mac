import AppKit
import SwiftUI
import XCTest
@testable import Ada_Penyu_Desktop

final class SidebarAccountTests: XCTestCase {
    func testAccountMenuListsActionsWithoutDataSource() {
        let model = SidebarAccountMenuModel()
        model.onSignOut = {}
        model.onOpenAuthSettings = {}

        let menu = model.makeMenu()
        let titles = menu.items.map(\.title)
        XCTAssertFalse(titles.contains("Demo mode"))
        XCTAssertFalse(titles.contains("Live API"))
        XCTAssertTrue(titles.contains("Sign Out"))
    }

    @MainActor
    func testAccountRowKeepsTheNameVisible() {
        let host = NSHostingView(rootView: accountSidebar)
        host.frame = NSRect(x: 0, y: 0, width: 253, height: 720)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 253, height: 720),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        let account = findViews(named: "SidebarAccountMenuHost", in: host)
        XCTAssertEqual(account.count, 1, viewTree(host))
        XCTAssertGreaterThan(account[0].frame.width, 180, viewTree(host))
        XCTAssertGreaterThan(account[0].frame.height, 40, viewTree(host))

        let label = account[0].accessibilityLabel() ?? ""
        XCTAssertTrue(label.contains("Amina Saleh"), label)
        XCTAssertTrue(label.contains("amina@example.com"), label)
        XCTAssertTrue(label.contains("Sea Turtle Group · Live"), label)

        let local = NSPoint(x: account[0].bounds.midX, y: account[0].bounds.midY)
        let inSuper = account[0].convert(local, to: account[0].superview)
        XCTAssertTrue(account[0].hitTest(inSuper) === account[0])
        XCTAssertTrue(findViews(named: "SwiftUIPopupButton", in: host).isEmpty, viewTree(host))
    }

    @MainActor
    func testCollapsedSidebarFitsWithinCollapsedRailWidth() {
        let collapsedSidebar = SidebarView(
            selection: .constant(.dashboard),
            selectedCondition: .constant(nil),
            favoriteCount: 2,
            selectedSpecies: nil,
            onSelectSpecies: { _ in },
            accountName: "Amina Saleh",
            accountEmail: "amina@example.com",
            accountOrganization: "Sea Turtle Group",
            isCollapsed: true
        )
        let host = NSHostingView(rootView: collapsedSidebar)
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 720)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 720),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))

        let account = findViews(named: "SidebarAccountMenuHost", in: host)
        XCTAssertEqual(account.count, 1, viewTree(host))
        XCTAssertLessThanOrEqual(account[0].frame.width, AdaLayout.collapsedSidebarWidth, viewTree(host))
        XCTAssertGreaterThanOrEqual(account[0].frame.height, 44, viewTree(host))
    }

    func testPrimarySidebarIncludesSavedAndHighlightsSightingsUnderOverview() {
        XCTAssertEqual(AppSection.favorites.title, "Saved")
        XCTAssertEqual(AppSection.favorites.icon, "bookmark")
        XCTAssertEqual(
            SidebarView.primarySections,
            [.dashboard, .map, .individuals, .favorites, .scientistReview]
        )

        XCTAssertTrue(SidebarView.isSectionHighlighted(.favorites, for: .favorites))
        XCTAssertFalse(SidebarView.isSectionHighlighted(.individuals, for: .favorites))
        XCTAssertTrue(SidebarView.isSectionHighlighted(.dashboard, for: .sightings))
        XCTAssertFalse(SidebarView.isSectionHighlighted(.individuals, for: .sightings))
    }

    func testUserRoleDecodesAdminSuperadminOwnerAndRangerCaseInsensitively() throws {
        let decoder = JSONDecoder()
        let owner = try decoder.decode(UserRole.self, from: Data("\"OWNER\"".utf8))
        let admin = try decoder.decode(UserRole.self, from: Data("\"Admin\"".utf8))
        let superAdmin = try decoder.decode(UserRole.self, from: Data("\"superadmin\"".utf8))
        let superAdminUnderscore = try decoder.decode(UserRole.self, from: Data("\"super_admin\"".utf8))
        let ranger = try decoder.decode(UserRole.self, from: Data("\"ranger\"".utf8))

        XCTAssertEqual(owner, .owner)
        XCTAssertTrue(owner.isAdmin)
        XCTAssertEqual(admin, .admin)
        XCTAssertTrue(admin.isAdmin)
        XCTAssertEqual(superAdmin, .admin)
        XCTAssertEqual(superAdminUnderscore, .admin)
        XCTAssertEqual(ranger, .ranger)
        XCTAssertFalse(ranger.isAdmin)

        let orgID = UUID()
        let ownerID = UUID()
        let adminID = UUID()
        let org = OrganizationDTO(id: orgID, name: "Bali Turtle Watch", email: nil, location: nil, ownerUserID: ownerID, membersCount: 3)

        let adminAccount = AccountDTO(
            id: adminID, organizationID: orgID, fullName: "Made Admin", email: "admin@example.test",
            status: "active", role: .admin, pendingEmail: nil, isSelf: true, canRemove: false
        )
        let adminSession = try CurrentAccountPolicy.session(account: adminAccount, organization: org)
        XCTAssertTrue(adminSession.user.isAdmin)
        XCTAssertEqual(adminSession.user.role, .admin)

        let inconsistentRanger = AccountDTO(
            id: ownerID, organizationID: orgID, fullName: "Bad Ranger", email: "ranger@example.test",
            status: "active", role: .ranger, pendingEmail: nil, isSelf: true, canRemove: false
        )
        XCTAssertThrowsError(try CurrentAccountPolicy.session(account: inconsistentRanger, organization: org))
    }

    @MainActor
    func testDemoWorkspaceManagementIsRestrictedToAdminsAndPreservesLiveSession() async throws {
        defer {
            BackendStub.handler = nil
            BackendStub.responseDelay = nil
        }

        // 1. Logged-out store cannot manage Demo workspace
        let loggedOut = AppStore(client: makeKeyTestClient())
        XCTAssertFalse(loggedOut.canManageDemoWorkspace)
        XCTAssertFalse(loggedOut.setAdminDemoWorkspaceEnabled(true))
        XCTAssertFalse(loggedOut.isDemoBypassActive)

        // 2. Ranger live session cannot manage Demo workspace
        let rangerClient = try await makeAuthenticatedClient(
            userID: "20000000-0000-4000-8000-000000000002",
            ownerID: APIFixtures.userID,
            role: "ranger",
            fullName: "Wayan Ranger",
            email: "ranger@example.test"
        )
        let rangerStore = AppStore(client: rangerClient)
        XCTAssertTrue(rangerStore.isAuthenticated)
        XCTAssertTrue(rangerStore.isLiveRanger)
        XCTAssertFalse(rangerStore.canManageDemoWorkspace)
        XCTAssertFalse(rangerStore.setAdminDemoWorkspaceEnabled(true))
        XCTAssertFalse(rangerStore.isDemoBypassActive)

        // 3. Admin ("superadmin") live session can toggle Demo ON and back OFF while keeping live session
        let adminClient = try await makeAuthenticatedClient(
            userID: "20000000-0000-4000-8000-000000000003",
            ownerID: APIFixtures.userID,
            role: "superadmin",
            fullName: "Nadia Admin",
            email: "admin@example.test"
        )
        let adminStore = AppStore(client: adminClient)
        XCTAssertTrue(adminStore.isAuthenticated)
        XCTAssertTrue(adminStore.isLiveAdmin)
        XCTAssertTrue(adminStore.canManageDemoWorkspace)
        XCTAssertFalse(adminStore.isDemoBypassActive)

        XCTAssertTrue(adminStore.setAdminDemoWorkspaceEnabled(true, persona: .worldSuperNetwork))
        XCTAssertTrue(adminStore.isDemoBypassActive)
        XCTAssertTrue(adminStore.canManageDemoWorkspace)
        XCTAssertEqual(adminStore.demoPersona, .worldSuperNetwork)

        // Exiting Demo restores the live admin session without forcing re-login
        XCTAssertTrue(adminStore.setAdminDemoWorkspaceEnabled(false))
        XCTAssertFalse(adminStore.isDemoBypassActive)
        XCTAssertTrue(adminStore.isAuthenticated)
        XCTAssertTrue(adminStore.canManageDemoWorkspace)
        XCTAssertEqual(adminStore.authEmail, "admin@example.test")
        XCTAssertEqual(adminStore.accountName, "Nadia Admin")
    }

    @MainActor
    func testAccountPhotoDownsamplesCenterCropsPersistsPerAccountAndRemoves() async throws {
        defer {
            BackendStub.handler = nil
            BackendStub.responseDelay = nil
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("adapenyu-avatar-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let client = try await makeAuthenticatedClient(
            userID: APIFixtures.userID,
            ownerID: APIFixtures.userID,
            role: "owner",
            fullName: "Amina Owner",
            email: "amina@example.test"
        )
        let store = AppStore(client: client, avatarStorageDirectory: tempDir)
        XCTAssertNil(store.accountAvatarImage)

        // Reject invalid bytes
        XCTAssertThrowsError(try store.setAccountPhotoData(Data("not-an-image".utf8)))

        // Rectangular 600x300 PNG downsamples & center-crops to 256x256 PNG on disk
        let samplePNG = makeSolidPNGData(width: 600, height: 300)
        try store.setAccountPhotoData(samplePNG)
        XCTAssertNotNil(store.accountAvatarImage)

        let avatarStore = AccountAvatarStore(directoryURL: tempDir)
        let savedURL = avatarStore.fileURL(for: store.activeAccountStorageKey)
        let savedData = try Data(contentsOf: savedURL)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: savedData))
        XCTAssertEqual(rep.pixelsWide, 256)
        XCTAssertEqual(rep.pixelsHigh, 256)

        // Reloading a new store with the same account restores the persisted avatar
        let relaunched = AppStore(client: client, avatarStorageDirectory: tempDir)
        XCTAssertNotNil(relaunched.accountAvatarImage)

        // Switching into a Demo persona isolates avatars per activeAccountStorageKey
        XCTAssertTrue(relaunched.setAdminDemoWorkspaceEnabled(true, persona: .rangerWayan))
        XCTAssertNil(relaunched.accountAvatarImage)

        // Exiting Demo back to the live owner restores their avatar
        relaunched.exitDemoWorkspace()
        XCTAssertNotNil(relaunched.accountAvatarImage)

        // Removing clears both in-memory state and persisted file
        relaunched.removeAccountPhoto()
        XCTAssertNil(relaunched.accountAvatarImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedURL.path))
    }

    func testAccountMenuIncludesChangePhotoAndOfficialWebsiteActions() {
        XCTAssertEqual(AdaPenyuLinks.officialWebsiteURL.absoluteString, "https://www.adapenyu.com")
        XCTAssertEqual(AdaPenyuLinks.officialWebsiteDisplay, "adapenyu.com")

        let model = SidebarAccountMenuModel()
        var changedPhoto = false
        var openedWebsite = false
        var dismissedCount = 0

        model.onChangeAccountPhoto = { changedPhoto = true }
        model.onOpenProductSettings = {}
        model.onOpenWebsite = { openedWebsite = true }
        model.onSignOut = {}

        let actions = model.popupActions(dismiss: { dismissedCount += 1 })
        let photoAction = actions.first { $0.kind == .changePhoto }
        let websiteAction = actions.first { $0.kind == .visitWebsite }
        XCTAssertEqual(photoAction?.title, "Change Photo…")
        XCTAssertEqual(websiteAction?.title, "Visit adapenyu.com")
        XCTAssertEqual(websiteAction?.subtitle, "www.adapenyu.com")

        photoAction?.perform()
        websiteAction?.perform()
        XCTAssertTrue(changedPhoto)
        XCTAssertTrue(openedWebsite)
        XCTAssertEqual(dismissedCount, 2)

        let menuTitles = model.makeMenu().items.map(\.title)
        XCTAssertTrue(menuTitles.contains("Change Photo…"), "\(menuTitles)")
        XCTAssertTrue(menuTitles.contains("Visit adapenyu.com"), "\(menuTitles)")
    }

    @MainActor
    private func makeAuthenticatedClient(
        userID: String,
        ownerID: String,
        role: String,
        fullName: String,
        email: String
    ) async throws -> APIClient {
        BackendStub.handler = { request in
            if request.url!.path == "/api/v1/me" {
                return (200, APIFixtures.data("""
                {"id":"\(userID)","organization_id":"\(APIFixtures.orgID)","full_name":"\(fullName)","email":"\(email)","status":"active","role":"\(role)","is_self":true}
                """))
            }
            if request.url!.path == "/api/v1/organization" {
                return (200, APIFixtures.data("""
                {"id":"\(APIFixtures.orgID)","name":"Conservation Org","owner_user_id":"\(ownerID)"}
                """))
            }
            if let auth = APIFixtures.auth(request) { return auth }
            return (200, APIFixtures.data("{\"items\":[],\"total\":0,\"limit\":50,\"offset\":0}"))
        }
        let client = makeKeyTestClient()
        _ = try await client.login(email: email, password: "test-only")
        return client
    }

    private func makeSolidPNGData(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedRed: 0.08, green: 0.27, blue: 0.44, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    @MainActor
    private var accountSidebar: some View {
        SidebarView(
            selection: .constant(.dashboard),
            selectedCondition: .constant(nil),
            favoriteCount: 2,
            selectedSpecies: nil,
            onSelectSpecies: { _ in },
            accountName: "Amina Saleh",
            accountEmail: "amina@example.com",
            accountOrganization: "Sea Turtle Group"
        )
    }
}

private func findViews(named name: String, in view: NSView) -> [NSView] {
    let matches = String(describing: type(of: view)).contains(name) ? [view] : []
    return matches + view.subviews.flatMap { findViews(named: name, in: $0) }
}

private func viewTree(_ view: NSView, indent: Int = 0) -> String {
    let line = String(repeating: " ", count: indent) + "\(type(of: view)) \(Int(view.frame.width))x\(Int(view.frame.height))"
    return ([line] + view.subviews.map { viewTree($0, indent: indent + 2) }).joined(separator: "\n")
}
