// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation

// Zenith fork: the HTTP/1.1 LocalSend needs, as pure parsing: request and
// response heads, query strings, bodies framed by Content-Length or chunked,
// and the bytes of a response or request to write. LocalSendHTTP drives it
// over Network.framework; the tests feed it bytes directly.

/// A request's first line and headers.
struct LocalSendHTTPHead: Equatable {
    var method: String
    var path: String
    var query: [String: String]
    /// Names lowercased.
    var headers: [String: String]

    var contentLength: Int64? { headers["content-length"].flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }
    var isChunked: Bool { headers["transfer-encoding"]?.lowercased().contains("chunked") == true }
    var expectsContinue: Bool { headers["expect"]?.lowercased() == "100-continue" }
    var wantsClose: Bool { headers["connection"]?.lowercased().contains("close") == true }

    /// How the body that follows is framed. A request without a length or
    /// chunking has none.
    var framing: LocalSendBodyReader.Framing {
        if isChunked { return .chunked }
        if let length = contentLength, length > 0 { return .length(length) }
        return .none
    }
}

/// A response's status and headers.
struct LocalSendHTTPStatusHead: Equatable {
    var status: Int
    var headers: [String: String]

    var contentLength: Int64? { headers["content-length"].flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }

    /// 1xx, 204 and 304 carry no body; otherwise the length, chunks or the
    /// connection closing frames it.
    var framing: LocalSendBodyReader.Framing {
        if (100..<200).contains(status) || status == 204 || status == 304 { return .none }
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true { return .chunked }
        if let length = contentLength { return length > 0 ? .length(length) : .none }
        return .untilClose
    }
}

enum LocalSendHTTPParser {
    /// The most a head may take before the connection is dropped.
    static let maximumHeadBytes = 32 * 1024
    private static let separator = Data([13, 10, 13, 10])

    /// The offset just past the blank line that ends a head, if it arrived.
    static func headEnd(in buffer: Data) -> Int? {
        guard let range = buffer.range(of: separator) else { return nil }
        return range.upperBound - buffer.startIndex
    }

    static func request(_ head: Data) -> LocalSendHTTPHead? {
        guard let (first, headers) = lines(head) else { return nil }
        let parts = first.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        let target = String(parts[1])
        let (path, query) = split(target: target)
        return LocalSendHTTPHead(method: String(parts[0]).uppercased(), path: path, query: query, headers: headers)
    }

    static func response(_ head: Data) -> LocalSendHTTPStatusHead? {
        guard let (first, headers) = lines(head) else { return nil }
        let parts = first.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/1."), let status = Int(parts[1]),
              (100...599).contains(status) else { return nil }
        return LocalSendHTTPStatusHead(status: status, headers: headers)
    }

    private static func lines(_ head: Data) -> (String, [String: String])? {
        guard let text = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) else { return nil }
        let lines = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            headers[name] = headers[name].map { $0 + ", " + value } ?? value
        }
        return (first, headers)
    }

    /// "/a/b?x=1&y=%20" → ("/a/b", ["x": "1", "y": " "]).
    static func split(target: String) -> (path: String, query: [String: String]) {
        guard let mark = target.firstIndex(of: "?") else { return (target, [:]) }
        var query: [String: String] = [:]
        for pair in target[target.index(after: mark)...].split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawName = parts.first else { continue }
            let decode: (Substring) -> String = {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0)
            }
            let name = decode(rawName)
            guard !name.isEmpty else { continue }
            query[name] = parts.count > 1 ? decode(parts[1]) : ""
        }
        return (String(target[..<mark]), query)
    }

    /// A query string from pairs, in order, each value percent-encoded.
    static func queryString(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return pairs.map { name, value in
            (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name) + "="
                + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
        }.joined(separator: "&")
    }
}

/// Reads one body off a byte stream, whatever its framing, handing back the
/// body's bytes as they come and whatever follows it.
struct LocalSendBodyReader {
    enum Framing: Equatable {
        case none
        case length(Int64)
        case chunked
        /// Until the connection closes (a response without a length).
        case untilClose
    }

    struct Step: Equatable {
        var body = Data()
        var finished = false
        var failed = false
        /// Bytes past the body: the start of the next message.
        var leftover = Data()
    }

    private enum ChunkState: Equatable { case size, data(Int64), dataEnd, trailer }

    let framing: Framing
    private var remaining: Int64 = 0
    private var chunk = ChunkState.size
    private var line = Data()
    private(set) var isFinished = false
    /// The longest chunk-size or trailer line accepted.
    private static let maximumLine = 4096

    init(_ framing: Framing) {
        self.framing = framing
        if case .length(let length) = framing { remaining = length }
        if framing == .none { isFinished = true }
    }

    mutating func feed(_ data: Data) -> Step {
        var step = Step()
        guard !isFinished else {
            step.finished = true
            step.leftover = data
            return step
        }
        switch framing {
        case .none:
            step.finished = true
            step.leftover = data
        case .untilClose:
            step.body = data
        case .length:
            let take = Int(min(Int64(data.count), remaining))
            step.body = data.prefix(take)
            remaining -= Int64(take)
            if remaining == 0 {
                isFinished = true
                step.finished = true
                step.leftover = data.dropFirst(take)
            }
        case .chunked:
            var index = data.startIndex
            while index < data.endIndex, !isFinished {
                switch chunk {
                case .size, .trailer, .dataEnd:
                    let byte = data[index]
                    index += 1
                    // After a chunk's data comes exactly CRLF.
                    if chunk == .dataEnd, byte != (line.isEmpty ? 13 : 10) {
                        step.failed = true
                        return step
                    }
                    line.append(byte)
                    guard line.count <= Self.maximumLine else {
                        step.failed = true
                        return step
                    }
                    guard line.count >= 2, line.suffix(2) == Data([13, 10]) else { continue }
                    let text = String(decoding: line.dropLast(2), as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    switch chunk {
                    case .size:
                        let hex = text.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                        guard let size = Int64(hex, radix: 16), size >= 0 else {
                            step.failed = true
                            return step
                        }
                        chunk = size == 0 ? .trailer : .data(size)
                    case .dataEnd:
                        guard text.isEmpty else {
                            step.failed = true
                            return step
                        }
                        chunk = .size
                    case .trailer:
                        if text.isEmpty { isFinished = true }
                    case .data:
                        break
                    }
                case .data(let left):
                    let take = Int(min(Int64(data.endIndex - index), left))
                    step.body.append(data[index..<(index + take)])
                    index += take
                    chunk = left - Int64(take) == 0 ? .dataEnd : .data(left - Int64(take))
                }
            }
            if isFinished {
                step.finished = true
                step.leftover = data[index...]
            }
        }
        return step
    }

    /// The connection closed: only a body read until the close ends well.
    mutating func closed() -> Bool {
        if framing == .untilClose { isFinished = true }
        return isFinished
    }
}

/// A response to write: the status, a JSON body or none.
struct LocalSendHTTPResponse: Equatable {
    var status: Int
    var body = Data()
    var contentType: String? = nil

    static func json(_ data: Data, status: Int = 200) -> LocalSendHTTPResponse {
        LocalSendHTTPResponse(status: status, body: data, contentType: "application/json")
    }

    static func status(_ status: Int) -> LocalSendHTTPResponse { LocalSendHTTPResponse(status: status) }

    static func reason(_ status: Int) -> String {
        switch status {
        case 100: return "Continue"
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Entity"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }

    func serialized(keepAlive: Bool) -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        if let contentType { head += "Content-Type: \(contentType)\r\n" }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// The head a request starts with; its body follows separately.
    static func requestHead(method: String, target: String, host: String, port: Int, contentLength: Int64?,
                            contentType: String? = nil) -> Data {
        var head = "\(method) \(target) HTTP/1.1\r\nHost: \(host.contains(":") ? "[\(host)]" : host):\(port)\r\n"
        head += "User-Agent: Zenith\r\nAccept: */*\r\nConnection: close\r\n"
        if let contentType { head += "Content-Type: \(contentType)\r\n" }
        if let contentLength { head += "Content-Length: \(contentLength)\r\n" }
        return Data((head + "\r\n").utf8)
    }
}
