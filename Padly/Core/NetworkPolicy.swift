import Darwin
import Foundation
import SystemConfiguration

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
        guard hostHeader.count <= 260, hostHeader.range(of: #"^(\[::1\]|[A-Za-z0-9.-]+)(:[0-9]{1,5})?$"#, options: .regularExpression) != nil else { return false }
        let host: String
        if hostHeader.hasPrefix("[") {
            host = String(hostHeader.dropFirst().prefix { $0 != "]" })
            return host == "::1"
        }
        host = String(hostHeader.prefix { $0 != ":" }).lowercased()
        if host == "localhost" || host == "127.0.0.1" { return true }
        if host.hasSuffix(".local") { return host == ownLocalName() }
        return localAddresses().contains(host)
    }

    static func ownLocalName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return name.lowercased() + ".local"
    }

    static func isForbiddenTarget(_ bytes: [UInt8]) -> Bool {
        if bytes.count == 4 {
            return bytes[0] == 0 || bytes[0] == 127 || (bytes[0] == 169 && bytes[1] == 254) || bytes[0] >= 224
        }
        if bytes.count == 16 {
            if bytes[..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff { return isForbiddenTarget(Array(bytes[12...])) }
            if bytes.allSatisfy({ $0 == 0 }) || (bytes[..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1) { return true }
            return bytes[0] == 0xff || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80)
        }
        return true
    }

    static func isPrivate(_ bytes: [UInt8]) -> Bool {
        if bytes.count == 4 { return isAllowed(address: bytes) || (bytes[0] == 100 && (64...127).contains(bytes[1])) }
        if bytes.count == 16 {
            if bytes[..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff { return isPrivate(Array(bytes[12...])) }
            return bytes[0] & 0xfe == 0xfc
        }
        return false
    }

    static func resolve(_ host: String) -> [[UInt8]] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0 else { return [] }
        defer { freeaddrinfo(result) }
        var found: [[UInt8]] = []
        var current = result
        while let entry = current {
            defer { current = entry.pointee.ai_next }
            guard let address = entry.pointee.ai_addr else { continue }
            if address.pointee.sa_family == UInt8(AF_INET) {
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    var value = pointer.pointee.sin_addr
                    found.append(withUnsafeBytes(of: &value) { Array($0) })
                }
            } else if address.pointee.sa_family == UInt8(AF_INET6) {
                address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    var value = pointer.pointee.sin6_addr
                    found.append(withUnsafeBytes(of: &value) { Array($0) })
                }
            }
        }
        return found
    }

    static func checkTarget(_ host: String) throws {
        let addresses = resolve(host)
        guard !addresses.isEmpty else { throw PluginError("Die Adresse \(host) ist nicht erreichbar.") }
        let homeNetwork = ipv4Bytes(host) != nil || host.hasSuffix(".local")
        for address in addresses {
            if isForbiddenTarget(address) || (!homeNetwork && isPrivate(address)) {
                throw PluginError("Die Adresse \(host) zeigt auf ein nicht erlaubtes Ziel.")
            }
        }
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
