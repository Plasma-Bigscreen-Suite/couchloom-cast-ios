import CouchloomClient

extension FeatureContext {
    typealias TVRequest = @MainActor (any ReceiverClient) async throws(ReceiverError) -> Void

    /// Asks the TV for something a person wants now. When it does not work, that is said once; what the
    /// app shows everywhere already (this device was removed) is not said again. True when it worked.
    @discardableResult func request(_ body: @escaping TVRequest) async -> Bool {
        do throws(ReceiverError) {
            try await body(client)
            return true
        } catch {
            say(error)
            return false
        }
    }

    func say(_ error: ReceiverError) {
        guard error != .cancelled, !error.isRevoked else { return }
        feedback(.reject)
        navigator.say(error.sentence)
    }
}
