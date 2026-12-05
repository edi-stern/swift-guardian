import Foundation

// Lines marked FLAG must be reported as nonisolated_unsafe; nothing else may be.

nonisolated(unsafe) var globalCounter = 0 // FLAG

final class Store {
    nonisolated(unsafe) static var shared = Store() // FLAG
    private nonisolated(unsafe) let formatter = DateFormatter() // FLAG

    nonisolated var id: String { "store" }
    nonisolated func describe() -> String { "store" }
}

actor Counter {
    nonisolated let name: String = "counter"
    nonisolated func label() -> String { name }
}

// Negatives
// nonisolated(unsafe) var commented = 0
/* nonisolated(unsafe) var blockCommented = 0 */
let inString = "nonisolated(unsafe) var inString = 0"
let unsafeName = "unsafe"
