import Foundation
import WhatWeUptoCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct HTTPRequest: Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: Data

    public init(method: String, path: String, headers: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let contentType: String
    public let body: Data

    public init(statusCode: Int = 200, contentType: String = "application/json; charset=utf-8", body: Data) {
        self.statusCode = statusCode
        self.contentType = contentType
        self.body = body
    }

    public static func json(_ encodable: some Encodable, statusCode: Int = 200) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(encodable)) ?? Data("{}".utf8)
        return HTTPResponse(statusCode: statusCode, contentType: "application/json; charset=utf-8", body: data)
    }

    public static func html(_ content: String, statusCode: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: statusCode, contentType: "text/html; charset=utf-8", body: Data(content.utf8))
    }

    public static func text(_ content: String, statusCode: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: statusCode, contentType: "text/plain; charset=utf-8", body: Data(content.utf8))
    }
}

public final class WhatWeUptoHTTPServer: @unchecked Sendable {
    public let store: WorkspaceStore
    public let port: UInt16
    public let host: String

    private var listenSocket: Int32 = -1
    private var isRunning = false
    private let acceptQueue = DispatchQueue(label: "com.whatweupto.server.accept", qos: .userInitiated)
    private let watcherQueue = DispatchQueue(label: "com.whatweupto.server.watcher", qos: .utility)

    public init(store: WorkspaceStore, host: String = "0.0.0.0", port: UInt16 = 8080) {
        self.store = store
        self.host = host
        self.port = port
    }

    public func start() throws {
        guard !isRunning else { return }

        #if canImport(Darwin)
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let sock = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard sock >= 0 else {
            throw NSError(domain: "WhatWeUptoServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to create socket"])
        }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(host)

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(sock)
            throw NSError(domain: "WhatWeUptoServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to bind \(host):\(port) (errno \(errno))"])
        }

        guard listen(sock, 32) == 0 else {
            close(sock)
            throw NSError(domain: "WhatWeUptoServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to listen on port \(port)"])
        }

        self.listenSocket = sock
        self.isRunning = true

        startInboxWatcher()
        acceptLoop()
    }

    public func stop() {
        isRunning = false
        if listenSocket >= 0 {
            close(listenSocket)
            listenSocket = -1
        }
    }

    private func startInboxWatcher() {
        watcherQueue.async { [weak self] in
            while let self, self.isRunning {
                let semaphore = DispatchSemaphore(value: 0)
                Task {
                    _ = await self.store.scanInboxIfNeeded()
                    let cfg = await self.store.currentConfig()
                    if cfg.autoSyncEnabled {
                        _ = await self.store.syncFromWhatsAppDesktop()
                    }
                    semaphore.signal()
                }
                semaphore.wait()
                Thread.sleep(forTimeInterval: 5.0)
            }
        }
    }

    private func acceptLoop() {
        acceptQueue.async { [weak self] in
            while let self, self.isRunning {
                var clientAddr = sockaddr_in()
                var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientSock = withUnsafeMutablePointer(to: &clientAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        accept(self.listenSocket, $0, &clientLen)
                    }
                }
                if clientSock < 0 { continue }

                DispatchQueue.global(qos: .userInitiated).async {
                    self.handleClient(clientSock)
                }
            }
        }
    }

    private func handleClient(_ clientSock: Int32) {
        defer { close(clientSock) }
        guard let request = readHTTPRequest(from: clientSock) else { return }

        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var response: HTTPResponse? }
        let box = Box()
        Task {
            box.response = await self.route(request)
            semaphore.signal()
        }
        semaphore.wait()

        if let resp = box.response {
            writeHTTPResponse(resp, to: clientSock)
        }
    }

    public func route(_ request: HTTPRequest) async -> HTTPResponse {
        let cleanPath = request.path.components(separatedBy: "?").first ?? request.path

        if request.method == "OPTIONS" {
            return HTTPResponse(statusCode: 204, contentType: "text/plain", body: Data())
        }

        switch (request.method, cleanPath) {
        case ("GET", "/"), ("GET", "/index.html"):
            return .html(WebDashboardHTML.indexHTML)
        case ("GET", "/manifest.json"):
            return HTTPResponse(statusCode: 200, contentType: "application/manifest+json; charset=utf-8", body: Data(WebDashboardHTML.manifestJSON.utf8))
        case ("GET", "/api/health"):
            return .json(["status": "ok", "service": "WhatWeUpTo!"])
        case ("GET", "/api/dashboard"):
            _ = await store.scanInboxIfNeeded()
            let report = await store.currentReport()
            let config = await store.currentConfig()
            return .json(DashboardPayload(report: report, config: RedactedConfig(config)))
        case ("POST", "/api/demo"):
            let report = await store.loadDemo()
            return .json(report)
        case ("POST", "/api/sync"):
            _ = await store.scanInboxIfNeeded()
            _ = await store.syncFromWhatsAppDesktop()
            let report = await store.currentReport()
            return .json(report)
        case ("POST", "/api/clear-resync"):
            _ = await store.clearAll(preserveBaseline: true)
            _ = await store.scanInboxIfNeeded()
            _ = await store.syncFromWhatsAppDesktop()
            let report = await store.currentReport()
            return .json(report)
        case ("POST", "/api/baseline/now"):
            let report = await store.resetBaselineToNow(clearExistingItems: false)
            return .json(report)
        case ("POST", "/api/baseline"):
            struct BaselineDTO: Decodable {
                let date: Date
                let sync: Bool?
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let dto = try? decoder.decode(BaselineDTO.self, from: request.body) else {
                return .json(["error": "Invalid baseline JSON; expected ISO-8601 'date'"], statusCode: 400)
            }
            _ = await store.setBaseline(to: dto.date, clearExistingItems: false)
            if dto.sync ?? true {
                _ = await store.syncFromWhatsAppDesktop()
            }
            let report = await store.currentReport()
            return .json(report)
        case ("POST", "/api/analyze"):
            struct AnalyzeDTO: Decodable {
                let officialText: String?
                let unofficialText: String?
                let replaceExisting: Bool?
            }
            guard let dto = try? JSONDecoder().decode(AnalyzeDTO.self, from: request.body) else {
                return .json(["error": "Invalid JSON payload"], statusCode: 400)
            }
            let report = await store.ingest(
                officialText: dto.officialText ?? "",
                unofficialText: dto.unofficialText ?? "",
                replaceExisting: dto.replaceExisting ?? false
            )
            return .json(report)
        case ("POST", "/api/config"):
            struct WebConfigDTO: Decodable {
                let provider: String
                let apiKey: String?
                let model: String?
            }
            guard let dto = try? JSONDecoder().decode(WebConfigDTO.self, from: request.body) else {
                return .json(["error": "Invalid config JSON"], statusCode: 400)
            }
            var cfg = await store.currentConfig()
            if let prov = LLMProvider(rawValue: dto.provider) {
                cfg.provider = prov
            }
            if let key = dto.apiKey, !key.hasPrefix("••••") {
                cfg.apiKey = key
            }
            if let mod = dto.model, !mod.isEmpty {
                cfg.model = mod
            } else {
                cfg.model = cfg.provider.defaultModel
            }
            await store.updateConfig(cfg)
            return .json(["saved": true])
        case ("POST", _) where cleanPath.hasPrefix("/api/items/") && cleanPath.hasSuffix("/read"):
            let trimmed = cleanPath
                .replacingOccurrences(of: "/api/items/", with: "")
                .replacingOccurrences(of: "/read", with: "")
            let id = trimmed.removingPercentEncoding ?? trimmed
            let report = await store.markFeedItemRead(id: id)
            return .json(report)
        case ("POST", _) where cleanPath.hasPrefix("/api/items/") && cleanPath.hasSuffix("/unread"):
            let trimmed = cleanPath
                .replacingOccurrences(of: "/api/items/", with: "")
                .replacingOccurrences(of: "/unread", with: "")
            let id = trimmed.removingPercentEncoding ?? trimmed
            let report = await store.markFeedItemUnread(id: id)
            return .json(report)
        case ("POST", _) where cleanPath.hasPrefix("/api/todos/") && cleanPath.hasSuffix("/toggle"):
            let trimmed = cleanPath
                .replacingOccurrences(of: "/api/todos/", with: "")
                .replacingOccurrences(of: "/toggle", with: "")
            let id = trimmed.removingPercentEncoding ?? trimmed
            let report = await store.toggleTodo(id: id)
            return .json(report)
        default:
            return .json(["error": "Not found: \(request.method) \(cleanPath)"], statusCode: 404)
        }
    }

    private func readHTTPRequest(from sock: Int32) -> HTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var headerEndIndex: Int?

        while headerEndIndex == nil {
            let n = recv(sock, &chunk, chunk.count, 0)
            if n <= 0 { break }
            buffer.append(chunk, count: n)
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEndIndex = range.upperBound
            }
            if buffer.count > 2_000_000 { return nil }
        }

        guard let bodyStart = headerEndIndex else { return nil }
        let headerData = buffer[..<bodyStart]
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let idx = line.firstIndex(of: ":") {
                let key = String(line[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
                let val = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        var body = Data(buffer[bodyStart...])
        while body.count < contentLength {
            let n = recv(sock, &chunk, chunk.count, 0)
            if n <= 0 { break }
            body.append(chunk, count: n)
        }
        if body.count > contentLength && contentLength >= 0 {
            body = body.prefix(contentLength)
        }

        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func writeHTTPResponse(_ response: HTTPResponse, to sock: Int32) {
        let statusText: String
        switch response.statusCode {
        case 200: statusText = "OK"
        case 204: statusText = "No Content"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        default: statusText = "Status"
        }

        var header = "HTTP/1.1 \(response.statusCode) \(statusText)\r\n"
        header += "Content-Type: \(response.contentType)\r\n"
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        header += "Access-Control-Allow-Headers: Content-Type\r\n"
        header += "Connection: close\r\n\r\n"

        var fullData = Data(header.utf8)
        fullData.append(response.body)

        fullData.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.baseAddress else { return }
            var sent = 0
            while sent < fullData.count {
                let n = send(sock, ptr.advanced(by: sent), fullData.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }
}

private struct DashboardPayload: Encodable {
    let report: AnalysisReport
    let config: RedactedConfig
}

private struct RedactedConfig: Encodable {
    let provider: String
    let apiKey: String
    let model: String

    init(_ cfg: LLMConfig) {
        self.provider = cfg.provider.rawValue
        self.apiKey = cfg.apiKey.isEmpty ? "" : "••••••••" + cfg.apiKey.suffix(4)
        self.model = cfg.model
    }
}
