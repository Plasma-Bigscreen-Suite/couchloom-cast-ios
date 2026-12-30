import CouchloomCore
import Foundation

/// The names under which settings are kept, all in one place: the app and its share extension read the
/// same ones, and forgetting a TV has to clear what was kept for it.
public enum SettingKey {
    /// Bool, on at first: look for TVs on this network.
    public static let nearbyDiscovery = "nearby_discovery"
    /// Bool, on at first: send an unambiguous shared link without a preview.
    public static let quickShare = "quick_share"
    /// The `tv_id` that shared links go to; nothing: ask each time.
    public static let shareTV = "share_tv"
    /// Bool, off at first: use this device's microphone for the assistant.
    public static let assistantMicrophone = "assistant_microphone"
    /// Where the assistant answers, per TV.
    public static func assistantDestination(tvID: String) -> String { "assistant_destination.\(tvID)" }

    /// Everything kept for one TV.
    static func all(forTV id: String) -> [String] { [assistantDestination(tvID: id)] }
}

extension SettingsStore {
    /// The value under a key; nil when there is none, or another kind of value.
    public func value<Value: Decodable & Sendable>(_ type: Value.Type = Value.self, forKey key: String) async -> Value?
    {
        await data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    /// Keeps a value; nil removes it.
    public func set<Value: Encodable & Sendable>(value: Value?, forKey key: String) async {
        await set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }
}
