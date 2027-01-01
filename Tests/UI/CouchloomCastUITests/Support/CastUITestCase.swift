import CouchloomTestSupport
import XCTest

/// A UI test of the app against a receiver in the test's own process.
///
///     let port = try await startReceiver { request in … }
///     var scenario = UITestScenario()
///     scenario.announced = [.init(id: "tv-a", name: "Living Room TV", port: port)]
///     let app = launch(scenario)
///
/// After the first failure in a class the rest of that class is skipped: the run has failed already, and
/// tests that wait for what does not come are the slowest ones. An `async` test goes on after a failure
/// whatever `continueAfterFailure` says, so it stops waiting then (`waitForExistence`).
@MainActor class CastUITestCase: XCTestCase {
    /// The test that runs now.
    private static weak var current: CastUITestCase?
    /// Whether the test that runs now has failed already.
    static var hasFailed: Bool { (current?.testRun?.totalFailureCount ?? 0) > 0 }

    private var servers: [LoopbackServer] = []

    override func setUp() async throws {
        continueAfterFailure = false
        CastUITestCase.current = self
        if let failure = Self.failure, FileManager.default.fileExists(atPath: failure.path) {
            throw XCTSkip("a test of this class failed before")
        }
    }

    override func tearDown() async throws {
        if Self.hasFailed {
            // Xcode's own recording is off (project.yml).
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.lifetime = .keepAlways
            add(picture)
            if let failure = Self.failure { try Data().write(to: failure) }
        }
        for server in servers { server.stop() }
        servers = []
    }

    /// The file that says that a test of this class failed in this run. A file, because XCTest starts a new
    /// process after an `async` test that failed. nil without `UI_TEST_RUN`, as in Xcode: every test runs.
    private static var failure: URL? {
        ProcessInfo.processInfo.environment["UI_TEST_RUN"].map {
            FileManager.default.temporaryDirectory.appendingPathComponent("failed-\($0)-\(self)")
        }
    }

    /// Starts a TLS server on loopback that lives as long as the test, and returns its port.
    func startReceiver(
        identity: TestIdentity = .tvA, _ handler: @escaping LoopbackServer.Handler
    ) async throws -> Int {
        let server = try LoopbackServer(identity: identity, handler: handler)
        servers.append(server)
        return try await server.start()
    }

    /// Starts the app with nothing but what the scenario gives it.
    @discardableResult func launch(_ scenario: UITestScenario = UITestScenario()) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = scenario.environment
        app.launch()
        return app
    }
}
