import CouchloomCore
import Foundation

/// The small settings in `UserDefaults`, in the suite of the app group so that the share extension
/// reads the same ones.
public struct DefaultsSettingsStore: SettingsStore {
    private let suiteName: String

    /// `suiteName` is the app group; it must not be the bundle identifier of the process.
    public init(suiteName: String) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }

    public func data(forKey key: String) async -> Data? {
        defaults.data(forKey: key)
    }

    public func set(_ data: Data?, forKey key: String) async {
        defaults.set(data, forKey: key)
    }
}
