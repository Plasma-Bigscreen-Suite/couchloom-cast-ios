import Foundation

/// JSON for the fake receiver, whose module knows nothing of the app's models: what it says comes from
/// the contract's fixtures, never from the code under test.
public enum JSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(parsing data: Data) throws {
        self.init(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    /// The `value` of a fixture, such as `responses/info.json`.
    public static func fixture(_ path: String) -> JSON {
        // A fixture that is missing is a mistake in the test, not a result of it.
        try! JSON(parsing: ContractFixtures.value(path))
    }

    private init(any: Any) {
        switch any {
        case let value as NSNumber:
            self = CFGetTypeID(value) == CFBooleanGetTypeID() ? .bool(value.boolValue) : .number(value.doubleValue)
        case let value as String: self = .string(value)
        case let value as [Any]: self = .array(value.map(JSON.init(any:)))
        case let value as [String: Any]: self = .object(value.mapValues(JSON.init(any:)))
        default: self = .null
        }
    }

    public var data: Data {
        let object = foundation
        return try! JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
    }

    public var text: String { String(decoding: data, as: UTF8.self) }

    private var foundation: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .number(let value): Int(exactly: value).map { $0 as Any } ?? value
        case .string(let value): value
        case .array(let value): value.map(\.foundation)
        case .object(let value): value.mapValues(\.foundation)
        }
    }

    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var int: Int? { number.flatMap { Int(exactly: $0) } }
    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var array: [JSON] { if case .array(let value) = self { value } else { [] } }
    public var keys: Set<String> { if case .object(let value) = self { Set(value.keys) } else { [] } }

    /// A key that is missing reads as `null`. Writing to anything but an object makes it one.
    public subscript(key: String) -> JSON {
        get { if case .object(let value) = self { value[key] ?? .null } else { .null } }
        set {
            var object: [String: JSON] = if case .object(let value) = self { value } else { [:] }
            object[key] = newValue
            self = .object(object)
        }
    }

    public subscript(index: Int) -> JSON { array.indices.contains(index) ? array[index] : .null }

    /// With the keys of `other` added or replaced.
    public func merging(_ other: JSON) -> JSON {
        guard case .object(let mine) = self, case .object(let new) = other else { return other }
        return .object(mine.merging(new) { $1 })
    }

    public func without(_ key: String) -> JSON {
        guard case .object(var mine) = self else { return self }
        mine[key] = nil
        return .object(mine)
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements) { $1 })
    }

    public init(_ value: String?) { self = value.map(JSON.string) ?? .null }
    public init(_ value: Int) { self = .number(Double(value)) }
}
