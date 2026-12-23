import Dispatch

// Lines marked FLAG must be reported as main_sync; nothing else may be.

func positives() {
    DispatchQueue.main.sync { // FLAG
        print("blocks the caller until the main thread is free")
    }
    let value = DispatchQueue.main.sync(execute: { 1 }) // FLAG
    Dispatch.DispatchQueue.main.sync {} // FLAG
    print(value)
}

func negatives(queue: DispatchQueue) {
    DispatchQueue.main.async { print("fine") }
    DispatchQueue.main.asyncAfter(deadline: .now()) {}
    queue.sync {}
    DispatchQueue.global().sync {}
    Store.main.sync()
    // DispatchQueue.main.sync { }
    /* DispatchQueue.main.sync { } */
    let inString = "DispatchQueue.main.sync { }"
    print(inString)
}

// Known limitation (documented): detection is syntax-only, so an alias is not followed.
func alias() {
    let mainQueue = DispatchQueue.main
    mainQueue.sync {}
}

struct Store {
    static let main = Store()
    func sync() {}
}
