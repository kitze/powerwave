import Foundation

/// Stdio-to-HTTP MCP bridge for VoxCore (`voxcore-mcp`).
/// Proxies newline-delimited JSON-RPC 2.0 MCP messages on stdin/stdout to VoxCore.app's local HTTP MCP server.
@main
struct VoxCoreMCPBridge {
    static func main() async {
        let defaultPort = ProcessInfo.processInfo.environment["VOXCORE_DEV"] == "1" ? "48956" : "48955"
        let port = ProcessInfo.processInfo.environment["VOXCORE_PORT"] ?? defaultPort
        let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")!

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 300
        let session = URLSession(configuration: sessionConfig)

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let body = trimmed.data(using: .utf8) else { continue }

            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.httpBody = body

            do {
                let (data, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 202 || data.isEmpty {
                    continue
                }
                if let out = String(data: data, encoding: .utf8) {
                    let singleLine = out.replacingOccurrences(of: "\n", with: "")
                    FileHandle.standardOutput.write(Data((singleLine + "\n").utf8))
                }
            } catch {
                if let parsed = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let id = parsed["id"] {
                    let errObj: [String: Any] = [
                        "jsonrpc": "2.0",
                        "id": id,
                        "error": [
                            "code": -32000,
                            "message": "VoxCore.app is not running on 127.0.0.1:\(port) (\(error.localizedDescription))",
                        ],
                    ]
                    if let errData = try? JSONSerialization.data(withJSONObject: errObj),
                       let errStr = String(data: errData, encoding: .utf8) {
                        FileHandle.standardOutput.write(Data((errStr + "\n").utf8))
                    }
                }
            }
        }
    }
}
