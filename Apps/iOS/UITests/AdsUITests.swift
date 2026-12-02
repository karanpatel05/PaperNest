import XCTest
import PaperTackCore
import PaperTackStore

/// Ads in the free version on iPhone and iPad. Google's test ads
/// (`-PaperTackDebugAds YES`) and the Pro boundary on against product IDs
/// no store has, so StoreKit answers "free" and Pro can be bought in
/// principle (`-PaperTackDebugProProducts`).
///
/// **Needs the network.** Google's consent check and its test ads come from
/// Google's servers. Where a step depends on them the failure says so.
/// Apple's tracking prompt is answered "Ask App Not to Track" when it comes;
/// it comes once per install. Screenshots: `/tmp/pn-ads-shots`.
///
/// No `async` `tearDown`: cleanup goes through `addTeardownBlock`.
@MainActor final class AdsUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let products = "test.papertack.ads.monthly,test.papertack.ads.yearly"

    private func seed() async throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp/papertack-ads-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let report = try store.assets.store(SyntheticDocuments.textPDF(pages: ["Quarterly report"]),
                                            kind: .pdf, originalFilename: "Report.pdf")
        _ = try await store.createItem(kind: .document, name: "Report", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(report.id, index: 0)),
        ], assets: [report])
        return directory
    }

    private func launch(_ library: URL, ads: Bool = true, proBoundary: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-PaperTackLibraryPath", library.path, "-PaperTackDebugSkipWelcome", "YES",
                         "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if ads { arguments += ["-PaperTackDebugAds", "YES"] }
        if proBoundary { arguments += ["-PaperTackDebugProProducts", products] }
        app.launchArguments = arguments + extra
        app.launch()
        return app
    }

    /// Polls `condition` until it holds or `timeout` passes.
    private func eventually(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(250_000)
        }
        return condition()
    }

    private func banner(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["ad-banner"].firstMatch
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/pn-ads-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Google's consent messages and Apple's tracking prompt, if one comes
    /// within `timeout`. Google's message for its sample app is an explainer
    /// before Apple's prompt ("Our app wants to stay free for you",
    /// Continue), shown by Google's consent SDK in the app; the prompt is the
    /// system's, declined.
    @discardableResult
    private func declineTrackingIfAsked(in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let decline = springboard.buttons["Ask App Not to Track"]
        let explainer = app.buttons["Continue"]
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if explainer.exists, explainer.isHittable {
                snap(app, "consent-explainer")
                // Google's message is a web view that redraws: a tap on the
                // element looks it up again and can miss it, so tap where it is.
                let frame = explainer.frame
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                return true
            }
            if decline.exists {
                decline.tap()
                return true
            }
            usleep(250_000)
        } while Date() < deadline
        return false
    }

    /// The banner's state once Google's consent has allowed ads: `loading`,
    /// `shown` or `empty`. `waiting` means it never got that far.
    private func bannerStateOnceReady(_ app: XCUIApplication, timeout: TimeInterval = 120) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        var value: String?
        while Date() < deadline {
            if banner(app).exists { value = banner(app).value as? String }
            if let value, value != "waiting" { return value }
            declineTrackingIfAsked(in: app, timeout: 0.5)
        }
        return value
    }

    func testNoBannerWhileProCannotBeBought() async throws {
        let app = launch(try await seed(), proBoundary: false)
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)[isPad ? "sidebar-home" : "home-greeting"].waitForExistence(timeout: 30))
        sleep(4)
        XCTAssertFalse(banner(app).exists, "an ad nobody could buy their way out of")
        XCTAssertFalse(declineTrackingIfAsked(in: app, timeout: 1), "asked to track with no ads to show")
        snap(app, "no-boundary")
    }

    func testNoBannerInABuildWithoutAdUnits() async throws {
        let app = launch(try await seed(), ads: false)
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)[isPad ? "sidebar-home" : "home-greeting"].waitForExistence(timeout: 30))
        sleep(4)
        XCTAssertFalse(banner(app).exists)
        XCTAssertFalse(declineTrackingIfAsked(in: app, timeout: 1), "asked to track in a build without ads")
    }

    func testAFreeUserGetsTheBannerInTheLibraryAndNotInADocument() async throws {
        let app = launch(try await seed())
        defer { app.terminate() }
        XCTAssertTrue(banner(app).waitForExistence(timeout: 30), "no ad slot under the library")
        let state = bannerStateOnceReady(app)
        XCTAssertNotNil(state)
        XCTAssertNotEqual(state, "waiting", "Google's consent never allowed ads (network?)")
        // Give a test ad a moment to fill, for the screenshot.
        for _ in 0..<20 where (banner(app).value as? String) == "loading" { usleep(500_000) }
        snap(app, "library-\(banner(app).value as? String ?? "none")")
        if !isPad {
            XCTAssertTrue(app.buttons["home-files"].isHittable, "the banner covered the bottom bar")
        }

        // An opened document covers the slot.
        app.terminate()
        let reopened = launch(try await seed(), extra: ["-PaperTackDebugOpenItem", "Report"])
        XCTAssertTrue(reopened.buttons["editor-export"].waitForExistence(timeout: 30))
        sleep(2)
        XCTAssertFalse(banner(reopened).exists && banner(reopened).isHittable, "a banner over the document")
        snap(reopened, "document")
        reopened.terminate()
    }

    /// Copy is the export with no system sheet to drive. The pacing's stored
    /// time is overridden for this launch (an argument hides it) so an
    /// earlier run within five minutes does not hold the ad back. The
    /// document is opened from the library, as a person would, after the
    /// banner there has gathered consent and started the SDK.
    func testAFullScreenAdFollowsAFinishedExport() async throws {
        let app = launch(try await seed(), extra: ["-PaperTackAdsInterstitialLastShown", ""])
        defer { app.terminate() }
        XCTAssertTrue(banner(app).waitForExistence(timeout: 30))
        XCTAssertNotEqual(bannerStateOnceReady(app), "waiting", "Google's consent never allowed ads (network?)")
        // The SDK loads a full-screen ad in the background.
        sleep(8)
        let report = app.staticTexts["Report"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 10), "Report is not in the library")
        report.tap()
        XCTAssertTrue(app.buttons["editor-export"].waitForExistence(timeout: 30), "the document did not open")
        app.buttons["editor-export"].tap()
        let copy = app.buttons["export-destination-copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "no Copy in Export")
        copy.tap()
        XCTAssertTrue(app.descendants(matching: .any)["export-copied"].waitForExistence(timeout: 30), "the export was not copied")
        snap(app, "export-copied")
        app.buttons["Done"].firstMatch.tap()
        // The sheet goes first: nothing may cover it.
        let sheet = app.descendants(matching: .any)["export-copied"]
        XCTAssertTrue(eventually(10) { !sheet.exists }, "the export sheet did not close")

        // Then Google's test interstitial over the document, with its own
        // close button ("Close Advertisement", counting down).
        let close = app.buttons["Close Advertisement"]
        let shown = close.waitForExistence(timeout: 20)
        snap(app, "after-export")
        let tree = URL(fileURLWithPath: "/tmp/pn-ads-shots/\(isPad ? "ipad" : "iphone")-after-export-tree.txt")
        try? app.debugDescription.write(to: tree, atomically: true, encoding: .utf8)
        XCTAssertTrue(shown, "no full-screen ad after the export (network, or none loaded in time)")
        XCTAssertFalse(app.buttons["editor-export"].exists && app.buttons["editor-export"].isHittable,
                       "the document is still reachable under the ad")
    }

    /// Where Google's rules require a way back to the ad choices (here a US
    /// state with a privacy law, by Google's debug geography), Profile offers
    /// Ad Privacy Choices, and it opens Google's form over Profile.
    func testProfileOffersAdPrivacyChoicesWhereRequired() async throws {
        let app = launch(try await seed(), extra: ["-PaperTackDebugAdsGeography", "regulatedUSState"])
        defer { app.terminate() }
        XCTAssertTrue(banner(app).waitForExistence(timeout: 30))
        XCTAssertNotEqual(bannerStateOnceReady(app), "waiting", "Google's consent never allowed ads (network?)")
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        profile.tap()
        let row = app.buttons["profile-ad-privacy"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no Ad Privacy Choices in Profile")
        XCTAssertEqual(row.label, "Ad Privacy Choices")
        snap(app, "profile-ad-privacy")
        row.tap()
        // Google's form is presented over Profile, which leaves reach.
        let done = app.buttons["profile-done"]
        let covered = eventually(15) { !done.exists || !done.isHittable }
        snap(app, "privacy-form")
        XCTAssertTrue(covered, "Google's privacy form did not open")
    }

    /// In a build without ads Profile has no such row: Google's consent SDK
    /// is never asked.
    func testProfileHasNoAdPrivacyRowWithoutAds() async throws {
        let app = launch(try await seed(), ads: false)
        defer { app.terminate() }
        let profile = app.buttons["home-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 30))
        profile.tap()
        XCTAssertTrue(app.buttons["profile-done"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["profile-ad-privacy"].exists)
    }
}
