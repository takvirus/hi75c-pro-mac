/// The only way to a `Transport`: the closure that opens one is private here, and is called
/// only while `DeviceLock` is held. `SafetyTests` goes red if a second call site appears.
struct KeyboardAccess {
    /// Proof that the lock is held. Not copyable, so it cannot be kept for later.
    struct Turn: ~Copyable {
        fileprivate let openTransport: () throws -> Transport

        /// Not inlined: the Swift 6.3 optimizer crashes on this in release builds otherwise.
        @inline(never)
        fileprivate init(openTransport: @escaping () throws -> Transport) { self.openTransport = openTransport }

        func connect() throws -> Transport { try openTransport() }
    }

    private let openTransport: () throws -> Transport
    private let lock: DeviceLock

    init(openTransport: @escaping () throws -> Transport, lock: DeviceLock) {
        self.openTransport = openTransport
        self.lock = lock
    }

    /// For work that may or may not need the keyboard.
    func exclusively<T>(_ work: (borrowing Turn) throws -> T) throws -> T {
        try lock.exclusively { try work(Turn(openTransport: openTransport)) }
    }

    /// Do not wait for the user, or print, inside `work`: everyone else is locked out meanwhile.
    func withDevice<T>(_ work: (Transport) throws -> T) throws -> T {
        try exclusively { turn in try work(turn.connect()) }
    }
}
