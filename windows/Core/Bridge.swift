import Foundation

/// One request and response per UTF-8 line. The Windows shell owns browser views and persistence.
@main
enum CoreBridge {
    struct Match: Decodable {
        let text: String
        let exact: Bool
    }

    struct Request: Decodable {
        let operation: Operation
        let input: String
        var context: String?
        var routes: [Match]?
    }

    enum Operation: String, Decodable {
        case resolveAddress, opensNewTab, linkLeavesHost, matchingRoute, displayAddress, importArc
    }

    struct Reply: Encodable {
        var address: String?
        var decision: Bool?
        var route: Int?
        var imported: ArcImport?
        var error: String?
    }

    static func main() {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let output = FileHandle.standardOutput
        while let line = readLine() {
            let reply: Reply
            do {
                let request = try decoder.decode(Request.self, from: Data(line.utf8))
                reply = try respond(to: request)
            } catch {
                reply = Reply(error: error is ArcImport.ReadError ? "Could not read the Arc sidebar or archive." : "Invalid Cra Core request")
            }
            do {
                var data = try encoder.encode(reply)
                data.append(0x0a)
                try output.write(contentsOf: data)
            } catch {
                return
            }
        }
    }

    private static func respond(to request: Request) throws -> Reply {
        switch request.operation {
        case .resolveAddress:
            let input = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !input.isEmpty else { return Reply() }
            if let address = TypedURL.pinnedDestination(input) { return Reply(address: address) }
            let engine = request.context.flatMap(SearchEngine.init(rawValue:)) ?? .google
            return Reply(address: engine.searchURL(input))
        case .opensNewTab:
            return Reply(decision: PinnedNavigation.typedURLOpensNewTab(request.input, from: request.context ?? ""))
        case .linkLeavesHost:
            return Reply(decision: PinnedNavigation.linkLeavesHost(request.input, from: request.context ?? ""))
        case .matchingRoute:
            let index = request.routes?.firstIndex { match in
                LinkRoute(match: match.exact ? .equals : .contains, text: match.text).matches(request.input)
            }
            return Reply(route: index)
        case .displayAddress:
            return Reply(address: ChromePageAddress.display(request.input))
        case .importArc:
            return Reply(imported: try ArcImport(sidebarBase64: request.input, archiveBase64: request.context))
        }
    }
}
