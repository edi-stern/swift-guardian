import Foundation

// Lines marked FLAG must be reported as unchecked_sendable; nothing else may be.

final class ImageCache: @unchecked Sendable { // FLAG
    private var storage: [String: Data] = [:]
}

struct Box<T>: @unchecked Swift.Sendable { // FLAG
    var value: T
}

final class LegacyClient {}
extension LegacyClient: @unchecked Sendable {} // FLAG

final class Session: NSObject, Codable, @unchecked Sendable {} // FLAG

// Negatives
// final class Commented: @unchecked Sendable {}
/* struct BlockCommented: @unchecked Sendable {} */
let inString = "final class InString: @unchecked Sendable {}"
struct PlainValue: Sendable {}
final class Checked: Sendable {}
final class OtherAttribute: @unchecked SomeOtherProtocol {}
func takes(_ value: some Sendable) {}
