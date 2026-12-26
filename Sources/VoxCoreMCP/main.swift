import Foundation

/// Stdio-to-HTTP MCP bridge for PowerWave (`powerwave-mcp`).
/// Proxies newline-delimited JSON-RPC 2.0 MCP messages on stdin/stdout to PowerWave.app's local HTTP MCP server.
@main
struct VoxCoreMCPBridge {
    private static func resolveTokenFileURL() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let explicitFile = (env["POWERWAVE_MCP_TOKEN_FILE"] ?? env["VOXCORE_MCP_TOKEN_FILE"]),
           !explicitFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: explicitFile)
        }
        if let dataDir = (env["POWERWAVE_DATA_DIR"] ?? env["VOXCORE_DATA_DIR"]),
           !dataDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("mcp-token")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let isDev = (env["POWERWAVE_DEV"] == "1" || env["VOXCORE_DEV"] == "1")
        let folder = isDev ? "PowerWave Dev" : "PowerWave"
        return appSupport.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("mcp-token")
    }

    private static func loadToken(tokenFileURL: URL) -> String? {
        if let envToken = (ProcessInfo.processInfo.environment["POWERWAVE_MCP_TOKEN"] ?? ProcessInfo.processInfo.environment["VOXCORE_MCP_TOKEN"])?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envToken.isEmpty {
            return envToken
        }
        guard let raw = try? String(contentsOf: tokenFileURL, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func writeJSONRPCError(forBody body: Data, code: Int, message: String) {
        guard let parsed = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let id = parsed["id"] else {
            return
        }
        let errObj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message,
            ],
        ]
        if let errData = try? JSONSerialization.data(withJSONObject: errObj),
           let errStr = String(data: errData, encoding: .utf8) {
            FileHandle.standardOutput.write(Data((errStr + "\n").utf8))
        }
    }

    static func main() async {
        let env = ProcessInfo.processInfo.environment
        let isDev = (env["POWERWAVE_DEV"] == "1" || env["VOXCORE_DEV"] == "1")
        let defaultPort = isDev ? "48956" : "48955"
        let port = env["POWERWAVE_PORT"] ?? env["VOXCORE_PORT"] ?? defaultPort
        let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")!
        let tokenFileURL = resolveTokenFileURL()
        var currentToken = loadToken(tokenFileURL: tokenFileURL)

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 300
        let session = URLSession(configuration: sessionConfig)

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let body = trimmed.data(using: .utf8) else { continue }

            func makeRequest(token: String?) -> URLRequest {
                var req = URLRequest(url: endpoint)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
                if let token = token, !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
                req.httpBody = body
                return req
            }

            do {
                var (data, resp) = try await session.data(for: makeRequest(token: currentToken))
                if let http = resp as? HTTPURLResponse, http.statusCode == 401 {
                    let refreshed = loadToken(tokenFileURL: tokenFileURL)
                    if let refreshed = refreshed, !refreshed.isEmpty {
                        currentToken = refreshed
                        (data, resp) = try await session.data(for: makeRequest(token: refreshed))
                    }
                }

                if let http = resp as? HTTPURLResponse {
                    if http.statusCode == 401 {
                        writeJSONRPCError(
                            forBody: body,
                            code: -32001,
                            message: "Unauthorized on 127.0.0.1:\(port)/mcp. Check Bearer token file at \(tokenFileURL.path)"
                        )
                        continue
                    }
                    if http.statusCode == 202 || (http.statusCode >= 200 && http.statusCode < 300 && data.isEmpty) {
                        continue
                    }
                    if http.statusCode < 200 || http.statusCode >= 300 {
                        let detail = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let msg = detail.isEmpty
                            ? "PowerWave MCP HTTP \(http.statusCode) on 127.0.0.1:\(port)/mcp"
                            : "PowerWave MCP HTTP \(http.statusCode) on 127.0.0.1:\(port)/mcp: \(detail)"
                        writeJSONRPCError(forBody: body, code: -32000, message: msg)
                        continue
                    }
                }

                if let out = String(data: data, encoding: .utf8), !out.isEmpty {
                    let singleLine = out.replacingOccurrences(of: "\n", with: "")
                    FileHandle.standardOutput.write(Data((singleLine + "\n").utf8))
                }
            } catch {
                writeJSONRPCError(
                    forBody: body,
                    code: -32000,
                    message: "PowerWave.app is not running on 127.0.0.1:\(port) (\(error.localizedDescription))"
                )
            }
        }
    }
}
