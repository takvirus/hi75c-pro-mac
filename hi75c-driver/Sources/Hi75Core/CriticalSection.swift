import Foundation

/// Wraps a write sequence that must not be cut short half-way.
public struct CriticalSection {
    private let run: (() -> Void) -> Void

    public init(_ run: @escaping (() -> Void) -> Void) { self.run = run }

    /// Just runs the work. For hosts that are not ended by signals, such as the app.
    public static var unguarded: CriticalSection { CriticalSection { $0() } }

    /// Ctrl-C, `kill` and a closed terminal take effect only after the work is done.
    public static var deferringSignals: CriticalSection { CriticalSection(SignalGuard.run) }

    func callAsFunction<T>(_ work: () throws -> T) throws -> T {
        var result: Result<T, Error>?
        run { result = Result { try work() } }
        return try result!.get()
    }
}

/// Blocking the signals on the calling thread is not enough: libusb runs a thread of its own, and
/// the system would deliver them there. So they are also caught process-wide, and sent again
/// once the previous handling is back in place. Sections may be nested.
private enum SignalGuard {
    static let signals = [SIGINT, SIGTERM, SIGHUP]

    /// Indexed by signal number; written by the handler, hence raw memory.
    nonisolated(unsafe) static let arrived: UnsafeMutablePointer<sig_atomic_t> = {
        let flags = UnsafeMutablePointer<sig_atomic_t>.allocate(capacity: Int(NSIG))
        flags.initialize(repeating: 0, count: Int(NSIG))
        return flags
    }()

    static func run(_ work: () -> Void) {
        _ = arrived // allocate now, not inside the handler
        var mask = sigset_t()
        var previousMask = sigset_t()
        sigemptyset(&mask)
        for signal in signals { sigaddset(&mask, signal) }
        pthread_sigmask(SIG_BLOCK, &mask, &previousMask)

        var note = sigaction()
        note.__sigaction_u.__sa_handler = { SignalGuard.arrived[Int($0)] = 1 }
        note.sa_flags = SA_RESTART
        let previousActions = signals.map { signal in
            var previous = sigaction()
            sigaction(signal, &note, &previous)
            return previous
        }

        work()

        for (signal, var action) in zip(signals, previousActions) { sigaction(signal, &action, nil) }
        for signal in signals where arrived[Int(signal)] != 0 {
            arrived[Int(signal)] = 0
            raise(signal) // stays pending until the mask is lifted
        }
        pthread_sigmask(SIG_SETMASK, &previousMask, nil)
    }
}
