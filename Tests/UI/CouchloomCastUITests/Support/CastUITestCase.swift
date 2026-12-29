import CouchloomTestSupport
import XCTest

/// A UI test of the app against a receiver in the test's own process.
///
///     let port = try await startReceiver { request in … }
///     var scenario = UITestScenario()
///     scenario.announced = [.init(id: "tv-a", name: "Living Room TV", port: port)]
///     let app = launch(scenario)
@MainActor class CastUITestCase: XCTestCase {
    private var servers: [LoopbackServer] = []

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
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
