/// A slider that a finger moves while the TV has another value: the finger's counts until the TV follows.
public struct Scrubbing: Sendable, Equatable {
    /// Where the finger put it; nil: the TV's value is shown.
    public private(set) var value: Double?
    public private(set) var isHeld = false

    public init() {}

    public mutating func drag(to value: Double) { self.value = value }

    /// The finger came, or it left: then what it chose has to be sent.
    public mutating func hold(_ on: Bool) -> Double? {
        isHeld = on
        return on ? nil : value
    }

    /// The TV said its value, or had the time to.
    public mutating func follow() { if !isHeld { value = nil } }
}
