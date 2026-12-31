import CouchloomCore
import Observation

/// Whether links go to the TV without a preview, and to which TV.
@MainActor @Observable public final class ShareSettings {
    public private(set) var isQuick = true
    /// The chosen TV; nil asks each time when there are several.
    public private(set) var defaultID: String?

    @ObservationIgnored private let roster: TVRoster
    @ObservationIgnored private let settings: any SettingsStore

    public init(_ context: FeatureContext) {
        roster = context.roster
        settings = context.settings
    }

    public func load() async {
        isQuick = await settings.value(forKey: SettingKey.quickShare) ?? true
        defaultID = await settings.value(forKey: SettingKey.shareTV)
    }

    public func setQuick(_ on: Bool) async {
        isQuick = on
        await settings.set(value: on, forKey: SettingKey.quickShare)
    }

    public func setDefault(_ id: String?) async {
        defaultID = id
        await settings.set(value: id, forKey: SettingKey.shareTV)
    }

    /// With one TV there is nothing to choose, unless the chosen one is gone.
    public var offersDefault: Bool { roster.tvs.count > 1 || isDefaultMissing }

    private var isDefaultMissing: Bool { defaultID != nil && defaultTV == nil }
    private var defaultTV: PairedTV? { roster.tvs.first { $0.id == defaultID } }

    /// What the row of the default TV says.
    public var summary: String {
        defaultTV?.name ?? (isDefaultMissing ? "The TV you chose is no longer paired" : "Ask each time")
    }
}
