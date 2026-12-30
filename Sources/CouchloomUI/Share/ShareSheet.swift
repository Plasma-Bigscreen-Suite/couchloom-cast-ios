import CouchloomFeatures
import SwiftUI

/// "Cast to TV" in the share sheet: everything it shows. The extension puts it into its window.
public struct ShareSheet: View {
    private let model: ShareSheetModel
    private let parts: AppParts
    private let close: () -> Void
    @State private var isClosing = false

    /// `close` ends the extension. By then a transfer has ended.
    public init(model: ShareSheetModel, version: String, close: @escaping () -> Void) {
        self.model = model
        // An extension has no camera, and pairs no TV.
        parts = AppParts(scanner: { _, _ in AnyView(EmptyView()) }, version: version)
        self.close = close
    }

    private var navigator: Navigator { model.app.navigator }

    public var body: some View {
        NavigationStack(
            path: Binding {
                navigator.paths[navigator.tab] ?? []
            } set: {
                navigator.setPath($0, of: navigator.tab)
            }
        ) {
            root
                .toolbarTitleDisplayMode(.inline)
                .toolbar { CloseButton(action: leave) }
                .navigationDestination(for: AppDestination.self) { destination in
                    if let context = model.app.context {
                        DestinationView(destination: destination, model: model.app, context: context, parts: parts)
                            .id(ObjectIdentifier(context.tv))
                            .toolbarTitleDisplayMode(.inline)
                    }
                }
        }
        .tint(Paint.loom)
        .disabled(isClosing)
        .task { await model.start() }
        .onChange(of: news) { Task { await model.follow() } }
        .sheet(
            item: Binding {
                shownSheet
            } set: {
                navigator.sheet = $0
            }
        ) { sheet($0) }
        .overlay(alignment: .bottom) {
            if let notice = navigator.notice {
                NoticeBanner(text: notice.text)
                    .id(notice.id)
                    .task {
                        try? await Task.sleep(for: .seconds(4))
                        navigator.dismiss(notice)
                    }
            }
        }
    }

    private func leave() {
        isClosing = true
        Task {
            await model.close()
            close()
        }
    }

    // MARK: What the model has to know

    private struct News: Equatable {
        var tv: ObjectIdentifier?
        var isDistrusted: Bool
    }

    private var news: News {
        News(tv: model.app.context.map { ObjectIdentifier($0.tv) }, isDistrusted: navigator.sheet == .trust)
    }

    // MARK: The screens

    /// Its own screens, or the section one of the TV's screens went to.
    @ViewBuilder private var root: some View {
        switch (navigator.tab, model.app.context) {
        case (.remote, let context?): RemoteScreen(context: context)
        case (.queue, let context?): QueueScreen(context: context)
        default: stage.navigationTitle("Cast to TV")
        }
    }

    @ViewBuilder private var stage: some View {
        switch model.stage {
        case .reading: Waiting(text: "Reading what you shared…")
        case .refused(let why):
            ActionScreen {
                Message(icon: "exclamationmark.triangle", isCaution: true, title: "Can’t send this", text: why)
            } actions: {
                WideButton("Close", action: leave)
            }
        case .choose(let choice):
            ActionScreen {
                Message(icon: "square.and.arrow.up", title: "What do you want to cast?", text: choice.text)
            } actions: {
                WideButton("Open the link", icon: "link") { Task { await model.chooseLinks() } }
                WideButton(choice.files, icon: "doc", kind: .secondary) { Task { await model.chooseFiles() } }
            }
        case .chooseLink(let links): chooseLink(links)
        case .chooseTV: chooseTV
        case .waiting(let why): waiting(why)
        case .quick(let quick): QuickShareView(words: quick.words, press: quick.press, close: leave)
        case .files(let files): SendFilesView(model: files, done: leave)
        case .link(let link):
            ActionScreen {
                Message(icon: "link", text: link)
            } actions: {
                WideButton("Preview", action: model.openPreview)
                WideButton("Done", kind: .secondary, action: leave)
            }
        }
    }

    private func chooseLink(_ links: [String]) -> some View {
        List {
            Section {
                ForEach(links, id: \.self) { link in
                    Button {
                        Task { await model.choose(link: link) }
                    } label: {
                        RowLabel(title: link, icon: "link")
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Choose a link")
            } footer: {
                Text("The shared text has \(links.count) links.")
            }
        }
    }

    private var chooseTV: some View {
        List {
            Section("Choose a TV") {
                ForEach(model.app.rows) { row in
                    TVRowButton(row: row) {
                        navigator.sheet = nil
                        Task { await model.choose(tv: row.id) }
                    }
                }
            }
        }
    }

    private func waiting(_ why: ShareSheetModel.Waiting) -> some View {
        ActionScreen {
            switch why {
            case .noTV: Message(icon: "tv", title: "No TV is paired yet", text: Self.pair)
            case .untrusted(let name, let removed):
                Message(
                    icon: "exclamationmark.triangle", isCaution: true, title: TVWords.trustTitle(removed: removed),
                    text: TVWords.trust(name, removed: removed))
                InfoNote(Self.pair)
            }
        } actions: {
            WideButton("Done", action: leave)
        }
    }

    private static let pair = "Open Couchloom Cast and pair with your TV. What you shared is waiting there."

    // MARK: The sheets

    /// What is wrong with the TV's identity is said by the sheet itself (`ShareSheetModel.follow`).
    private var shownSheet: AppSheet? { navigator.sheet == .trust ? nil : navigator.sheet }

    @ViewBuilder private func sheet(_ sheet: AppSheet) -> some View {
        switch sheet {
        case .chooseTV:
            NavigationStack { chooseTV.toolbar { CloseButton { navigator.sheet = nil } } }
        case .connect, .trust:
            NavigationStack {
                ActionScreen {
                    Message(icon: "tv", text: "Open Couchloom Cast to pair with a TV.")
                } actions: {
                    WideButton("Done") { navigator.sheet = nil }
                }
            }
        case .connectionLost: SheetView(sheet: sheet, model: model.app, parts: parts)
        }
    }
}
