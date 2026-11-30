import Foundation

/// Minimal HTTP/1.1 request parser for the remote-control server. Returns `nil`
/// until `data` holds the full head plus `Content-Length` bytes of body.
public struct HTTPRequest: Equatable {
    public let method: String
    /// Path without the query string, split on "/" (empty parts dropped).
    public let path: [String]
    /// Header names lowercased.
    public let headers: [String: String]
    public let body: Data

    public static let maxHeadSize = 16 * 1024
    public static let maxBodySize = 64 * 1024

    public enum ParseError: Error { case tooLarge, malformed }

    /// `nil` = need more bytes; throws when the request can never become valid.
    public static func parse(_ data: Data) throws -> HTTPRequest? {
        guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > maxHeadSize { throw ParseError.tooLarge }
            return nil
        }
        guard headEnd.lowerBound <= maxHeadSize,
              let head = String(data: data[data.startIndex..<headEnd.lowerBound], encoding: .utf8)
        else { throw ParseError.malformed }

        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3 else { throw ParseError.malformed }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0 else { throw ParseError.malformed }
        guard length <= maxBodySize else { throw ParseError.tooLarge }
        let bodyStart = headEnd.upperBound
        guard data.count - (bodyStart - data.startIndex) >= length else { return nil }

        let target = requestLine[1].split(separator: "?", maxSplits: 1).first ?? ""
        return HTTPRequest(
            method: String(requestLine[0]),
            path: target.split(separator: "/").map(String.init),
            headers: headers,
            body: data[bodyStart..<(bodyStart + length)])
    }
}
