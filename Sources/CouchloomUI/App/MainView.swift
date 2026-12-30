import CouchloomFeatures
import SwiftUI

/// The four sections: tabs, or in a wide window a sidebar.
struct MainView: View {
    let model: AppModel
    let context: FeatureContext
    let parts: AppParts
    @Environment(\.horizontalSizeClass) private var width
    /// The sidebar stays; also on an iPad held upright, where the system would hide it.
    @State private var columns = NavigationSplitViewVisibility.all

    init(model: AppModel, context: FeatureContext, parts: AppParts) {
        self.model = model
        self.context = context
        self.parts = parts
    }

    private var navigator: Navigator { model.navigator }

    var body: some View {
        if width == .regular { sidebar } else { tabs }
    }

    private var tabs: some View {
        TabView(
            selection: Binding {
                navigator.tab
            } set: {
                navigator.select($0)
            }
        ) {
            ForEach(AppTab.allCases) { tab in
                section(tab)
                    .tabItem { Label(tab.title, systemImage: tab.icon) }
                    .tag(tab)
            }
        }
    }

    private var sidebar: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(
                selection: Binding {
                    navigator.tab
                } set: {
                    if let tab = $0 { navigator.select(tab) }
                }
            ) {
                ForEach(AppTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon).frame(minHeight: 44).tag(tab)
                }
            }
            .navigationTitle("Couchloom Cast")
        } detail: {
            section(navigator.tab).id(navigator.tab)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func section(_ tab: AppTab) -> some View {
        NavigationStack(
            path: Binding {
                navigator.paths[tab] ?? []
            } set: {
                navigator.setPath($0, of: tab)
            }
        ) {
            // The banner is inside each screen: around the stack it would lie over the way back.
            TabRoot(tab: tab, model: model, context: context)
                .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner(context: context) }
                .navigationDestination(for: AppDestination.self) {
                    DestinationView(destination: $0, model: model, context: context, parts: parts)
                        .toolbarTitleDisplayMode(.inline)
                        .safeAreaInset(edge: .top, spacing: 0) { ConnectionBanner(context: context) }
                }
        }
    }
}

extension AppTab {
    var title: String {
        switch self {
        case .home: "Home"
        case .remote: "Remote"
        case .queue: "Queue"
        case .more: "More"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .remote: "appletvremote.gen4"
        case .queue: "list.bullet"
        case .more: "ellipsis.circle"
        }
    }
}

/// Says over every section that the TV is offline, changed its identity or removed this device.
struct ConnectionBanner: View {
    let context: FeatureContext

    var body: some View {
        let tv = context.tv
        if let text = TVWords.banner(tv.status, isLost: tv.isLost, name: tv.tv.name) {
            ProblemBanner(text: text, icon: tv.tv.needsPairing ? "exclamationmark.triangle" : "wifi.slash") {
                context.navigator.sheet = tv.tv.needsPairing ? .trust : .connectionLost(nil)
            }
        }
    }
}
