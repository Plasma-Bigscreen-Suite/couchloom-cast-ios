import XCTest

@MainActor extension XCUIElement {
    /// Used instead of XCTest's method of the same name in all of this target. XCTest's waits a whole second
    /// before it looks for the first time, also for what is on the screen already; with a hundred such
    /// questions that was almost half of the time of the UI tests. This one looks at once, and
    /// only once when the test has failed already.
    func waitForExistence(timeout: TimeInterval) -> Bool {
        let end = Date() + timeout
        while !exists {
            if Date() >= end || CastUITestCase.hasFailed { return false }
            RunLoop.current.run(until: Date() + 0.1)
        }
        return true
    }
}
