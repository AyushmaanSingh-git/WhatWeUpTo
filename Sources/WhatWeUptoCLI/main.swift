import Foundation
import WhatWeUptoCore
import WhatWeUptoServer

@main
struct WhatWeUptoCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "help"

        switch command {
        case "demo":
            let analyzer = WhatWeUptoAnalyzer()
            let report = await analyzer.analyze(
                officialText: SampleData.officialChat,
                unofficialText: SampleData.unofficialChat
            )
            print(analyzer.formatMarkdown(report))

        case "analyze":
            await runAnalyze(args: Array(args.dropFirst()))

        case "serve":
            await runServe(args: Array(args.dropFirst()))

        default:
            printUsage()
        }
    }

    private static func runAnalyze(args: [String]) async {
        var officialPath: String?
        var unofficialPath: String?
        var providerRaw = "local"
        var outPath: String?

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--official", "-o":
                if i + 1 < args.count { officialPath = args[i + 1]; i += 1 }
            case "--unofficial", "-u":
                if i + 1 < args.count { unofficialPath = args[i + 1]; i += 1 }
            case "--provider", "-p":
                if i + 1 < args.count { providerRaw = args[i + 1]; i += 1 }
            case "--out":
                if i + 1 < args.count { outPath = args[i + 1]; i += 1 }
            default:
                break
            }
            i += 1
        }

        let officialText = officialPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        let unofficialText = unofficialPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""

        if officialText.isEmpty && unofficialText.isEmpty {
            fputs("Error: Provide at least one readable chat file via --official or --unofficial.\n", stderr)
            exit(1)
        }

        let provider = LLMProvider(rawValue: providerRaw.lowercased()) ?? .localOnly
        let apiKey = resolveAPIKey(for: provider)
        let config = LLMConfig(provider: provider, apiKey: apiKey)

        let analyzer = WhatWeUptoAnalyzer()
        let report = await analyzer.analyze(
            officialText: officialText,
            unofficialText: unofficialText,
            config: config
        )
        let markdown = analyzer.formatMarkdown(report)

        if let outPath {
            try? markdown.write(toFile: outPath, atomically: true, encoding: .utf8)
            print("Saved report to \(outPath)")
        } else {
            print(markdown)
        }
    }

    private static func runServe(args: [String]) async {
        var port: UInt16 = 8080
        var preloadDemo = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--port", "-p":
                if i + 1 < args.count, let parsed = UInt16(args[i + 1]) {
                    port = parsed
                    i += 1
                }
            case "--demo":
                preloadDemo = true
            default:
                break
            }
            i += 1
        }

        let store = WorkspaceStore()
        if preloadDemo {
            _ = await store.loadDemo()
        }

        let server = WhatWeUptoHTTPServer(store: store, host: "0.0.0.0", port: port)
        do {
            try server.start()
            print("WhatWeUpTo! Server running at:")
            print("  • Local Mac:       http://localhost:\(port)")
            for ip in localIPAddresses() {
                print("  • Android/iPhone:  http://\(ip):\(port) (same Wi-Fi)")
            }
            print("  • Inbox Official:  \(store.officialInboxURL.path)")
            print("  • Inbox Unofficial:\(store.unofficialInboxURL.path)")
            print("Drop .txt exports into the inbox folders for automatic ingestion. Press Ctrl+C to stop.")
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        } catch {
            fputs("Server error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func localIPAddresses() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let interface = ptr?.pointee {
            let family = interface.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name != "lo0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    let ip = hostname.withUnsafeBufferPointer { buf in
                        String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    }
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        addresses.append(ip)
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return Array(Set(addresses)).sorted()
    }

    private static func resolveAPIKey(for provider: LLMProvider) -> String {
        let env = ProcessInfo.processInfo.environment
        switch provider {
        case .appleLocal, .localOnly: return ""
        case .openAI: return env["OPENAI_API_KEY"] ?? ""
        case .anthropic: return env["ANTHROPIC_API_KEY"] ?? ""
        case .gemini: return env["GEMINI_API_KEY"] ?? ""
        }
    }

    private static func printUsage() {
        print("""
        WhatWeUpTo! — WhatsApp Official & Unofficial Class Group Analyser

        Usage:
          whatweupto demo
          whatweupto analyze --official <official.txt> --unofficial <unofficial.txt> [--provider apple|local|openai|claude|gemini] [--out report.md]
          whatweupto serve [--port 8080] [--demo]
        """)
    }
}
