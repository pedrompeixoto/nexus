import Foundation

nonisolated struct HTTPRequest: Equatable, Sendable {
    var method: String
    var path: String
    /// By lowercase name.
    var headers: [String: String]
    var body: Data
}

/// Splits what a connection sends into requests. Only knows what an OTLP
/// exporter needs: HTTP/1.1 with a Content-Length.
nonisolated struct HTTPRequestReader: Sendable {
    enum Failure: Error, Equatable {
        case malformed, lengthRequired, tooLarge

        var status: String {
            switch self {
            case .malformed: "400 Bad Request"
            case .lengthRequired: "411 Length Required"
            case .tooLarge: "413 Content Too Large"
            }
        }
    }

    static let maxHeaderBytes = 32 * 1024

    let maxBodyBytes: Int
    private var buffer = Data()
    private var head: (request: HTTPRequest, length: Int)?

    init(maxBodyBytes: Int) { self.maxBodyBytes = maxBodyBytes }

    mutating func append(_ data: Data) { buffer.append(data) }

    /// Nil until a whole request has arrived.
    mutating func next() throws(Failure) -> HTTPRequest? {
        if head == nil {
            guard let end = buffer.prefix(Self.maxHeaderBytes).range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count >= Self.maxHeaderBytes { throw .tooLarge }
                return nil
            }
            let parsed = try Self.parse(buffer[buffer.startIndex ..< end.lowerBound])
            guard parsed.length <= maxBodyBytes else { throw .tooLarge }
            buffer = Data(buffer[end.upperBound...])
            head = parsed
        }
        guard let head, buffer.count >= head.length else { return nil }
        var request = head.request
        request.body = Data(buffer.prefix(head.length))
        buffer = Data(buffer.dropFirst(head.length))
        self.head = nil
        return request
    }

    private static func parse(_ data: Data) throws(Failure) -> (request: HTTPRequest, length: Int) {
        guard let text = String(data: data, encoding: .utf8) else { throw .malformed }
        var lines = text.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { throw .malformed }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon > line.startIndex else { throw .malformed }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // Two lengths could hide a second request in the first one's body.
            if name == "content-length", headers[name] != nil { throw .malformed }
            headers[name] = value
        }
        let request = HTTPRequest(method: String(start[0]), path: String(start[1]), headers: headers, body: Data())
        if headers["transfer-encoding"] != nil { throw .lengthRequired }
        guard let length = headers["content-length"] else {
            if request.method == "POST" { throw .lengthRequired }
            return (request, 0)
        }
        guard !length.isEmpty, length.utf8.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }), let count = Int(length) else {
            throw .malformed
        }
        return (request, count)
    }
}
