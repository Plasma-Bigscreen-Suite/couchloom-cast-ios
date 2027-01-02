import SwiftUI
import Testing
import UIKit

/// Shows a view in a window of the running app while the body runs, and takes it away again.
@MainActor func withWindow(_ view: some View, _ body: () async throws -> Void) async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: view)
    window.isHidden = false
    let result: Result<Void, any Error>
    do {
        result = .success(try await body())
    } catch {
        result = .failure(error)
    }
    window.rootViewController = nil
    window.isHidden = true
    try result.get()
}

/// Waits until the condition holds; records an issue when it does not within thirty seconds:
/// a runner can stand still for more than ten.
@MainActor func eventually(
    _ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    for _ in 0..<3000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition(), sourceLocation: sourceLocation)
}
