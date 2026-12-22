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
        guard path.hasPrefix(prefix), files.contains(route), let raw = read(route) else { return nil }
        let handler = codeOnly(raw)
        guard let function = handler.firstMatch(of:#/(?m)^export (?:async )?function GET\([^\n)]*\)\s*\{[ \t]*$/#),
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
        let data = inputs(handler,prefix:prefix,files:files,body:body[..<result.range.lowerBound],response:response,read:read)
        let spec = contract(raw,route:route,endpoint:String(method.2),response:response,files:files,read:read)
        return "Existing screen query links to GET \(route). Response includes \(outputs.joined(separator:", ")).\(data)\(spec) Context only. No evidence this edit built the service or that production lacks it."
    }

    private static func contract(_ raw: String, route: String, endpoint: String, response: Substring, files: [String],
                                 read: (String) -> String?) -> String {
        let header = raw.prefix(512)
        guard let link = header.firstMatch(of:#/^\s*\/\/\s*PROTO-FAKE:\s*(specs\/[\w/-]+\/BACKEND\.md)[ \t]*(?:\n|$)/#),
              !header[link.range.upperBound...].contains("PROTO-FAKE:") else { return "" }
        let matches = files.filter { ($0 == link.1 || $0.hasSuffix("/" + link.1)) && route.hasPrefix($0.dropLast(link.1.count)) }
        guard matches.count == 1, let file = matches.first, let text = read(file),
              text.utf8.count <= 160_000 else { return "" }
        let target = route.dropFirst(file.count - link.1.count)
        // A commented section or fenced Markdown example cannot establish endpoint intent.
        let visible = text.replacingOccurrences(of:#"(?ms)<!--.*?(?:-->|\z)|^[ \t]*(`{3,}|~{3,})[^\n]*\n.*?(?:^[ \t]*\1[ \t]*$|\z)"#,
                                                with:"\n",options:.regularExpression)
        let blocks = ("\n" + visible).components(separatedBy:"\n## ").filter {
            let title = $0.prefix { !$0.isNewline }.trimmingCharacters(in:.whitespaces)
            return title == "Endpoint: GET \(endpoint)/" || title == "Endpoint: GET \(endpoint)"
        }
        guard blocks.count == 1, let block = blocks.first else { return "" }
        let lines = block.split(separator:"\n").map { $0.trimmingCharacters(in:.whitespaces) }
        guard lines.filter({ $0.hasPrefix("- **Fake route:") }) == ["- **Fake route:** `\(target)`"],
              !block.contains(#/(?i)\b(?:obsolete|superseded|deprecated|withdrawn)\b/#) else { return "" }
        let kind: String
        switch lines.filter({ $0.hasPrefix("- **Kind:") }) {
        case ["- **Kind:** new endpoint"]: kind = "a new endpoint"
        case ["- **Kind:** change to existing endpoint"], ["- **Kind:** change to an existing endpoint"]:
            kind = "a change to an existing endpoint"
        default: return ""
        }
        // Only summarize documented fields that the matched handler actually returns.
        var fact = " The linked backend spec calls for \(kind) for this GET."
        let contracts = lines.filter { $0.hasPrefix("- **Contract:**") }
        if contracts.count == 1, let description = contracts.first {
            for field in response.matches(of:#/(?m)^\s*((?:per|by)_(?:team|person|owner|user))\s*:/#) {
                let team = field.1.hasSuffix("_team")
                let pattern = team ? #/\bper team counts\b/# : #/\bper (?:owner|person|user) counts\b/#
                if let match = description.firstMatch(of:pattern),
                   description[match.range.upperBound...].prefix(96).prefix(while:{ !".;".contains($0) }).contains("`\(field.1)`") {
                    fact += team ? " It specifies counts by team." : " It specifies counts by person."
                    break
                }
            }
        }
        let access = lines.filter { $0.hasPrefix("- **Permission:**") }
        if access.count == 1, access[0].contains(#/\[ASSUMPTION:[^\]]*\bto confirm whether [^\]]{1,80}\b(?:see|view) the (?:whole|entire) team\]\.?$/#) {
            fact += " The plan leaves open who can see the whole team's figures."
        }
        return fact + " Deployment unknown."
    }

    // Temporary settings and the records a report reads can have different sources.
    private static func inputs(_ handler: String, prefix: String, files: [String], body: Substring,
                               response: Substring, read: (String) -> String?) -> String {
        let calls = body.matches(of:#/(?m)^[ \t]+const\s+(\w+)\s*=\s*(?:await )?(\w+)\(([^()\n]*)\)[ \t]*;?[ \t]*$/#)
        var used = Set(response.matches(of:#/[(:]\s*(\w+)/#).map(\.1))
        for projection in body.matches(of:#/(?m)^\s*const (\w+)\s*=\s*(\w+)\.\w+\.filter\(/#) where used.contains(projection.1) {
            used.insert(projection.2)
        }
        let settingsSources = Set(calls.filter { used.contains($0.1) }.flatMap {
            $0.3.matches(of:#/(?:^|,)\s*(\w+)\.settings\s*(?=,|$)/#).map(\.1)
        })
        var temporary = false, upstream = false, sample = false, reads = 0
        for call in calls {
            let direct = used.contains(call.1)
            let settings = call.3.isEmpty && settingsSources.contains(call.1)
            guard direct || settings else { continue }
            if direct, call.2.contains(#/^(?:mock|fake|sample)[A-Z]/#) { sample = true }
            guard reads < 3, let source = handler.firstMatch(
                of:#/(?m)^\s*import\s*\{([^}]+)\}\s*from\s*['"]@/([\w/-]*server/[\w/-]+)['"]/#,where:String(call.2)) else { continue }
            let path = prefix + source + ".ts"
            guard files.contains(path) else { continue }
            reads += 1
            guard let raw = read(path) else { continue }
            let code = codeOnly(String(raw.prefix(32_000)))
            let exports = code.matches(of:#/(?m)^export (?:async )?function (\w+)\([^)\n]*\)[^{}\n]*\{/#).filter { $0.1 == call.2 }
            guard exports.count == 1, let start = exports.first?.range.upperBound,
                  let end = code[start...].range(of:"\n}") else { continue }
            let implementation = code[start..<end.lowerBound]
            guard !implementation.contains("\nexport ") else { continue }
            if direct, implementation.wholeMatch(of:#/\s*return[ \t]+(?:await )?(?:request\(['"](?i:get)['"],\s*|fetch\()['"]\/api\/[\w/-]+['"]\);?\s*/#) != nil {
                upstream = true
            }
            guard settings, let global = code[..<start].firstMatch(of:#/(?m)^const (\w+)\s*=\s*globalThis\b/#),
                  let key = implementation.firstMatch(of:#/(?m)^\s*return (\w+)\.(\w+)\s*;?[ \t]*$/#),
                  key.1 == global.1, implementation.matches(of:#/\b(\w+)\.(\w+)\s*=\s*\w+\(/#).contains(where:{
                      $0.1 == key.1 && $0.2 == key.2
                  }) else { continue }
            let header = raw.prefix(1600).split(separator:"\n").prefix {
                $0.trimmingCharacters(in:.whitespaces).contains(#/^(?:\/\/|\/\*|\*)/#)
            }.map { $0.trimmingCharacters(in:CharacterSet(charactersIn:" \t/*")) }.joined(separator:" ").lowercased()
            if header.contains("prototype"), header.contains("memory"),
               header.contains(#/\b(?:they|edits|changes|settings) reset (?:when the (?:prototype|server) restarts|on restart)(?:[.:]|$)/#),
               !header.contains(#/\b(?:not|no|never|formerly|obsolete|removed|without|replaced|deprecated)\b[^.!?]{0,65}\b(?:memory|reset|restart)/#) {
                temporary = true
            }
        }
        var facts = temporary ? " This GET uses prototype settings stored in memory. The store notes say changes reset on restart." : ""
        if upstream { facts += " A linked helper reads records from an upstream API." }
        else if sample { facts += " A helper has a sample or mock name. Record origin unknown." }
        return facts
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
