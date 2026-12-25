import Foundation

/// A request from a guest's phone. Only what the party page needs.
public struct HTTPRequest: Equatable, Sendable {
    public var method: String
    /// Without the query, e.g. "/api/state".
    public var path: String
    public var query: [String: String]
    public var body: Data

    public init(method: String, path: String, query: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }
}

public struct HTTPResponse: Equatable, Sendable {
    public var status: Int
    public var contentType: String
    public var body: Data

    public init(status: Int, contentType: String, body: Data) {
        self.status = status
        self.contentType = contentType
        self.body = body
    }

    public static func text(_ status: Int, _ message: String) -> HTTPResponse {
        HTTPResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data(message.utf8))
    }

    /// The bytes to send: status line, headers and body. Every reply closes
    /// the connection and forbids caching and content sniffing.
    public func serialized() -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Content Too Large"
        case 429: reason = "Too Many Requests"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "X-Content-Type-Options: nosniff\r\n"
        head += "Referrer-Policy: no-referrer\r\n"
        // The page is self-contained: nothing may load from anywhere else.
        head += "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; "
            + "style-src 'unsafe-inline'; connect-src 'self'; img-src 'self' blob:; base-uri 'none'; "
            + "form-action 'none'\r\n"
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }
}

/// Reads requests as they arrive from the network. Everything here comes
/// from strangers' phones, so it is strict and bounded.
public enum HTTPParser {
    public enum Result: Equatable, Sendable {
        /// More bytes are needed.
        case incomplete
        case request(HTTPRequest)
        /// Not acceptable: reply with this status and hang up.
        case invalid(status: Int)
    }

    /// Largest request accepted, headers and body together.
    public static let maximumBytes = 16_384
    public static let maximumBodyBytes = 4_096
    /// A photo, already made small by the page before it is sent.
    public static let maximumPhotoBytes = 600_000
    public static let photoPath = "/api/photo"

    /// Largest body accepted for a request to `path`.
    public static func bodyLimit(for path: String) -> Int {
        path == photoPath ? maximumPhotoBytes : maximumBodyBytes
    }

    public static func parse(_ data: Data) -> Result {
        let separator = Data([13, 10, 13, 10])
        guard let headEnd = data.range(of: separator) else {
            return data.count > maximumBytes ? .invalid(status: 413) : .incomplete
        }
        guard headEnd.lowerBound <= maximumBytes,
              let head = String(data: data[data.startIndex..<headEnd.lowerBound], encoding: .utf8)
        else { return .invalid(status: 400) }

        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return .invalid(status: 400) }
        let method = String(parts[0])
        guard method == "GET" || method == "POST" else { return .invalid(status: 405) }
        let target = String(parts[1])
        guard target.hasPrefix("/"), target.count <= 1_024 else { return .invalid(status: 400) }

        var length = 0
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length" {
                guard let parsed = Int(value), parsed >= 0 else { return .invalid(status: 400) }
                length = parsed
            } else if name == "transfer-encoding" {
                // Chunked bodies are not needed and not supported.
                return .invalid(status: 400)
            }
        }
        let barePath = target.firstIndex(of: "?").map { String(target[target.startIndex..<$0]) } ?? target
        guard length <= bodyLimit(for: barePath) else { return .invalid(status: 413) }
        if method == "GET", length > 0 { return .invalid(status: 400) }

        let bodyStart = headEnd.upperBound
        let available = data.endIndex - bodyStart
        guard available >= length else { return .incomplete }
        let body = Data(data[bodyStart..<(bodyStart + length)])

        var path = target
        var query: [String: String] = [:]
        if let mark = target.firstIndex(of: "?") {
            path = String(target[target.startIndex..<mark])
            for pair in target[target.index(after: mark)...].split(separator: "&") {
                let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let key = pieces.first.map(String.init)?.removingPercentEncoding, !key.isEmpty else { continue }
                let raw = pieces.count > 1 ? String(pieces[1]) : ""
                query[key] = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
        }
        return .request(HTTPRequest(method: method, path: path, query: query, body: body))
    }
}
