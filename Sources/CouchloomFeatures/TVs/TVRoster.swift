import CouchloomCore
import Observation

/// The paired TVs and the current one. `AppModel` changes it.
@MainActor @Observable public final class TVRoster {
    public internal(set) var tvs: [PairedTV] = []
    public internal(set) var currentID: String?

    public init(tvs: [PairedTV] = [], currentID: String? = nil) {
        self.tvs = tvs
        self.currentID = currentID
    }

    public var current: PairedTV? { tvs.first { $0.id == currentID } }

    /// The TV to begin with.
    var first: PairedTV? { tvs.first(where: \.preferred) ?? tvs.first }

    func replace(_ tv: PairedTV) {
        let index = tvs.firstIndex { $0.id == tv.id } ?? tvs.endIndex
        tvs.replaceSubrange(index..<min(index + 1, tvs.endIndex), with: [tv])
    }
}

/// One line of a list of TVs.
public struct TVRow: Sendable, Equatable, Identifiable {
    public enum Standing: Sendable, Equatable {
        /// The current TV.
        case current(TVStatus)
        case identityChanged, removed
        /// Not the current one, and discovery sees it.
        case nearby
        case paired
    }

    public var id: String
    public var name: String
    public var standing: Standing
    public var isCurrent: Bool
    public var isPreferred: Bool

    public init(id: String, name: String, standing: Standing, isCurrent: Bool, isPreferred: Bool) {
        self.id = id
        self.name = name
        self.standing = standing
        self.isCurrent = isCurrent
        self.isPreferred = isPreferred
    }

    /// It has to be paired again.
    public var isProblem: Bool { standing == .identityChanged || standing == .removed }
}
