import XCTest
import PaperTackCore
import PaperTackStore

/// Redacting a page from Document Tools: drag across a line, review the page
/// as it will be written and what goes with it, apply, and find the words
/// gone from the library. And Cancel writes nothing.
///
/// No `continueAfterFailure = false` and no `async` `tearDown`: after a
/// failure either left the runner idle in tear-down.
@MainActor final class RedactUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// A one-page digital statement whose line "ACCOUNT 55512345 SECRET" sits
    /// about 0.15 of the way down the page.
    private func seed() async throws -> (URL, ItemID) {
        let directory = URL(fileURLWithPath: "/tmp/papertack-redact-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = try LibraryStore(directory: directory)
        let data = SyntheticDocuments.textPDF(pages: ["ACCOUNT 55512345 SECRET"])
        let asset = try store.assets.store(data, kind: .pdf, originalFilename: "Statement.pdf")
        let item = try await store.createItem(kind: .document, name: "Statement", pages: [
            .init(sourceSize: CGSize(width: 612, height: 792), content: .pdfPage(asset.id, index: 0)),
        ], assets: [asset])
        return (directory, item.id)
    }

    private func launch(_ directory: URL, language: String = "en", showingRedact: Bool = false, largestText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-PaperTackLibraryPath", directory.path, "-PaperTackDebugSkipWelcome", "YES",
                               "-PaperTackDebugOpenItem", "Statement", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "en" ? "en_US" : language]
        if showingRedact { app.launchArguments += ["-PaperTackDebugShowRedact", "YES"] }
        if largestText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }

    private func page(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["redact-page"]
    }

    /// Drags across the statement's line of text, edge to edge.
    private func markTheLine(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let target = page(app)
        guard target.waitForExistence(timeout: 30) else {
            XCTFail("the Redact screen did not open", file: file, line: line); return false
        }
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.11))
            .press(forDuration: 0.15, thenDragTo: target.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.21)))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, target.value as? String != "1" { usleep(100_000) }
        XCTAssertEqual(target.value as? String, "1", "the drag did not mark an area", file: file, line: line)
        return target.value as? String == "1"
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let folder = URL(fileURLWithPath: "/tmp/pn-redact-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    /// Scrolls the review until `element` is wholly between the Cancel at
    /// the top and the pinned footer (the Undo warning and Apply).
    /// `isHittable` is already true while a few points of a row show above
    /// the footer, and a tap on the row then lands on the footer: on iPhone
    /// 17 Pro the overlapping-marks switch showed 4 of its 40 points, its
    /// knob under the footer, and stayed on (2026-12-03). The review's own
    /// scroll view, not `app.scrollViews.firstMatch`, which is the
    /// document's page behind the Redact screen.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let scroll = app.scrollViews.containing(.switch, identifier: "redact-remove-marks").firstMatch
        for _ in 0..<6 {
            let area = scroll.frame, frame = element.frame
            let top = max(area.minY, app.buttons["redact-cancel"].frame.maxY) + 8
            if frame.minY >= top && frame.maxY <= area.maxY - 8 { return true }
            if frame.maxY > area.maxY - 8 { scroll.swipeUp() } else { scroll.swipeDown() }
        }
        return false
    }

    func testARedactedLineIsGoneFromThePageAndTheLibrary() async throws {
        let (directory, itemID) = try await seed()
        let app = launch(directory)
        defer { app.terminate() }
        guard app.images["document-page-image"].waitForExistence(timeout: 30) else { return XCTFail("no document") }
        let redact = app.buttons["utilities-redact"]
        app.revealInDocumentTools(redact)
        redact.tap()
        guard markTheLine(app) else { return }
        snap(app, "marked-en")

        app.buttons["redact-review"].tap()
        guard app.descendants(matching: .any)["redact-preview"].waitForExistence(timeout: 30) else {
            return XCTFail("no review")
        }
        for warning in ["redact-warning-flatten", "redact-warning-text", "redact-warning-undo"] {
            XCTAssertTrue(app.descendants(matching: .any)[warning].exists, "\(warning) is not said")
        }
        snap(app, "review-en")
        let apply = app.buttons["redact-apply"]
        if !apply.isHittable { app.swipeUp() }
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 30), "the Redact screen stayed open")

        let store = try LibraryStore(directory: directory)
        let redacted = try await store.pages(of: itemID)
        guard case .image = redacted.first?.content else { return XCTFail("the page is still the PDF's page") }
        let gone = try await store.search("SECRET")
        XCTAssertTrue(gone.isEmpty, "the redacted words still answer a search")
    }

    func testSavedTemplateWarnsBeforeRedactionInFrenchAndSpanish() async throws {
        try await checkSavedTemplateWarning(largestText: false)
    }

    func testLargestTextSavedTemplateWarningInFrenchAndSpanish() async throws {
        try await checkSavedTemplateWarning(largestText: true)
    }

    private func checkSavedTemplateWarning(largestText: Bool) async throws {
        for language in ["fr", "es"] {
            let (directory, itemID) = try await seed()
            let store = try LibraryStore(directory: directory)
            let original = try await store.pages(of: itemID)[0]
            let template = try await store.saveTemplate(from: original.id, named: "Statement template")
            let app = launch(directory, language: language, showingRedact: true, largestText: largestText)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            app.buttons["redact-review"].tap()
            let warning = app.descendants(matching: .any)["redact-warning-shared"].firstMatch
            guard warning.waitForExistence(timeout: 15) else {
                return XCTFail("Saved template did not trigger shared-original warning")
            }
            let scroll = app.scrollViews.firstMatch
            if largestText {
                // Separate first/last 80pt bands, not every line or acknowledgment.
                let identifier = "redact-warning-shared"
                for bottom in [false, true] {
                    var reached = false
                    for _ in 0..<40 {
                        let raw = scroll.frame
                        let top = max(raw.minY, app.buttons["redact-cancel"].frame.maxY) + 16
                        let viewport = CGRect(x: raw.minX, y: top, width: raw.width,
                                              height: max(0, raw.maxY - 8 - top))
                        let edge = bottom ? warning.frame.maxY : warning.frame.minY
                        print("WARNING_EDGE \(language) \(identifier) bottom=\(bottom) edge=\(edge) viewport=\(viewport)")
                        let bandTop = bottom ? edge - 80 : edge
                        let bandBottom = bottom ? edge : edge + 80
                        if bandTop >= viewport.minY && bandBottom <= viewport.maxY {
                            reached = true; break
                        }
                        let distance = (bandTop + bandBottom) / 2 - viewport.midY
                        let delta = min(viewport.height * 0.65, max(-viewport.height * 0.65, distance))
                        let origin = app.coordinate(withNormalizedOffset: .zero)
                        let startY = viewport.midY + delta / 2
                        let start = origin.withOffset(CGVector(dx: viewport.midX, dy: startY))
                        let end = origin.withOffset(CGVector(dx: viewport.midX, dy: startY - delta))
                        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
                    }
                    XCTAssertTrue(reached, "\(language) \(identifier) \(bottom ? "bottom" : "top") unreachable")
                    snap(app, "\(language)-\(identifier)-\(bottom ? "bottom" : "top")")
                    if !reached { return }
                }
            } else {
                for _ in 0..<6 where !warning.isHittable { scroll.swipeUp() }
                XCTAssertTrue(warning.isHittable)
            }
            XCTAssertTrue(warning.label.localizedCaseInsensitiveContains(language == "fr" ? "modèle" : "plantilla"),
                          "Warning does not mention the saved template")
            snap(app, "shared-template-\(largestText ? "xxxl" : "standard")-\(language)")
            app.buttons["redact-cancel"].tap()
            XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
            let after = try await store.pages(of: itemID)[0]
            XCTAssertEqual(after.content, original.content)
            XCTAssertEqual(after.revision, original.revision)
            let kept = try await store.savedTemplate(template.id)
            XCTAssertNotNil(kept)
            app.terminate()
        }
    }

    func testCommentWarningAppearsOnlyWhenNeededInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let (directory, itemID) = try await seed()
            let store = try LibraryStore(directory: directory)
            let original = try await store.pages(of: itemID)[0]
            for hasComment in [false, true] {
                if hasComment {
                    _ = try await store.setPageComment(on: original.id, replacing: nil, text: "Keep this private note")
                }
                let before = try await store.pages(of: itemID)[0]
                let objects = try await store.objects(on: original.id)
                let app = launch(directory, language: language, showingRedact: true)
                defer { app.terminate() }
                guard markTheLine(app) else { return }
                app.buttons["redact-review"].tap()
                guard app.buttons["redact-apply"].waitForExistence(timeout: 30) else {
                    return XCTFail("No redaction review")
                }
                let warning = app.descendants(matching: .any)["redact-comments-kept"].firstMatch
                XCTAssertEqual(warning.exists, hasComment)
                if hasComment {
                    let scroll = app.scrollViews.firstMatch
                    for _ in 0..<6 where !warning.isHittable { scroll.swipeUp() }
                    XCTAssertTrue(warning.isHittable)
                    XCTAssertTrue(warning.label.localizedCaseInsensitiveContains(
                        language == "fr" ? "commentaire" : "comentario"))
                    snap(app, "comment-warning-\(language)")
                }
                app.buttons["redact-cancel"].tap()
                XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
                let after = try await store.pages(of: itemID)[0]
                let keptObjects = try await store.objects(on: original.id)
                XCTAssertEqual(after.content, before.content)
                XCTAssertEqual(after.revision, before.revision)
                XCTAssertEqual(keptObjects, objects)
                app.terminate()
            }
        }
    }

    func testKeepingOverlappingMarksShowsWarningInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let (directory, itemID) = try await seed()
            let store = try LibraryStore(directory: directory)
            let original = try await store.pages(of: itemID)[0]
            let mark = PageObject(pageID: original.id, zKey: "m",
                payload: .text(TextBox(frame: CGRect(x: 60, y: 110, width: 300, height: 30), text: "Private mark")),
                modifiedAt: Date())
            try await store.saveObject(mark)
            let before = try await store.pages(of: itemID)[0]
            let objects = try await store.objects(on: original.id)
            let app = launch(directory, language: language, showingRedact: true)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            app.buttons["redact-review"].tap()
            let toggle = app.switches["redact-remove-marks"].firstMatch
            guard toggle.waitForExistence(timeout: 30) else { return XCTFail("No overlapping-mark choice") }
            XCTAssertTrue(reveal(toggle, in: app), "the overlapping-marks switch is not wholly in sight")
            let warning = app.descendants(matching: .any)["redact-warning-marks"].firstMatch
            XCTAssertFalse(warning.exists, "Default removal should not warn that marks stay")
            // On the knob, as `flipSwitch` explains: the row's centre is its label.
            toggle.flipSwitch()
            XCTAssertTrue(warning.waitForExistence(timeout: 10),
                          "no kept-marks warning; the switch reads \(String(describing: toggle.value))")
            XCTAssertTrue(reveal(warning, in: app), "Kept-marks warning is not fully visible")
            snap(app, "marks-kept-warning-\(language)")
            XCTAssertTrue(reveal(toggle, in: app), "the overlapping-marks switch is not wholly in sight")
            toggle.flipSwitch()
            XCTAssertTrue(warning.waitForNonExistence(timeout: 10),
                          "the kept-marks warning stayed; the switch reads \(String(describing: toggle.value))")
            app.buttons["redact-cancel"].tap()
            XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
            let after = try await store.pages(of: itemID)[0]
            let keptObjects = try await store.objects(on: original.id)
            XCTAssertEqual(after.content, before.content)
            XCTAssertEqual(after.revision, before.revision)
            XCTAssertEqual(keptObjects, objects)
            app.terminate()
        }
    }

    func testSavedPictureStampWarningNamesTheRetainedOriginal() async throws {
        for language in ["en", "fr", "es"] {
            let directory = URL(fileURLWithPath: "/tmp/papertack-stamp-redact-\(UUID())")
            addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
            let store = try LibraryStore(directory: directory)
            let bytes = SyntheticDocuments.image(width: 612, height: 792, type: .png)
            let asset = try store.assets.store(bytes, kind: .png, originalFilename: "Scan.png")
            let item = try await store.createItem(kind: .document, name: "Statement", pages: [
                .init(sourceSize: CGSize(width: 612, height: 792), content: .image(asset.id)),
            ], assets: [asset])
            _ = try await store.savePictureStamp(asset, pixelSize: CGSize(width: 612, height: 792))
            let original = try await store.pages(of: item.id)[0]
            let stamps = try await store.savedPictureStamps()
            let app = launch(directory, language: language, showingRedact: true)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            app.buttons["redact-review"].tap()
            let warning = app.descendants(matching: .any)["redact-warning-shared"].firstMatch
            XCTAssertTrue(warning.waitForExistence(timeout: 15))
            let term = language == "en" ? "stamp" : language == "fr" ? "tampon" : "sello"
            XCTAssertTrue(warning.label.localizedCaseInsensitiveContains(term),
                          "Shared-original warning omits the saved image stamp")
            let scroll = app.scrollViews.firstMatch
            var fullyVisible = false
            for _ in 0..<6 {
                let top = max(scroll.frame.minY, app.buttons["redact-cancel"].frame.maxY) + 8
                if warning.frame.minY >= top && warning.frame.maxY <= scroll.frame.maxY - 8 {
                    fullyVisible = true
                    break
                }
                scroll.swipeUp()
            }
            XCTAssertTrue(fullyVisible, "Saved image stamp warning is not fully visible")
            snap(app, "picture-stamp-warning-\(language)")
            app.buttons["redact-cancel"].tap()
            XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
            let after = try await store.pages(of: item.id)[0]
            let kept = try await store.savedPictureStamps()
            XCTAssertEqual(after.content, original.content)
            XCTAssertEqual(after.revision, original.revision)
            XCTAssertEqual(kept, stamps)
            app.terminate()
        }
    }

    func testCancelWritesNothing() async throws {
        let (directory, itemID) = try await seed()
        let app = launch(directory, showingRedact: true)
        defer { app.terminate() }
        guard markTheLine(app) else { return }
        app.buttons["redact-cancel"].tap()
        XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))

        let store = try LibraryStore(directory: directory)
        guard case .pdfPage = try await store.pages(of: itemID).first?.content else {
            return XCTFail("cancelling changed the page")
        }
    }

    /// The marking bar and the review in French and Spanish, for the layout
    /// review: Review and Redact Page in reach.
    func testTheScreenInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let (directory, _) = try await seed()
            let app = launch(directory, language: language, showingRedact: true)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            XCTAssertTrue(app.buttons["redact-review"].isHittable, "\(language): Review is out of reach")
            snap(app, "marked-\(language)")
            app.buttons["redact-review"].tap()
            guard app.buttons["redact-apply"].waitForExistence(timeout: 30) else { return XCTFail("\(language): no review") }
            XCTAssertTrue(app.buttons["redact-apply"].isHittable, "\(language): Redact Page is out of reach")
            snap(app, "review-\(language)")
            app.terminate()
        }
    }
    func testLargestTextReviewActionsInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let (directory, itemID) = try await seed()
            let app = launch(directory, language: language, showingRedact: true, largestText: true)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            app.buttons["redact-review"].tap()
            let back = app.buttons["redact-back"]
            guard back.waitForExistence(timeout: 30) else { return XCTFail("no review") }
            let scroll = app.scrollViews.firstMatch
            // The warnings can exceed one viewport at XXXL. Keep this check
            // scoped to the fixed actions and non-destructive return path.
            scroll.swipeUp()
            XCTAssertTrue(app.descendants(matching: .any)["redact-warning-undo"].exists)
            XCTAssertTrue(back.isHittable)
            snap(app, "review-xxxl-\(language)")
            back.tap()
            guard page(app).waitForExistence(timeout: 10) else { return XCTFail("Back did not return to marking") }
            app.buttons["redact-cancel"].tap()
            XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
            let store = try LibraryStore(directory: directory)
            guard case .pdfPage = try await store.pages(of: itemID).first?.content else {
                return XCTFail("Review/back/cancel changed the page")
            }
            app.terminate()
        }
    }

    func testLargestTextWarningEdgesInFrenchAndSpanish() async throws {
        for language in ["fr", "es"] {
            let (directory, _) = try await seed()
            let app = launch(directory, language: language, showingRedact: true, largestText: true)
            defer { app.terminate() }
            guard markTheLine(app) else { return }
            app.buttons["redact-review"].tap()
            guard app.buttons["redact-back"].waitForExistence(timeout: 30) else {
                return XCTFail("no review")
            }
            let scroll = app.scrollViews.firstMatch
            for identifier in ["redact-warning-flatten", "redact-warning-text"] {
                let warning = app.descendants(matching: .any)[identifier]
                XCTAssertTrue(warning.exists)
                // A warning may be taller than the viewport. Verify its first
                // and last lines separately without demanding both at once.
                for bottom in [false, true] {
                    var reached = false
                    for _ in 0..<12 {
                        let raw = scroll.frame
                        let top = max(raw.minY, app.buttons["redact-cancel"].frame.maxY) + 16
                        let viewport = CGRect(x: raw.minX, y: top, width: raw.width,
                                              height: max(0, raw.maxY - 8 - top))
                        let edge = bottom ? warning.frame.maxY : warning.frame.minY
                        print("WARNING_EDGE \(language) \(identifier) bottom=\(bottom) edge=\(edge) viewport=\(viewport)")
                        let bandTop = bottom ? edge - 80 : edge
                        let bandBottom = bottom ? edge : edge + 80
                        if bandTop >= viewport.minY && bandBottom <= viewport.maxY {
                            reached = true; break
                        }
                        let distance = (bandTop + bandBottom) / 2 - viewport.midY
                        let delta = min(viewport.height * 0.65, max(-viewport.height * 0.65, distance))
                        let origin = app.coordinate(withNormalizedOffset: .zero)
                        let startY = viewport.midY + delta / 2
                        let start = origin.withOffset(CGVector(dx: viewport.midX, dy: startY))
                        let end = origin.withOffset(CGVector(dx: viewport.midX, dy: startY - delta))
                        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
                    }
                    XCTAssertTrue(reached, "\(language) \(identifier) \(bottom ? "bottom" : "top") unreachable")
                    snap(app, "\(language)-\(identifier)-\(bottom ? "bottom" : "top")")
                    if !reached { return }
                }
            }
            app.buttons["redact-cancel"].tap()
            XCTAssertTrue(page(app).waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }

}
