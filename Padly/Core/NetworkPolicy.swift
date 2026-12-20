import Darwin
import Foundation

enum NetworkPolicy {
    static func isAllowed(address bytes: [UInt8]) -> Bool {
        if bytes.count == 4 {
            return bytes[0] == 127
                || bytes[0] == 10
                || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168)
        }
        if bytes.count == 16 {
            if bytes[..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }
            if bytes[..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
                return isAllowed(address: Array(bytes[12...]))
            }
        }
        return false
    }

    static func ipv4Bytes(_ text: String) -> [UInt8]? {
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    static func isAllowed(hostHeader: String) -> Bool {
        let host: String
        if hostHeader.hasPrefix("[") {
            host = String(hostHeader.dropFirst().prefix { $0 != "]" })
            return host == "::1"
        }
        host = String(hostHeader.prefix { $0 != ":" }).lowercased()
        if host == "localhost" || host.hasSuffix(".local") { return true }
        guard let bytes = ipv4Bytes(host) else { return false }
        return isAllowed(address: bytes)
    }

    static func localAddresses() -> [String] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0 else { return [] }
        defer { freeifaddrs(pointer) }
        var found: [(name: String, address: String)] = []
        var current = pointer
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let socket = entry.pointee.ifa_addr, socket.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard let bytes = ipv4Bytes(text), isAllowed(address: bytes) else { continue }
            found.append((String(cString: entry.pointee.ifa_name), text))
        }
        return found.sorted {
            let left = $0.name.hasPrefix("en") ? 0 : 1
            let right = $1.name.hasPrefix("en") ? 0 : 1
            return (left, $0.name) < (right, $1.name)
        }.map(\.address)
    }
}
