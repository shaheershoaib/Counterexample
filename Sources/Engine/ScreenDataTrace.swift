import Foundation

/// A static link from a screen to a read, not evidence that the read changed.
/// Accept only a single named query, its imported client method and a literal GET.
enum ScreenDataTrace {
    static func codeOnly(_ source: String) -> String {
        source.replacingOccurrences(of:#"(?s)/\*.*?\*/|//[^\n]*"#,with:" ",options:.regularExpression)
    }

    static func follow(_ path: String, files: [String], read: (String) -> String?) -> String? {
        func source(_ path: String) -> String? {
            read(path).map(codeOnly)
        }
        guard path.hasSuffix(".tsx"), let screen = source(path) else { return nil }
        let used = Set(screen.matches(of:#/(?m)^[ \t]*const\s+\w+\s*=\s*(\w+)\.data\b/#).map(\.1))
        let bindings = screen.matches(of:#/(?m)^\s*const\s+(\w+)\s*=\s*(use[A-Z]\w*)\(/#).filter {
            used.contains($0.1)
        }
        guard bindings.count == 1, let binding = bindings.first,
              let hook = screen.firstMatch(of:#/(?m)^\s*import\s*\{([^}\n]+)\}\s*from\s*['"](\.\.?/[\w/-]+)['"]/#,
                                           where: String(binding.2)) else { return nil }
        var folder = path.split(separator:"/").dropLast()
        guard !folder.isEmpty else { return nil }
        if hook.hasPrefix("../") { folder = folder.dropLast() }
        let hookPath = (folder + hook.split(separator:"/").dropFirst()).joined(separator:"/") + ".ts"
        guard let module = source(hookPath),
              let start = module.range(of:"export function \(binding.2)("),
              let end = module[start.upperBound...].range(of:"\n}"), end.lowerBound > start.upperBound else { return nil }
        let hookBody = module[start.upperBound..<end.lowerBound]
        guard !hookBody.contains("\nexport "), hookBody.contains(#/^[^)\n]*\)\s*\{\s*return useQuery\(\{/#) else { return nil }
        let queries = hookBody.matches(of:#/\bqueryFn:\s*\(\)\s*=>\s*(\w+)\.(\w+)\(/#)
        guard queries.count == 1, let query = queries.first,
              let api = module.firstMatch(of:#/(?m)^\s*import\s*\{([^}\n]+)\}\s*from\s*['"]@/([\w/-]*api/[\w/-]+)['"]/#,
                                          where: String(query.1)) else { return nil }
        let clients = files.filter { $0 == api + ".ts" || $0.hasSuffix("/" + api + ".ts") }
        guard clients.count == 1, let client = clients.first, let code = source(client),
              let object = code.range(of:"export const \(query.1) = {"),
              let close = code[object.upperBound...].range(of:"\n}") else { return nil }
        let methods = code[object.upperBound..<close.lowerBound].matches(
            of:#/(?m)^\s*(\w+):\s*\([^()\n]*\)\s*=>\s*request(?:<\w+>)?\(['"](?i:get)['"],\s*['"](/api/[\w/-]+)['"]/#)
            .filter { $0.1 == query.2 }
        guard methods.count == 1, let method = methods.first else { return nil }
        let prefix = String(client.dropLast(api.count + 3))
        let route = prefix + "app" + method.2 + "/route.ts"
        guard path.hasPrefix(prefix), files.contains(route), let handler = source(route),
              let function = handler.firstMatch(of:#/(?m)^export (?:async )?function GET\([^\n)]*\)\s*\{[ \t]*$/#),
              let end = handler[function.range.upperBound...].prefix(16_000).range(of:"\n}") else { return nil }
        let body = handler[function.range.upperBound..<end.lowerBound]
        guard !body.contains("\nexport "), let result = body.firstMatch(
            of:#/(?m)^[ \t]+return\s+(?:ok|json|Response\.json|NextResponse\.json)\(\{/#) else { return nil }
        let first = body.split(separator:"\n").first ?? ""
        let indentation = first.prefix(while:\.isWhitespace).count
        let depth = first.trimmingCharacters(in:.whitespaces) == "try {" ? 2 : 1
        guard indentation > 0, result.0.prefix(while:\.isWhitespace).count == depth * indentation,
              !body[..<result.range.lowerBound].contains(#/\bfunction\s+\w+\(/#) else { return nil }
        let response = body[result.range.upperBound...].prefix(1500).prefix { $0 != "}" }
        var outputs = [String]()
        if response.contains(#/(?m)^\s*(?:per_person|by_user|by_owner|by_person)\s*:/#) { outputs.append("figures by person") }
        if response.contains(#/(?m)^\s*(?:per_team|by_team)\s*:/#) { outputs.append("figures by team") }
        if response.contains(#/(?m)^\s*totals\s*:/#) { outputs.append("totals") }
        guard !outputs.isEmpty else { return nil }
        let sample = body[..<result.range.lowerBound].contains(#/(?m)^\s*const \w+\s*=\s*(?:await )?(?:mock|sample|fake)[A-Z]\w*\(/#)
        let data = sample ? " This read calls a sample data helper." : ""
        return "Existing screen query links to GET \(route). Response includes \(outputs.joined(separator:", ")).\(data) Context only. No evidence this edit built the service or that production lacks it."
    }
}

private extension String {
    func firstMatch(of regex: Regex<(Substring, Substring, Substring)>, where name: String) -> String? {
        let matches = matches(of:regex).filter { match in
            match.1.split(separator:",").contains { $0.trimmingCharacters(in:.whitespaces) == name }
        }
        guard matches.count == 1 else { return nil }
        return String(matches[0].2)
    }
}
