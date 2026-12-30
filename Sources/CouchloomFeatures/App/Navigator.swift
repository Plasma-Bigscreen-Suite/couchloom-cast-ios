import CouchloomProtocol
import Foundation
import Observation

/// The four sections: tabs on an iPhone, the sidebar on an iPad.
public enum AppTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case home, remote, queue, more
    public var id: Self { self }
}

/// Every screen that is opened from another feature's screen. What only one feature opens (its own
/// sheets and details) stays inside that feature.
public enum AppDestination: Sendable, Hashable {
    case yourTVs
    case help
    /// Send a link.
    case sendLink
    /// What will happen, before anything is sent.
    case preview(PreviewRequest)
    /// Photos and files: the source picker.
    case photos
    case history
    /// Send a file: files a person picked, one after another.
    case sendFiles([PickedFile])
    /// Default TV for sharing.
    case shareTV
    case mirror
}

/// Something to look at in the preview. Two requests are never the same one, however alike.
public struct PreviewRequest: Sendable, Hashable, Identifiable {
    public let id = UUID()
    public var input: ResolveInput

    public init(_ input: ResolveInput) { self.input = input }

    public static func == (one: Self, other: Self) -> Bool { one.id == other.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A file on this device that a person picked, readable by the app.
public struct PickedFile: Sendable, Hashable {
    public var url: URL
    public var name: String
    public var mime: String

    public init(url: URL, name: String, mime: String) {
        self.url = url
        self.name = name
        self.mime = mime
    }
}

/// Where the sheet for connecting to a TV begins.
public enum ConnectStart: Sendable, Hashable {
    case find, scan
}

/// The cast that did not get through, for the Connection lost screen.
public struct PendingCast: Sendable, Hashable {
    public var title: String
    /// Such as "Not confirmed".
    public var state: String

    public init(title: String, state: String) {
        self.title = title
        self.state = state
    }
}

/// The sheets over the whole app.
public enum AppSheet: Sendable, Hashable, Identifiable {
    case connect(ConnectStart)
    case chooseTV
    /// The current TV's identity changed, or it removed this device.
    case trust
    case connectionLost(PendingCast?)
    public var id: Self { self }
}

/// Where the person is. Any feature may move them.
@MainActor @Observable public final class Navigator {
    public private(set) var tab = AppTab.home
    /// The screens open in each section, the last on top.
    public private(set) var paths: [AppTab: [AppDestination]] = [:]
    public var sheet: AppSheet?
    /// A sentence that shows for a few seconds.
    public private(set) var notice: Notice?

    public struct Notice: Sendable, Equatable, Identifiable {
        public let id = UUID()
        public let text: String

        init(text: String) { self.text = text }
    }

    public init() {}

    /// Goes to a section as it was left; to its first screen when it is the one in front.
    public func select(_ tab: AppTab) {
        if tab == self.tab { paths[tab] = nil }
        self.tab = tab
    }

    /// Opens a screen over the section in front.
    public func open(_ destination: AppDestination) { paths[tab, default: []].append(destination) }

    /// Goes to a section and opens a screen right over its first one.
    public func open(_ destination: AppDestination, in tab: AppTab) {
        self.tab = tab
        paths[tab] = [destination]
    }

    /// Closes the screen on top.
    public func back() { _ = paths[tab]?.popLast() }

    /// What a navigation stack tells after the person went back in it.
    public func setPath(_ path: [AppDestination], of tab: AppTab) { paths[tab] = path }

    /// Back to the beginning: the last TV is gone.
    func reset() {
        tab = .home
        paths = [:]
        sheet = nil
    }

    public func say(_ text: String) { notice = Notice(text: text) }

    /// Takes a sentence away, unless another came meanwhile.
    public func dismiss(_ notice: Notice) { if self.notice == notice { self.notice = nil } }
}
