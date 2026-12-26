import Foundation
import Network
import CryptoKit

/// Zero-dependency native HTTP REST + RFC 6455 WebSocket server on 127.0.0.1:48955
/// Powers the Freedeck (.sdPlugin) integration, Stream Deck+ dials, and local automation.
public final class ControlServer {
    public static let maxRequestBodyBytes = 16_777_216

    public enum ChunkedDecodeResult: Equatable {
        case complete(Data)
        case incomplete
        case invalid
    }

    public let port: UInt16
    public private(set) var boundPort: UInt16 = 0
    public private(set) var isRunning: Bool = false
    public private(set) var connectedClients: Int = 0

    public var onReady: ((UInt16) -> Void)?
    public var onGetState: (() -> [String: Any])?
    public var onAction: (([String: Any]) -> [String: Any])?
    public var onGetVoiceLabRecordings: (() -> [String: Any])?
    public var onGetVoiceLabRecordingById: ((String) -> [String: Any]?)?
    public var onGetMCPInfo: (() -> [String: Any])?
    public var onMCPRequest: ((Data) async -> Data?)?
    public var mcpAuthToken: String?
    public var requireMCPAuth: Bool = true

    public func setMCPAuthToken(_ token: String?) {
        queue.sync {
            self.mcpAuthToken = token
        }
    }

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.kitze.voxcore.controlserver")
    private var wsClients: [ObjectIdentifier: NWConnection] = [:]

    public init(port: UInt16 = 48955) {
        self.port = port
    }

    public func start() {
        stop()
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort: NWEndpoint.Port = (port == 0) ? .any : NWEndpoint.Port(rawValue: port)!
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { [weak self] st in
                if case .ready = st, let self = self {
                    self.isRunning = true
                    let actual = listener.port?.rawValue ?? self.port
                    self.boundPort = actual
                    self.onReady?(actual)
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            isRunning = false
            boundPort = 0
        }
    }

    public func stop() {
        isRunning = false
        boundPort = 0
        listener?.cancel()
        listener = nil
        queue.async { [weak self] in
            guard let self = self else { return }
            for (_, c) in self.wsClients { c.cancel() }
            self.wsClients.removeAll()
            self.connectedClients = 0
        }
    }

    public func broadcastState() {
        queue.async { [weak self] in
            guard let self = self, !self.wsClients.isEmpty, let state = self.onGetState?() else { return }
            let envelope: [String: Any] = ["event": "state", "data": state]
            guard let jsonData = try? JSONSerialization.data(withJSONObject: envelope),
                  let text = String(data: jsonData, encoding: .utf8) else { return }
            let frame = Self.makeWSFrame(text: text)
            for (_, conn) in self.wsClients {
                conn.send(content: frame, completion: .idempotent)
            }
        }
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled:
                self?.removeWSClient(conn)
            default: break
            }
        }
        conn.start(queue: queue)
        readHTTPRequest(conn, accumulated: Data())
    }

    private func removeWSClient(_ conn: NWConnection) {
        let key = ObjectIdentifier(conn)
        if wsClients.removeValue(forKey: key) != nil {
            connectedClients = wsClients.count
        }
    }

    internal static func decodeChunkedBody(_ data: Data) -> ChunkedDecodeResult {
        let crlf = Data("\r\n".utf8)
        let doubleCRLF = Data("\r\n\r\n".utf8)
        var decoded = Data()
        var idx = data.startIndex

        while true {
            guard let lineEnd = data.range(of: crlf, options: [], in: idx..<data.endIndex) else {
                return .incomplete
            }
            let lineData = data.subdata(in: idx..<lineEnd.lowerBound)
            guard let lineStr = String(data: lineData, encoding: .ascii) else {
                return .invalid
            }
            let sizeToken = lineStr.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]
                .trimmingCharacters(in: .whitespaces)
            guard !sizeToken.isEmpty, let chunkSize = Int(sizeToken, radix: 16), chunkSize >= 0 else {
                return .invalid
            }

            idx = lineEnd.upperBound
            if chunkSize == 0 {
                if data.distance(from: idx, to: data.endIndex) < 2 {
                    return .incomplete
                }
                let nextTwo = data.subdata(in: idx..<data.index(idx, offsetBy: 2))
                if nextTwo == crlf {
                    return .complete(decoded)
                }
                // Optional trailer headers terminated by CRLF CRLF
                if data.range(of: doubleCRLF, options: [], in: idx..<data.endIndex) != nil {
                    return .complete(decoded)
                }
                return .incomplete
            }

            guard chunkSize <= maxRequestBodyBytes - decoded.count else {
                return .invalid
            }
            let remaining = data.distance(from: idx, to: data.endIndex)
            if remaining < chunkSize + 2 {
                return .incomplete
            }
            let chunkEnd = data.index(idx, offsetBy: chunkSize)
            let trailerEnd = data.index(chunkEnd, offsetBy: 2)
            guard data.subdata(in: chunkEnd..<trailerEnd) == crlf else {
                return .invalid
            }
            decoded.append(data.subdata(in: idx..<chunkEnd))
            idx = trailerEnd
        }
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let digestA = Array(SHA256.hash(data: Data(a.utf8)))
        let digestB = Array(SHA256.hash(data: Data(b.utf8)))
        var diff: UInt8 = 0
        for i in 0..<digestA.count {
            diff |= digestA[i] ^ digestB[i]
        }
        return diff == 0
    }

    private func isMCPAuthorized(headers: [String: String]) -> Bool {
        if !requireMCPAuth { return true }
        guard let expected = mcpAuthToken, !expected.isEmpty else { return false }
        guard let raw = headers["authorization"] else { return false }
        let parts = raw.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].caseInsensitiveCompare("Bearer") == .orderedSame else {
            return false
        }
        let presented = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.constantTimeEqual(presented, expected)
    }

    private func readHTTPRequest(_ conn: NWConnection, accumulated: Data, sentContinue: Bool = false) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            guard let data = data, !data.isEmpty, error == nil else {
                conn.cancel()
                return
            }
            var buf = accumulated
            buf.append(data)

            guard let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if !isComplete && buf.count < 32768 {
                    self.readHTTPRequest(conn, accumulated: buf, sentContinue: sentContinue)
                } else {
                    conn.cancel()
                }
                return
            }

            let headerData = buf.subdata(in: 0..<headerEnd.lowerBound)
            let bodyStart = headerEnd.upperBound
            guard let headerStr = String(data: headerData, encoding: .utf8) else {
                conn.cancel(); return
            }

            let lines = headerStr.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else { conn.cancel(); return }
            let parts = requestLine.split(separator: " ")
            let method = parts.count > 0 ? String(parts[0]) : "GET"
            let path   = parts.count > 1 ? String(parts[1]) : "/"

            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                if let colon = line.firstIndex(of: ":") {
                    let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    headers[k] = v
                }
            }

            // Upgrade to RFC 6455 WebSocket if requested
            if headers["upgrade"]?.lowercased() == "websocket", let wsKey = headers["sec-websocket-key"] {
                self.upgradeToWebSocket(conn, key: wsKey)
                return
            }

            let currentBody = buf.subdata(in: bodyStart..<buf.count)
            let wantsContinue = (headers["expect"]?.lowercased() == "100-continue") && !sentContinue

            if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
                switch Self.decodeChunkedBody(currentBody) {
                case .complete(let decoded):
                    self.handleHTTP(conn, method: method, path: path, headers: headers, body: decoded)
                case .incomplete:
                    if !isComplete && buf.count < Self.maxRequestBodyBytes {
                        if wantsContinue {
                            conn.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                        }
                        self.readHTTPRequest(conn, accumulated: buf, sentContinue: sentContinue || wantsContinue)
                    } else {
                        self.sendHTTP(conn, status: "400 Bad Request", json: ["error": "Incomplete chunked body"])
                    }
                case .invalid:
                    self.sendHTTP(conn, status: "400 Bad Request", json: ["error": "Invalid chunked encoding"])
                }
                return
            }

            // Read full HTTP body if Content-Length specified
            let contentLength = Int(headers["content-length"] ?? "0") ?? 0
            if contentLength < 0 {
                self.sendHTTP(conn, status: "400 Bad Request", json: ["error": "Invalid Content-Length"])
                return
            }
            if contentLength > Self.maxRequestBodyBytes {
                self.sendHTTP(conn, status: "413 Payload Too Large", json: ["error": "Request body exceeds limit"])
                return
            }
            if currentBody.count < contentLength {
                if !isComplete {
                    if wantsContinue {
                        conn.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                    }
                    self.readHTTPRequest(conn, accumulated: buf, sentContinue: sentContinue || wantsContinue)
                } else {
                    self.sendHTTP(conn, status: "400 Bad Request", json: ["error": "Incomplete request body"])
                }
                return
            }

            let bodySlice = contentLength > 0 ? Data(currentBody.prefix(contentLength)) : Data()
            self.handleHTTP(conn, method: method, path: path, headers: headers, body: bodySlice)
        }
    }

    private func handleHTTP(_ conn: NWConnection, method: String, path: String, headers: [String: String], body: Data) {
        let cleanPath = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        if method == "OPTIONS" {
            sendHTTP(conn, status: "204 No Content", json: nil)
            return
        }
        if cleanPath == "/mcp" || cleanPath == "/mcp/" {
            guard isMCPAuthorized(headers: headers) else {
                sendHTTP(
                    conn,
                    status: "401 Unauthorized",
                    json: ["error": "Unauthorized", "message": "Missing or invalid Bearer token"],
                    extraHeaders: [("WWW-Authenticate", "Bearer realm=\"voxcore-mcp\"")]
                )
                return
            }
            if method == "POST" {
                guard let handler = onMCPRequest else {
                    sendHTTP(conn, status: "503 Service Unavailable", json: ["error": "MCP handler unavailable"])
                    return
                }
                Task { [weak self] in
                    let reply = await handler(body)
                    guard let self = self else { return }
                    if let reply = reply {
                        self.sendRawHTTP(conn, status: "200 OK", contentType: "application/json", body: reply)
                    } else {
                        self.sendRawHTTP(conn, status: "202 Accepted", contentType: "application/json", body: Data())
                    }
                }
                return
            }
            if method == "GET" {
                if headers["accept"]?.lowercased().contains("text/event-stream") == true {
                    sendHTTP(
                        conn,
                        status: "405 Method Not Allowed",
                        json: ["error": "SSE stream not supported; use POST /mcp"],
                        extraHeaders: [("Allow", "POST, OPTIONS")]
                    )
                    return
                }
                let actualPort = boundPort > 0 ? boundPort : port
                let info = onGetMCPInfo?() ?? [
                    "name": "powerwave",
                    "protocol": "mcp-streamable-http",
                    "endpoint": "http://127.0.0.1:\(actualPort)/mcp",
                    "mcpAuthRequired": requireMCPAuth
                ]
                sendHTTP(conn, status: "200 OK", json: info)
                return
            }
            sendHTTP(
                conn,
                status: "405 Method Not Allowed",
                json: ["error": "Method not allowed"],
                extraHeaders: [("Allow", "POST, OPTIONS")]
            )
            return
        }
        if method == "GET" && (cleanPath == "/api/state" || cleanPath == "/health" || cleanPath == "/") {
            let state = onGetState?() ?? ["ok": true]
            sendHTTP(conn, status: "200 OK", json: state)
            return
        }
        if method == "GET" && cleanPath == "/api/voice-lab/recordings" {
            let result = onGetVoiceLabRecordings?() ?? ["count": 0, "recordings": []]
            sendHTTP(conn, status: "200 OK", json: result)
            return
        }
        if method == "GET" && cleanPath.hasPrefix("/api/voice-lab/recordings/") {
            let rawID = String(cleanPath.dropFirst("/api/voice-lab/recordings/".count))
            let id = rawID.removingPercentEncoding ?? rawID
            guard !id.isEmpty, !id.contains("/"), !id.contains("\\"), !id.contains("..") else {
                sendHTTP(conn, status: "400 Bad Request", json: ["error": "Invalid recording id"])
                return
            }
            if let item = onGetVoiceLabRecordingById?(id) {
                sendHTTP(conn, status: "200 OK", json: item)
            } else {
                sendHTTP(conn, status: "404 Not Found", json: ["error": "Recording not found", "id": id])
            }
            return
        }
        if method == "POST" && cleanPath == "/api/action" {
            let payload = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let result = onAction?(payload) ?? ["ok": false, "error": "No handler"]
            sendHTTP(conn, status: "200 OK", json: result)
            return
        }
        sendHTTP(conn, status: "404 Not Found", json: ["error": "Not found", "path": cleanPath])
    }

    private func sendHTTP(_ conn: NWConnection, status: String, json: [String: Any]?, extraHeaders: [(String, String)] = []) {
        let bodyData: Data
        if let json = json, let d = try? JSONSerialization.data(withJSONObject: json) {
            bodyData = d
        } else {
            bodyData = Data()
        }
        sendRawHTTP(conn, status: status, contentType: "application/json", body: bodyData, extraHeaders: extraHeaders)
    }

    private func sendRawHTTP(_ conn: NWConnection, status: String, contentType: String, body bodyData: Data, extraHeaders: [(String, String)] = []) {
        var resp = "HTTP/1.1 \(status)\r\n"
        resp += "Content-Type: \(contentType)\r\n"
        resp += "Access-Control-Allow-Origin: *\r\n"
        resp += "Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS\r\n"
        resp += "Access-Control-Allow-Headers: Content-Type, Accept, Authorization, Mcp-Session-Id, MCP-Protocol-Version\r\n"
        for (name, value) in extraHeaders {
            resp += "\(name): \(value)\r\n"
        }
        resp += "Content-Length: \(bodyData.count)\r\n"
        resp += "Connection: close\r\n\r\n"
        var packet = Data(resp.utf8)
        packet.append(bodyData)
        conn.send(content: packet, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func upgradeToWebSocket(_ conn: NWConnection, key: String) {
        let magic = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        let accept = Data(digest).base64EncodedString()

        let handshake =
            "HTTP/1.1 101 Switching Protocols\r\n" +
            "Upgrade: websocket\r\n" +
            "Connection: Upgrade\r\n" +
            "Sec-WebSocket-Accept: \(accept)\r\n\r\n"

        conn.send(content: Data(handshake.utf8), completion: .contentProcessed { [weak self] err in
            guard let self = self, err == nil else { conn.cancel(); return }
            self.wsClients[ObjectIdentifier(conn)] = conn
            self.connectedClients = self.wsClients.count

            // Send initial state snapshot immediately
            if let state = self.onGetState?(),
               let d = try? JSONSerialization.data(withJSONObject: ["event": "state", "data": state]),
               let text = String(data: d, encoding: .utf8) {
                conn.send(content: Self.makeWSFrame(text: text), completion: .idempotent)
            }
            self.readWSFrames(conn, buffer: Data())
        })
    }

    private func readWSFrames(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 2, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            guard let data = data, !data.isEmpty, error == nil else {
                self.removeWSClient(conn)
                conn.cancel()
                return
            }
            var buf = buffer
            buf.append(data)

            while buf.count >= 2 {
                let b0 = buf[buf.startIndex]
                let b1 = buf[buf.startIndex + 1]
                let opcode = b0 & 0x0F
                let masked = (b1 & 0x80) != 0
                var payloadLen = Int(b1 & 0x7F)
                var offset = 2

                if payloadLen == 126 {
                    guard buf.count >= 4 else { break }
                    payloadLen = (Int(buf[buf.startIndex + 2]) << 8) | Int(buf[buf.startIndex + 3])
                    offset = 4
                } else if payloadLen == 127 {
                    guard buf.count >= 10 else { break }
                    payloadLen = 0
                    for i in 0..<8 {
                        payloadLen = (payloadLen << 8) | Int(buf[buf.startIndex + 2 + i])
                    }
                    offset = 10
                }

                let maskBytes = masked ? 4 : 0
                guard buf.count >= offset + maskBytes + payloadLen else { break }

                var payload = Data(count: payloadLen)
                if masked {
                    let maskStart = buf.startIndex + offset
                    let dataStart = maskStart + 4
                    for i in 0..<payloadLen {
                        payload[i] = buf[dataStart + i] ^ buf[maskStart + (i & 3)]
                    }
                } else {
                    let dataStart = buf.startIndex + offset
                    payload = buf.subdata(in: dataStart..<(dataStart + payloadLen))
                }
                buf.removeFirst(offset + maskBytes + payloadLen)

                if opcode == 0x8 { // Close
                    self.removeWSClient(conn)
                    conn.cancel()
                    return
                } else if opcode == 0x9 { // Ping -> Pong
                    var pong = Data([0x8A, UInt8(min(125, payload.count))])
                    pong.append(payload.prefix(125))
                    conn.send(content: pong, completion: .idempotent)
                } else if opcode == 0x1 { // Text JSON command
                    if let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
                        let resp = self.onAction?(obj) ?? ["ok": true]
                        if let d = try? JSONSerialization.data(withJSONObject: ["event": "reply", "data": resp]),
                           let txt = String(data: d, encoding: .utf8) {
                            conn.send(content: Self.makeWSFrame(text: txt), completion: .idempotent)
                        }
                    }
                }
            }

            if !isComplete {
                self.readWSFrames(conn, buffer: buf)
            } else {
                self.removeWSClient(conn)
                conn.cancel()
            }
        }
    }

    private static func makeWSFrame(text: String) -> Data {
        let payload = Data(text.utf8)
        var frame = Data([0x81])
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else if payload.count < 65536 {
            frame.append(126)
            frame.append(UInt8((payload.count >> 8) & 0xFF))
            frame.append(UInt8(payload.count & 0xFF))
        } else {
            frame.append(127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((payload.count >> shift) & 0xFF))
            }
        }
        frame.append(payload)
        return frame
    }
}
