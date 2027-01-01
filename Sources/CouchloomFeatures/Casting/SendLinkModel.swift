import CouchloomProtocol
import Observation

/// Send a link: what was typed or pasted, and which link of it.
@MainActor @Observable public final class SendLinkModel {
    public var text = ""
    /// More than one link was found: the person picks one.
    public var choices: LinkChoice?
    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    public var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }

    /// Shows what the TV would do with the link. Nothing is sent.
    public func preview() {
        guard !isEmpty else { return }
        let links = SharedLink.links(in: text)
        switch links.count {
        case 0: context.navigator.say("That doesn’t look like a web link.")
        case 1: open(links[0])
        default: choices = LinkChoice(links: links)
        }
    }

    public func open(_ link: SharedLink) {
        choices = nil
        context.navigator.open(.preview(PreviewRequest(.url(link.url))))
    }
}

/// The links of one text.
public struct LinkChoice: Sendable, Hashable, Identifiable {
    public let links: [SharedLink]
    public var id: Self { self }

    public init(links: [SharedLink]) { self.links = links }
}
