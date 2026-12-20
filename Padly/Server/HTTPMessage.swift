import CryptoKit
import Foundation

struct HTTPRequest: Equatable, Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    enum ParseResult: Equatable {
        case incomplete
        case invalid
        case complete(HTTPRequest, consumed: Int)
    }

    static let maximumHeaderBytes = 16_384
    static let maximumBodyBytes = 4_096

    static func parse(_ buffer: Data) -> ParseResult {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > maximumHeaderBytes ? .invalid : .incomplete
        }
        let headerLength = end.lowerBound - buffer.startIndex
        guard headerLength <= maximumHeaderBytes,
              let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].lowercased()
            guard headers[name] == nil else { return .invalid }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return .invalid }
        var length = 0
        if let declared = headers["content-length"] {
            guard let value = Int(declared), (0...maximumBodyBytes).contains(value) else { return .invalid }
            length = value
        }
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return .incomplete }
        let target = String(requestLine[1])
        let request = HTTPRequest(
            method: String(requestLine[0]),
            path: String(target.prefix { $0 != "?" }),
            headers: headers,
            body: Data(buffer[bodyStart..<bodyStart + length])
        )
        return .complete(request, consumed: bodyStart + length - buffer.startIndex)
    }

    var isWebSocketUpgrade: Bool {
        headers["upgrade"]?.lowercased() == "websocket"
            && headers["sec-websocket-version"] == "13"
            && headers["sec-websocket-key"] != nil
    }

    var hasSameOrigin: Bool {
        guard let origin = headers["origin"] else { return true }
        return origin == "http://" + (headers["host"] ?? "")
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    static func json(_ status: Int, _ value: some Encodable) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: (try? JSONEncoder().encode(value)) ?? Data())
    }

    static func text(_ status: Int, _ message: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(message.utf8))
    }

    func serialized(host: String?) -> Data {
        let reasons = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 429: "Too Many Requests", 500: "Internal Server Error"]
        var lines = ["HTTP/1.1 \(status) \(reasons[status] ?? "Error")"]
        let socket = host.map { " ws://\($0)" } ?? ""
        var all = [
            "Content-Length": String(body.count),
            "Connection": "close",
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
            "X-Frame-Options": "DENY",
            "Referrer-Policy": "no-referrer",
            "Content-Security-Policy": "default-src 'self'; img-src 'self' data:; connect-src 'self'\(socket); base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
        ]
        all.merge(headers) { _, new in new }
        lines += all.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(body)
        return data
    }

    static func webSocketAccept(key: String) -> Data {
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let accept = Data(digest).base64EncodedString()
        return Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8)
    }
}
