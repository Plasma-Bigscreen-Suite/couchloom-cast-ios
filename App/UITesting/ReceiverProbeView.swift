#if DEBUG
    import CouchloomCore
    import SwiftUI

    /// Asks the first TV that discovery lists for its `/info` and shows the answer. It proves that a
    /// receiver inside a UI test can be reached by the app, before any screen depends on it.
    struct ReceiverProbeView: View {
        let environment: AppEnvironment
        @State private var answer: String?

        var body: some View {
            Text(answer ?? "…")
                .accessibilityIdentifier("probe")
                .task { answer = await Self.ask(environment) }
        }

        static func ask(_ environment: AppEnvironment) async -> String {
            for await state in environment.discovery.browse() {
                guard case .searching(let tvs) = state, let tv = tvs.first else { return "no TV" }
                do {
                    let address = try await environment.resolver.addresses(for: tv.endpoint.host)[0]
                    let transport = environment.transports.transport(
                        address: address, port: tv.endpoint.port, trust: .firstContact)
                    defer { transport.invalidate() }
                    let response = try await transport.send(HTTPRequest(path: "/api/v1/info"))
                    return "\(response.status) \(response.peerPin?.prefix ?? "no pin")"
                } catch {
                    return "failed"
                }
            }
            return "no answer"
        }
    }
#endif
