import CouchloomTestSupport
import XCTest

/// What a screen must do for everybody: be usable with the largest text, and tell VoiceOver what is on it.
@MainActor extension CastUITestCase {
    /// Starts the app with the largest text size there is.
    func launchWithTheLargestText(_ scenario: UITestScenario) -> XCUIApplication {
        launch(
            scenario,
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    /// Runs Apple's accessibility audit on the screen in front and fails with everything it finds: names and
    /// traits for VoiceOver, and the size of what can be touched.
    ///
    /// Not the audits of contrast, clipped text and text sizes: they judge the picture, and on these screens
    /// they report the system's own bars and what lies under them, differently in each run.
    func audit(_ app: XCUIApplication, _ screen: String, file: StaticString = #filePath, line: UInt = #line) throws {
        var found: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion]) { issue in
            let (label, type) = (issue.element?.label ?? "", issue.element?.elementType)
            // An address is shown and read as it is; nobody touches the line that says how far a video is.
            let isFine =
                issue.auditType == .sufficientElementDescription
                ? label.hasPrefix("https://") || label.hasPrefix("127.0.0.1:")
                : issue.auditType == .hitRegion && type == .progressIndicator
            if !isFine { found.append("\(issue.compactDescription): \(label) \(issue.element?.frame ?? .zero)") }
            return true
        }
        XCTAssertEqual(found, [], "the audit of \(screen)", file: file, line: line)
    }
}

@MainActor extension XCUIApplication {
    /// Scrolls until the button can be tapped, and checks that the screen does not cut it off at a side.
    func assertInReach(_ names: String..., file: StaticString = #filePath, line: UInt = #line) {
        for name in names {
            let all = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name))
            _ = all.firstMatch.waitForExistence(timeout: 5)
            // What a list has further down exists only once it is scrolled there.
            var front = all.allElementsBoundByIndex.last(where: \.isHittable)
            for _ in 0..<8 where front == nil {
                swipeUp()
                front = all.allElementsBoundByIndex.last(where: \.isHittable)
            }
            guard let front else {
                XCTFail("not in reach: \(name)", file: file, line: line)
                return
            }
            let (place, screen) = (front.frame, frame)
            XCTAssertTrue(
                place.minX >= screen.minX && place.maxX <= screen.maxX, "cut off: \(name) \(place)", file: file,
                line: line)
        }
    }
}
