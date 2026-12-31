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
/// tests that wait for what does not come are the slowest ones.
@MainActor class CastUITestCase: XCTestCase {
    private static var failedClasses: Set<ObjectIdentifier> = []
    private var servers: [LoopbackServer] = []

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipIf(
            Self.failedClasses.contains(ObjectIdentifier(Self.self)), "a test of this class failed before")
    }

    override func tearDown() async throws {
        if let testRun, testRun.totalFailureCount > 0 { Self.failedClasses.insert(ObjectIdentifier(Self.self)) }
        for server in servers { server.stop() }
        servers = []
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
