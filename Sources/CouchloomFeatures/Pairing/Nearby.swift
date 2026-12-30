import CouchloomClient
import CouchloomCore
import Observation

/// The TVs that announce themselves on this network. It looks while somebody needs it and the person has
/// not turned it off in More.
@MainActor @Observable public final class Nearby {
    public enum State: Sendable, Equatable {
        case idle
        /// Turned off in More.
        case off
        case searching
        /// Still searching, but for so long that something else is worth a try.
        case nothingFound
        /// iOS does not let the app use the local network.
        case denied
        case failed
    }

    /// Who needs it. Named, not counted: nobody can end another's search.
    public enum Need: Sendable {
        /// The screens for connecting to a TV.
        case connecting
        /// The list of paired TVs.
        case list
        /// The current TV is offline and may have another address.
        case following
    }

    static let patience = Duration.seconds(10)

    public private(set) var state = State.idle
    public private(set) var tvs: [DiscoveredTV] = []
    public private(set) var isEnabled = true
    @ObservationIgnored var changed: (@MainActor () -> Void)?

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private var needs: Set<Need> = []
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var patience: Task<Void, Never>?

    init(services: AppServices) { self.services = services }

    public func start(_ need: Need) {
        needs.insert(need)
        if search == nil { restart() }
    }

    public func stop(_ need: Need) {
        needs.remove(need)
        if needs.isEmpty { end(isEnabled ? .idle : .off) }
    }

    /// Search again.
    public func restart() {
        end(isEnabled ? .idle : .off)
        guard isEnabled, !needs.isEmpty else { return }
        state = .searching
        search = Task { [weak self, states = services.discovery.browse()] in
            for await state in states {
                if Task.isCancelled { return }
                self?.adopt(state)
            }
        }
        patience = Task { [weak self, timing = services.timing] in
            guard (try? await timing.sleep(Self.patience)) != nil else { return }
            self?.runOut()
        }
    }

    public func setEnabled(_ on: Bool) async {
        isEnabled = on
        restart()
        await services.settings.set(value: on, forKey: SettingKey.nearbyDiscovery)
    }

    func load() async {
        isEnabled = await services.settings.value(forKey: SettingKey.nearbyDiscovery) ?? true
    }

    private func end(_ state: State) {
        search?.cancel()
        patience?.cancel()
        search = nil
        tvs = []
        self.state = state
    }

    private func runOut() { if state == .searching, tvs.isEmpty { state = .nothingFound } }

    private func adopt(_ new: DiscoveryState) {
        switch new {
        case .searching(let found):
            tvs = found
            // "Nothing found" stays until something is.
            if state != .nothingFound || !found.isEmpty { state = .searching }
        case .denied:
            tvs = []
            state = .denied
        case .failed:
            tvs = []
            state = .failed
        }
        changed?()
    }
}
