import Darwin
import Foundation

enum WorkerSandbox {
    private static let profile = """
    (version 1)
    (deny default)
    (allow sysctl-read)
    (allow process-info* (target self))
    (allow signal (target self))
    (allow file-read* (subpath "/usr/share") (subpath "/usr/lib") (subpath "/System") (subpath "/private/var/db/timezone"))
    """

    private typealias Apply = @convention(c) (UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

    static func enter() -> Bool {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init") else { return false }
        let apply = unsafeBitCast(symbol, to: Apply.self)
        guard profile.withCString({ apply($0, 0, nil) }) == 0 else { return false }
        let probe = open("/private/etc/hosts", O_RDONLY)
        if probe >= 0 {
            close(probe)
            return false
        }
        return true
    }
}
