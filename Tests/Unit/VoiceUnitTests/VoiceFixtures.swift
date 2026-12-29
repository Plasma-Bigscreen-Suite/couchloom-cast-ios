import CouchloomTestSupport
import Foundation

/// The JSON text of a voice fixture's `value`, as the TV or the app would send it.
func voiceMessage(_ name: String) throws -> String {
    String(decoding: try ContractFixtures.value("voice/\(name).json"), as: UTF8.self)
}

/// The same with a key nobody knows yet.
func voiceMessageWithUnknownKey(_ name: String) throws -> String {
    var object = try jsonObject(voiceMessage(name))
    object["added_later"] = ["x": [1, 2]]
    return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}

func jsonObject(_ text: String) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
}

/// The same JSON whatever the order of its keys.
func canonical(_ text: String) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: jsonObject(text), options: .sortedKeys), as: UTF8.self)
}

/// One step of `voice/flows/*.json`.
struct FlowStep {
    var isPhone: Bool
    var message: String?
    var bytes: Int?
    var close: Int?
    var isStartBuffer: Bool

    static func flow(_ name: String) throws -> [FlowStep] {
        let steps = try JSONSerialization.jsonObject(with: ContractFixtures.value("voice/flows/\(name).json"))
        return try (steps as? [[String: Any]] ?? []).map { step in
            FlowStep(
                isPhone: step["from"] as? String == "phone",
                message: try step["message"].map {
                    String(
                        decoding: try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys), as: UTF8.self)
                },
                bytes: step["binary_bytes"] as? Int, close: step["close"] as? Int,
                isStartBuffer: (step["note"] as? String)?.hasPrefix("the start buffer") ?? false)
        }
    }
}
