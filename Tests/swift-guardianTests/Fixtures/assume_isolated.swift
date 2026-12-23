import Foundation

// Lines marked FLAG must be reported as assume_isolated; nothing else may be.

@MainActor final class ViewModel {
    func refresh() {}
}

func onLegacyCallback(model: ViewModel) {
    MainActor.assumeIsolated { // FLAG
        model.refresh()
    }
}

actor Database {
    func run() {}
}

func inspect(database: Database) {
    database.assumeIsolated { isolated in // FLAG
        isolated.run()
    }
}

let answer = MainActor.assumeIsolated({ 42 }) // FLAG

// Negatives
// MainActor.assumeIsolated { }
/* MainActor.assumeIsolated { } */
let inString = "MainActor.assumeIsolated { }"
struct Helper {
    func assumeIsolated() {}
}
func checkOnly() {
    MainActor.preconditionIsolated()
    MainActor.assertIsolated()
}
