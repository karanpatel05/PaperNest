import XCTest

extension XCUIElement {
    /// This element's frame once it has stopped moving: read afresh until it is
    /// the same twice, 0.4 s apart. Nil if it never did within `timeout`.
    @MainActor
    func settledFrame(timeout: TimeInterval = 8) -> CGRect? {
        var last: CGRect?
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists {
                let now = frame
                if now == last { return now }
                last = now
            }
            usleep(400_000)
        }
        return nil
    }

    /// Taps this control once it has stopped moving and is clear of the keyboard.
    ///
    /// On a headless iPad the keyboard switches between its suggestion bar and
    /// the docked keyboard while a test types. Sheets and alerts move about 220
    /// points with it, so a tap aimed at Save, OK, Go or Cancel straight after
    /// typing landed where the button had been. A control under the docked
    /// keyboard is still called hittable (TEST_MATRIX, QA, 2026-12-03/04).
    ///
    /// - `container`: the form or list the control sits in. It is scrolled when
    ///   the control is under the keyboard, or not built yet because a lazy
    ///   form has not reached it. Without one, either of those fails the test.
    /// - `atItsCentre`: taps the settled centre as a coordinate. Use it for an
    ///   alert's buttons: tapped as an element while the keyboard moves the
    ///   alert, XCTest could not find the button's hit point, took the app's
    ///   own alert for an interruption, and its default handler tapped Cancel.
    @MainActor
    func tapWhenSettled(in app: XCUIApplication, scrolling container: XCUIElement? = nil,
                        atItsCentre: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 {
            if let frame = settledFrame(timeout: container == nil ? 8 : 3) {
                let keyboard = app.keyboards.firstMatch
                let keyboardTop = keyboard.exists ? keyboard.frame.minY : .greatestFiniteMagnitude
                if frame.maxY <= keyboardTop - 4, isHittable {
                    if atItsCentre {
                        app.coordinate(withNormalizedOffset: .zero)
                            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                    } else {
                        tap()
                    }
                    return
                }
            }
            guard let container, container.exists else { break }
            container.swipeUp(velocity: .slow)
        }
        let keyboard = app.keyboards.firstMatch
        XCTFail("\(self) did not come to rest in sight and clear of the keyboard: at \(exists ? self.frame : .zero), "
                + "keyboard \(keyboard.exists ? keyboard.frame : .zero)", file: file, line: line)
    }
}

extension XCUIElement {
    /// Taps this alert button at its settled centre until `alert` closes, at
    /// most three times. The keyboard can move the alert again after it seemed
    /// still, and a tap it dodged leaves the alert open; only a tap that lands
    /// closes it, so the button's action runs once (TEST_MATRIX, QA, 2026-12-04).
    @MainActor
    func tapUntilClosed(_ alert: XCUIElement, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 where alert.exists {
            tapWhenSettled(in: app, atItsCentre: true, file: file, line: line)
            if alert.waitForNonExistence(timeout: 3) { return }
        }
        XCTAssertFalse(alert.exists, "\(alert) stayed open after three taps on \(self)", file: file, line: line)
    }
}

extension XCUIElement {
    /// Scrolls this scroll view's content up by a drag inside its frame, near
    /// its leading edge so that no slider or switch takes the drag. On an iPad
    /// a tool panel's popover scroll view is hittable, yet XCTest refuses
    /// `swipeUp()` on it: "visible frame is empty" (TEST_MATRIX, QA, 2026-12-04).
    @MainActor
    func dragUp(in app: XCUIApplication) {
        let area = frame
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: area.minX + 8, dy: area.maxY - min(40, area.height * 0.2)))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(260, area.height * 0.6))),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
    }
}
