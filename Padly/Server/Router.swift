import Foundation

@MainActor
struct Router {
    let service: DeckService
    let asset: (String) -> Data?
    let symbol: (String) -> Data?

    private static let files = [
        "/": ("index.html", "text/html; charset=utf-8"),
        "/app.js": ("app.js", "text/javascript; charset=utf-8"),
        "/style.css": ("style.css", "text/css; charset=utf-8")
    ]

    private struct PairRequest: Decodable {
        var code: String
        var name: String
    }

    private struct PairReply: Encodable {
        var token: String?
        var message: String?
    }

    func respond(to request: HTTPRequest, client: String) -> HTTPResponse {
        guard let host = request.headers["host"], NetworkPolicy.isAllowed(hostHeader: host) else {
            return .text(403, "Forbidden")
        }
        if request.path == "/api/pair" {
            return pair(request, client: client)
        }
        guard request.method == "GET" else { return .text(405, "Method Not Allowed") }
        if let (name, type) = Self.files[request.path], let data = asset(name) {
            return HTTPResponse(status: 200, headers: ["Content-Type": type], body: data)
        }
        if request.path.hasPrefix("/symbols/"), request.path.hasSuffix(".png") {
            let name = String(request.path.dropFirst("/symbols/".count).dropLast(".png".count))
            if SymbolCatalog.names.contains(name) || service.plugins?.liveSymbols.contains(name) == true || service.store.config.pages.contains(where: { $0.buttons.contains { $0.symbol == name } }),
               let data = symbol(name) {
                return HTTPResponse(status: 200, headers: ["Content-Type": "image/png", "Cache-Control": "max-age=86400"], body: data)
            }
        }
        return .text(404, "Not Found")
    }

    private func pair(_ request: HTTPRequest, client: String) -> HTTPResponse {
        guard request.method == "POST" else { return .text(405, "Method Not Allowed") }
        guard request.hasSameOrigin, request.headers["content-type"]?.hasPrefix("application/json") == true else {
            return .text(403, "Forbidden")
        }
        guard let body = try? JSONDecoder().decode(PairRequest.self, from: request.body) else {
            return .json(400, PairReply(message: "Die Anfrage ist unvollständig."))
        }
        switch service.gate.attempt(body.code, client: client) {
        case .accepted:
            do {
                return .json(200, PairReply(token: try service.registry.issue(name: body.name).token))
            } catch {
                return .json(500, PairReply(message: "Die Kopplung konnte am Mac nicht gespeichert werden."))
            }
        case .wrongCode(let left):
            return .json(401, PairReply(message: left == 1 ? "Falscher Code. Noch 1 Versuch." : "Falscher Code. Noch \(left) Versuche."))
        case .locked(let seconds):
            return .json(429, PairReply(message: "Zu viele Fehlversuche. Neuer Versuch in \(seconds) Sekunden."))
        }
    }
}
