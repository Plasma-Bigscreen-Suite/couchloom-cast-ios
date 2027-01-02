import CouchloomTestSupport
import XCTest

/// Finding things on the screens as a person does: by what they say, scrolling when it is further down.
@MainActor extension XCUIApplication {
    /// Anything that says this, also as a part of what it says.
    func thing(_ text: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func button(_ text: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    func assertSays(_ texts: String..., file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            let element = thing(text)
            if !element.waitForExistence(timeout: 10) {
                // What a list has further down exists only once it is scrolled there.
                for _ in 0..<4 where !element.exists { swipeUp() }
                if !element.exists { for _ in 0..<4 { swipeDown() } }
            }
            XCTAssertTrue(
                element.waitForExistence(timeout: 20), "nothing says: \(text)", file: file, line: line)
        }
    }

    /// Taps the button that is in front: the screen under a sheet may have one of the same name.
    func tap(button text: String, file: StaticString = #filePath, line: UInt = #line) {
        let all = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text))
        _ = all.firstMatch.waitForExistence(timeout: 20)
        // One that is on the screen can be covered for a moment, by a sheet that is closing. Scrolling then
        // would only take it away.
        let settled = Date() + 2
        while Date() < settled {
            let found = all.allElementsBoundByIndex
            if found.contains(where: \.isHittable) || !found.contains(where: { frame.contains($0.frame) }) { break }
            usleep(200_000)
        }
        for attempt in 0..<10 {
            if let front = all.allElementsBoundByIndex.last(where: \.isHittable) { return front.tap() }
            if attempt.isMultiple(of: 2) { swipeUp() } else { sleep(1) }
        }
        XCTFail("no button in reach: \(text)", file: file, line: line)
    }

    /// Taps the switch itself: its label does nothing.
    func flip(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = theSwitch(text)
        _ = element.waitForExistence(timeout: 20)
        let end = Date() + 10
        while !(element.exists && element.isEnabled), Date() < end { usleep(200_000) }
        XCTAssertTrue(element.exists && element.isEnabled, "no switch: \(text)", file: file, line: line)
        let inner = element.switches.firstMatch
        if inner.exists { inner.tap() } else { element.tap() }
    }

    /// The text field with this name.
    func field(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = textFields[name]
        XCTAssertTrue(
            element.waitForExistence(timeout: 20), "no field: \(name)\n\(debugDescription)", file: file, line: line)
        return element
    }

    func theSwitch(_ text: String) -> XCUIElement {
        switches.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// Goes to a section: a tab on an iPhone, a line of the sidebar on an iPad.
    func go(to section: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = tabBars.buttons[section]
        let row = cells.containing(.staticText, identifier: section).firstMatch
        let end = Date() + 30
        while !tab.exists, !row.exists, Date() < end { usleep(200_000) }
        XCTAssertTrue(tab.exists || row.exists, "no section: \(section)", file: file, line: line)
        if tab.exists { tab.tap() } else { row.tap() }
    }

    /// The title of the screen in front.
    func assertTitle(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            navigationBars[title].waitForExistence(timeout: 30), "not the screen: \(title)", file: file, line: line)
    }

    /// Goes back from the screen with this title.
    func goBack(from title: String) { navigationBars[title].buttons.firstMatch.tap() }

    /// Closes the sheet or the pairing in front.
    func close() { buttons["Close"].firstMatch.tap() }
}

@MainActor extension XCTestCase {
    /// Waits for something at the TV.
    func eventually(
        _ what: String, file: StaticString = #filePath, line: UInt = #line, _ holds: () -> Bool
    ) async throws {
        for _ in 0..<300 where !holds() { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(holds(), what, file: file, line: line)
    }
}

extension UITestScenario.Announced {
    init(_ tv: FakeReceiver) {
        self.init(id: tv.tvID, name: tv.name, port: tv.port, pinPrefix: tv.pin.prefix)
    }
}

extension UITestScenario {
    /// A phone that is paired with this TV.
    static func paired(_ tv: FakeReceiver) -> UITestScenario {
        var scenario = UITestScenario()
        scenario.paired = [tv.pairedTV]
        scenario.tokens = [tv.tvID: FakeReceiver.token]
        scenario.announced = [.init(tv)]
        return scenario
    }
}
