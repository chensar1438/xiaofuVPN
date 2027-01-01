import Foundation
import CoreFoundation
import Darwin

enum NodeParseError: Error {
    case invalidInput
    case unsupported
    case unsafeField
    case limitExceeded
}

private func decode64(_ s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    guard t.utf8.count <= 2_000_000 else { return nil }
    let r = t.count % 4
    if r == 1 { return nil }
    if r != 0 { t += String(repeating: "=", count: 4-r) }
    return Data(base64Encoded: t)
}

private func cleanText(_ s: Any?, max: Int = 512) -> String? {
    guard let v = s as? String, !v.isEmpty, v.utf8.count <= max,
          !v.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
    return v
}

private func portNumber(_ x: Any?) -> Int? {
    let n: Int?
    if let s = x as? String { n = Int(s) }
    else if let v = x as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), v.doubleValue == Double(v.intValue) { n = v.intValue }
    else { n = nil }
    guard let p = n, (1...65535).contains(p) else { return nil }
    return p
}

private func safeHost(_ x: Any?) -> String? {
    guard var s = cleanText(x, max: 255) else { return nil }
    if s.hasPrefix("[") && s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
    guard !s.isEmpty, s.utf8.count <= 253 else { return nil }
    if s.contains(":") {
        var address = in6_addr()
        guard inet_pton(AF_INET6, s, &address) == 1 else { return nil }
    } else {
        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" &&
            label.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }
        }) else { return nil }
    }
    return s
}

func validateNode(_ d: [String: Any]) throws -> [String: Any] {
    let allowed: Set<String> = ["name","type","server","port","cipher","password","uuid","alterId","udp","tls","servername","sni","skip-cert-verify","network","ws-opts","grpc-opts","flow","client-fingerprint","fingerprint","obfs","obfs-password","up","down","reality-opts","alpn","xudp","tfo","ip-version","packet-encoding"]
    guard Set(d.keys).isSubset(of: allowed) else { throw NodeParseError.unsafeField }
    guard let type = cleanText(d["type"])?.lowercased(), ["ss","vmess","vless","trojan","hysteria2"].contains(type),
          let server = safeHost(d["server"]), let port = portNumber(d["port"]) else { throw NodeParseError.invalidInput }
    var out: [String: Any] = ["type": type, "server": server, "port": port,
                              "name": cleanText(d["name"]) ?? "\(type)-\(server):\(port)"]
    let strings = ["cipher","password","uuid","servername","sni","flow","client-fingerprint","fingerprint","obfs","obfs-password"]
    for k in strings where d[k] != nil {
        guard let v = cleanText(d[k]) else { throw NodeParseError.invalidInput }
        out[k] = v
    }
    for k in ["udp","tls","skip-cert-verify","xudp","tfo"] where d[k] != nil {
        guard let v = d[k] as? NSNumber, CFGetTypeID(v) == CFBooleanGetTypeID() else { throw NodeParseError.invalidInput }
        out[k] = v.boolValue
    }
    if let ipVer = d["ip-version"] {
        guard let s = cleanText(ipVer), ["dual","ipv4","ipv6","ipv4-prefer","ipv6-prefer"].contains(s) else { throw NodeParseError.invalidInput }
        out["ip-version"] = s
    }
    if let pe = d["packet-encoding"] {
        guard let s = cleanText(pe), ["packetaddr","xudp"].contains(s) else { throw NodeParseError.invalidInput }
        out["packet-encoding"] = s
    }
    if let a = d["alterId"] {
        guard let n = a as? NSNumber, n.doubleValue == Double(n.intValue), (0...65535).contains(n.intValue) else { throw NodeParseError.invalidInput }
        out["alterId"] = n.intValue
    }
    for k in ["up","down"] where d[k] != nil {
        if let p = portNumber(d[k]) {
            out[k] = p
        } else if let s = cleanText(d[k], max: 32),
                  s.range(of: #"^[1-9][0-9]{0,5}\s*(?:[KkMmGgTt]?[Bb]ps)?$"#, options: .regularExpression) != nil {
            out[k] = s
        } else {
            throw NodeParseError.invalidInput
        }
    }
    if let n = d["network"] {
        guard let s = cleanText(n), ["tcp","ws","grpc"].contains(s) else { throw NodeParseError.invalidInput }
        out["network"] = s
    }
    if let w = d["ws-opts"] {
        guard let obj = w as? [String: Any], Set(obj.keys).isSubset(of: ["path","headers","max-early-data","early-data-header-name"]) else { throw NodeParseError.unsafeField }
        var opts: [String: Any] = [:]
        if let p = obj["path"] {
            guard let s = cleanText(p), s.hasPrefix("/") else { throw NodeParseError.invalidInput }
            opts["path"] = s
        }
        if let h = obj["headers"] {
            guard let hdr = h as? [String: Any], Set(hdr.keys).isSubset(of: ["Host"]) else { throw NodeParseError.unsafeField }
            if let host = hdr["Host"] {
                guard let s = safeHost(host) else { throw NodeParseError.invalidInput }
                opts["headers"] = ["Host": s]
            }
        }
        if let med = obj["max-early-data"] {
            guard let n = med as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue == Double(n.intValue), (0...65535).contains(n.intValue) else { throw NodeParseError.invalidInput }
            opts["max-early-data"] = n.intValue
        }
        if let edh = obj["early-data-header-name"] {
            guard let s = cleanText(edh, max: 64) else { throw NodeParseError.invalidInput }
            opts["early-data-header-name"] = s
        }
        out["ws-opts"] = opts
    }
    if let g = d["grpc-opts"] {
        guard let obj = g as? [String: Any], Set(obj.keys).isSubset(of: ["grpc-service-name"]) else { throw NodeParseError.unsafeField }
        guard let name = cleanText(obj["grpc-service-name"]) else { throw NodeParseError.invalidInput }
        out["grpc-opts"] = ["grpc-service-name": name]
    }
    if let a = d["alpn"] {
        guard let list = a as? [String], !list.isEmpty, list.count <= 8,
              list.allSatisfy({ cleanText($0, max: 64) != nil }) else { throw NodeParseError.invalidInput }
        out["alpn"] = list
    }
    if let r = d["reality-opts"] {
        guard type == "vless", let obj = r as? [String: Any],
              Set(obj.keys).isSubset(of: ["public-key","short-id","support-x25519mlkem768"]),
              let key = cleanText(obj["public-key"], max: 43), key.count == 43,
              key.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              decode64(key)?.count == 32 else { throw NodeParseError.invalidInput }
        let sid = obj["short-id"] as? String ?? ""
        guard obj["short-id"] == nil || obj["short-id"] is String,
              sid.range(of: "^(?:[0-9a-fA-F]{2}){0,8}$", options: .regularExpression) != nil,
              (out["tls"] as? Bool) == true else { throw NodeParseError.invalidInput }
        var opts: [String: Any] = ["public-key": key, "short-id": sid]
        if let h = obj["support-x25519mlkem768"] {
            guard let n = h as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw NodeParseError.invalidInput }
            opts["support-x25519mlkem768"] = n.boolValue
        }
        out["reality-opts"] = opts
        if out["client-fingerprint"] == nil { out["client-fingerprint"] = "chrome" }
    }
    switch type {
    case "ss":
        guard out["cipher"] != nil, out["password"] != nil else { throw NodeParseError.invalidInput }
        let ciphers = ["aes-128-gcm","aes-256-gcm","chacha20-ietf-poly1305","xchacha20-ietf-poly1305","2022-blake3-aes-128-gcm","2022-blake3-aes-256-gcm","2022-blake3-chacha20-poly1305"]
        guard let c = out["cipher"] as? String, ciphers.contains(c) else { throw NodeParseError.unsupported }
    case "vmess","vless":
        guard var id = out["uuid"] as? String else { throw NodeParseError.invalidInput }
        if id.count == 32 && id.allSatisfy({ $0.isHexDigit }) {
            let chars = Array(id)
            id = [String(chars[0..<8]), String(chars[8..<12]), String(chars[12..<16]), String(chars[16..<20]), String(chars[20..<32])].joined(separator: "-")
            out["uuid"] = id
        }
        guard UUID(uuidString: id) != nil else { throw NodeParseError.invalidInput }
        if type == "vmess" {
            if out["alterId"] == nil { out["alterId"] = 0 }
            if out["cipher"] == nil { out["cipher"] = "auto" }
            guard let c = out["cipher"] as? String, ["auto","aes-128-gcm","chacha20-poly1305","none","zero"].contains(c) else { throw NodeParseError.unsupported }
        }
        if let f = out["flow"] as? String {
            guard type == "vless", f == "xtls-rprx-vision", (out["tls"] as? Bool) == true,
                  (out["network"] as? String ?? "tcp") == "tcp" else { throw NodeParseError.unsupported }
        }
    default:
        guard out["password"] != nil else { throw NodeParseError.invalidInput }
    }
    return out
}

private func parseLink(_ line: String) throws -> [String: Any] {
    var link = line
    if line.lowercased().hasPrefix("ss://") {
        let body = String(line.dropFirst(5))
        let end = body.firstIndex(where: { $0 == "#" || $0 == "?" }) ?? body.endIndex
        let address = String(body[..<end])
        if !address.contains("@") {
            guard let data = decode64(address), let decoded = String(data: data, encoding: .utf8),
                  decoded.contains("@"), !decoded.contains("\n"), !decoded.contains("\r") else { throw NodeParseError.invalidInput }
            // Legacy form encodes the entire authority. Encode credentials as SIP002.
            guard let at = decoded.lastIndex(of: "@") else { throw NodeParseError.invalidInput }
            let credentials = Data(decoded[..<at].utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            link = "ss://" + credentials + "@" + String(decoded[decoded.index(after: at)...]) + String(body[end...])
        }
    }
    if line.lowercased().hasPrefix("vmess://") {
        guard let data = decode64(String(line.dropFirst(8))),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NodeParseError.invalidInput }
        let allowed: Set<String> = ["v","ps","add","port","id","aid","scy","net","type","host","path","tls","sni","fp","alpn"]
        guard Set(obj.keys).isSubset(of: allowed) else { throw NodeParseError.unsafeField }
        var d: [String: Any] = ["type":"vmess"]
        for (a,b) in [("ps","name"),("add","server"),("port","port"),("id","uuid"),("aid","alterId"),("scy","cipher"),("sni","servername"),("fp","client-fingerprint")] {
            if let v = obj[a], (v as? String)?.isEmpty != true { d[b] = v }
        }
        if let a = d["alterId"] as? String { guard let n = Int(a) else { throw NodeParseError.invalidInput }; d["alterId"] = n }
        if let tls = obj["tls"] as? String {
            guard ["","tls","none"].contains(tls) else { throw NodeParseError.unsupported }
            d["tls"] = tls == "tls"
        }
        if let alpn = obj["alpn"] as? String, !alpn.isEmpty { d["alpn"] = alpn.components(separatedBy: ",") }
        let net = obj["net"] as? String ?? "tcp"
        guard ["tcp","ws","grpc",""].contains(net) else { throw NodeParseError.unsupported }
        if net == "ws" {
            d["network"] = net
            var opts: [String: Any] = [:]
            if let p = obj["path"] as? String, !p.isEmpty { opts["path"] = p }
            if let h = obj["host"] as? String, !h.isEmpty { opts["headers"] = ["Host":h] }
            d["ws-opts"] = opts
        } else if net == "grpc" {
            d["network"] = net
            d["grpc-opts"] = ["grpc-service-name":obj["path"] as? String ?? ""]
        }
        return try validateNode(d)
    }
    guard let c = URLComponents(string: link), let scheme = c.scheme?.lowercased(),
          let host = c.host, let port = c.port else { throw NodeParseError.invalidInput }
    let type = scheme == "hy2" ? "hysteria2" : scheme
    guard ["ss","vless","trojan","hysteria2"].contains(type) else { throw NodeParseError.unsupported }
    var d: [String: Any] = ["type":type,"server":host,"port":port]
    if let f = c.fragment, !f.isEmpty { d["name"] = f }
    let user = c.user ?? ""
    if type != "ss" && c.password != nil { throw NodeParseError.invalidInput }
    if type == "ss" {
        var auth = user
        if !auth.contains(":"), let data = decode64(auth), let decoded = String(data: data, encoding: .utf8) { auth = decoded }
        if let pass = c.password { auth = user + ":" + pass }
        guard let i = auth.firstIndex(of: ":") else { throw NodeParseError.invalidInput }
        d["cipher"] = String(auth[..<i]); d["password"] = String(auth[auth.index(after: i)...])
    } else if type == "vless" { d["uuid"] = user }
    else { d["password"] = user; d["tls"] = true }
    let permitted: Set<String> = ["security","sni","serverName","type","path","host","serviceName","flow","fp","allowInsecure","pbk","sid","alpn","encryption","headerType"]
    var q: [String: String] = [:]
    for item in c.queryItems ?? [] {
        guard permitted.contains(item.name), q[item.name] == nil, let v = item.value else { throw NodeParseError.unsafeField }
        q[item.name] = v
    }
    if type == "ss" && !q.isEmpty { throw NodeParseError.unsupported }
    if let sec = q["security"] {
        guard ["none","tls","reality"].contains(sec) else { throw NodeParseError.unsupported }
        d["tls"] = sec != "none"
        if sec == "reality" {
            guard type == "vless", let key = q["pbk"] else { throw NodeParseError.invalidInput }
            d["reality-opts"] = ["public-key": key, "short-id": q["sid"] ?? ""]
        }
    }
    if q["security"] != "reality" && (q["pbk"] != nil || q["sid"] != nil) { throw NodeParseError.invalidInput }
    if let e = q["encryption"], e != "none" { throw NodeParseError.unsupported }
    if let h = q["headerType"], h != "none" { throw NodeParseError.unsupported }
    if let a = q["alpn"] { d["alpn"] = a.components(separatedBy: ",") }
    if let s = q["sni"] ?? q["serverName"] { d[type == "trojan" || type == "hysteria2" ? "sni" : "servername"] = s }
    if let f = q["flow"] { d["flow"] = f }
    if let f = q["fp"] { d["client-fingerprint"] = f }
    if let v = q["allowInsecure"] {
        guard ["0","1","true","false"].contains(v) else { throw NodeParseError.invalidInput }
        d["skip-cert-verify"] = v == "1" || v == "true"
    }
    if let net = q["type"] {
        guard ["tcp","ws","grpc"].contains(net) else { throw NodeParseError.unsupported }
        d["network"] = net
        if net == "ws" {
            var opts: [String: Any] = [:]
            if let p = q["path"] { opts["path"] = p }
            if let h = q["host"] { opts["headers"] = ["Host":h] }
            d["ws-opts"] = opts
        } else if net == "grpc" { d["grpc-opts"] = ["grpc-service-name":q["serviceName"] ?? "default"] }
    }
    return try validateNode(d)
}

func parseNodes(_ input: String) throws -> [[String: Any]] {
    guard input.utf8.count <= 2_000_000 else { throw NodeParseError.limitExceeded }
    var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.contains("://"), !s.hasPrefix("{"), !s.hasPrefix("["),
       let data = decode64(s.components(separatedBy: .whitespacesAndNewlines).joined()),
       let decoded = String(data: data, encoding: .utf8) {
        s = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let hasProxies = s.range(of: #"(?m)^(?:proxies|['"]proxies['"])\s*:"#,
                              options: .regularExpression) != nil
    if hasProxies && !s.hasPrefix("{") {
        let nodes = try ClashYAML.proxies(s)
        guard nodes.count <= 4096 else { throw NodeParseError.limitExceeded }
        let supportedTypes: Set<String> = ["ss","vmess","vless","trojan","hysteria2"]
        var validated: [[String: Any]] = []
        for raw in nodes {
            if let t = (raw["type"] as? String)?.lowercased(), !supportedTypes.contains(t) {
                // Skip unsupported proxy types (e.g., socks5/http/tuic/snell) in multi-node Clash YAML subscriptions.
                continue
            }
            validated.append(try validateNode(raw))
        }
        guard !validated.isEmpty else { throw NodeParseError.unsupported }
        return validated
    }
    if s.hasPrefix("{") || s.hasPrefix("[") {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else {
            var reader = ClashYAML()
            let root = try reader.value(s, 0)
            let nodes = (root as? [String: Any])?["proxies"] as? [[String: Any]] ?? root as? [[String: Any]]
            guard let list = nodes, !list.isEmpty else { throw NodeParseError.invalidInput }
            guard list.count <= 4096 else { throw NodeParseError.limitExceeded }
            return try list.map(validateNode)
        }
        let list: [[String: Any]]?
        if let root = obj as? [String: Any] {
            guard root["proxies"] != nil else { throw NodeParseError.unsafeField }
            list = root["proxies"] as? [[String: Any]]
        } else { list = obj as? [[String: Any]] }
        guard let nodes = list, !nodes.isEmpty else { throw NodeParseError.invalidInput }
        guard nodes.count <= 4096 else { throw NodeParseError.limitExceeded }
        return try nodes.map(validateNode)
    }
    let lines = s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !lines.isEmpty else { throw NodeParseError.invalidInput }
    guard lines.count <= 4096 else { throw NodeParseError.limitExceeded }
    return try lines.map(parseLink)
}

// A deliberately restricted YAML reader. No tags, anchors, aliases, directives,
// block scalars or implicit object construction. Limits apply before recursion.
private struct ClashYAML {
    struct Line { let indent: Int; let text: String }
    var lines: [Line] = []
    var index = 0
    var budget = 100_000

    static func uncomment(_ s: String) -> String {
        let a = Array(s)
        var quote: Character? = nil
        var i = 0
        while i < a.count {
            let c = a[i]
            if let q = quote {
                if q == "\"" && c == "\\" { i += 2; continue }
                if c == q {
                    if q == "'" && i + 1 < a.count && a[i+1] == "'" { i += 2; continue }
                    quote = nil
                }
            } else if c == "\"" || c == "'" {
                // Quotes inside plain scalars are literal.
                if i == 0 || " :,[{".contains(a[i-1]) { quote = c }
            } else if c == "#" && (i == 0 || a[i-1].isWhitespace) {
                return String(a[..<i]).trimmingCharacters(in: .whitespaces)
            }
            i += 1
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func pair(_ s: String) -> (String, String)? {
        let a = Array(s)
        var quote: Character? = nil
        var depth = 0
        var i = 0
        while i < a.count {
            let c = a[i]
            if let q = quote {
                if q == "\"" && c == "\\" { i += 2; continue }
                if c == q {
                    if q == "'" && i + 1 < a.count && a[i+1] == "'" { i += 2; continue }
                    quote = nil
                }
            } else if c == "\"" || c == "'" {
                if i == 0 || " :,[{".contains(a[i-1]) { quote = c }
            } else if c == "[" || c == "{" { depth += 1 }
            else if c == "]" || c == "}" { depth -= 1 }
            else if c == ":" && depth == 0 && (i + 1 == a.count || a[i+1].isWhitespace) {
                return (String(a[..<i]).trimmingCharacters(in: .whitespaces),
                        String(a[(i+1)...]).trimmingCharacters(in: .whitespaces))
            }
            i += 1
        }
        return nil
    }

    static func scalar(_ s: String) throws -> Any {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { throw NodeParseError.invalidInput }
        if t.first == "\"" {
            guard let v = try? JSONSerialization.jsonObject(with: Data(t.utf8), options: [.fragmentsAllowed]) as? String else { throw NodeParseError.invalidInput }
            return v
        }
        if t.first == "'" {
            guard t.count >= 2, t.last == "'" else { throw NodeParseError.invalidInput }
            let inner = String(t.dropFirst().dropLast())
            let removed = inner.replacingOccurrences(of: "''", with: "")
            guard !removed.contains("'") else { throw NodeParseError.invalidInput }
            return inner.replacingOccurrences(of: "''", with: "'")
        }
        guard !["&","*","!","|",">","%","@","`"].contains(String(t.first!)),
              !t.contains(" : "), !t.contains("\n") else { throw NodeParseError.unsafeField }
        switch t {
        case "true", "True", "TRUE": return true
        case "false", "False", "FALSE": return false
        case "null", "Null", "NULL", "~": throw NodeParseError.invalidInput
        default:
            if t.range(of: "^-?(0|[1-9][0-9]*)$", options: .regularExpression) != nil, let n = Int(t) { return n }
            return t
        }
    }

    // Flow collections are split only outside quotes and nested collections.
    mutating func value(_ s: String, _ depth: Int) throws -> Any {
        guard depth < 24 else { throw NodeParseError.limitExceeded }
        budget -= 1
        guard budget > 0 else { throw NodeParseError.limitExceeded }
        guard let first = s.first, first == "[" || first == "{" else { return try Self.scalar(s) }
        let end: Character = first == "[" ? "]" : "}"
        guard s.last == end else { throw NodeParseError.invalidInput }
        let a = Array(s.dropFirst().dropLast())
        var parts: [String] = [], start = 0, nesting = 0, i = 0
        var quote: Character? = nil
        while i < a.count {
            let c = a[i]
            if let q = quote {
                if q == "\"" && c == "\\" { i += 2; continue }
                if c == q {
                    if q == "'" && i + 1 < a.count && a[i+1] == "'" { i += 2; continue }
                    quote = nil
                }
            } else if c == "\"" || c == "'" {
                if i == start || " :,[{".contains(a[i-1]) { quote = c }
            } else if c == "[" || c == "{" { nesting += 1 }
            else if c == "]" || c == "}" { nesting -= 1; if nesting < 0 { throw NodeParseError.invalidInput } }
            else if c == "," && nesting == 0 {
                parts.append(String(a[start..<i]).trimmingCharacters(in: .whitespaces)); start = i + 1
            }
            i += 1
        }
        guard nesting == 0, quote == nil else { throw NodeParseError.invalidInput }
        let tail = String(a[start...]).trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { parts.append(tail) }
        if first == "[" { return try parts.map { try value($0, depth + 1) } }
        var obj: [String: Any] = [:]
        for part in parts {
            guard let (k, v) = Self.pair(part), let key = try Self.scalar(k) as? String,
                  key != "<<", obj[key] == nil, !v.isEmpty else { throw NodeParseError.unsafeField }
            if key == "short-id" && v.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil {
                obj[key] = v
            } else { obj[key] = try value(v, depth + 1) }
        }
        return obj
    }

    mutating func block(_ indent: Int, _ depth: Int) throws -> Any {
        guard depth < 24, index < lines.count else { throw NodeParseError.limitExceeded }
        if lines[index].text == "-" || lines[index].text.hasPrefix("- ") {
            var arr: [Any] = []
            while index < lines.count && lines[index].indent == indent {
                let t = lines[index].text
                guard t == "-" || t.hasPrefix("- ") else { throw NodeParseError.invalidInput }
                let rest = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
                index += 1
                if rest.isEmpty {
                    guard index < lines.count, lines[index].indent > indent else { throw NodeParseError.invalidInput }
                    arr.append(try block(lines[index].indent, depth + 1))
                } else if Self.pair(rest) != nil {
                    // Treat the first inline mapping key as an indented line.
                    index -= 1
                    lines[index] = Line(indent: indent + 2, text: rest)
                    arr.append(try block(indent + 2, depth + 1))
                } else { arr.append(try value(rest, depth + 1)) }
                guard arr.count <= 4096 else { throw NodeParseError.limitExceeded }
            }
            return arr
        }
        var obj: [String: Any] = [:]
        while index < lines.count && lines[index].indent == indent {
            guard let (k, v) = Self.pair(lines[index].text),
                  let key = try Self.scalar(k) as? String, key != "<<", obj[key] == nil else { throw NodeParseError.unsafeField }
            index += 1
            if v.isEmpty {
                guard index < lines.count, lines[index].indent > indent else { throw NodeParseError.invalidInput }
                obj[key] = try block(lines[index].indent, depth + 1)
            } else if key == "short-id" && v.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil {
                obj[key] = v
            } else { obj[key] = try value(v, depth + 1) }
        }
        return obj
    }

    static func proxies(_ source: String) throws -> [[String: Any]] {
        var reader = ClashYAML()
        let raw = source.components(separatedBy: .newlines)
        guard raw.count <= 100_000 else { throw NodeParseError.limitExceeded }
        var collecting = false, found = false
        for line in raw {
            let indent = line.prefix(while: { $0 == " " }).count
            let tail = String(line.dropFirst(indent))
            let t = uncomment(tail)
            if t.isEmpty || t == "---" || t == "..." { continue }
            if tail.first == "\t" { throw NodeParseError.invalidInput }
            if indent == 0, let (key, val) = pair(t),
               (try? scalar(key) as? String) == "proxies" {
                guard !found else { throw NodeParseError.unsafeField }
                found = true; collecting = true
                if !val.isEmpty {
                    let v = try reader.value(val, 0)
                    guard let arr = v as? [[String: Any]], !arr.isEmpty, arr.count <= 4096 else { throw NodeParseError.invalidInput }
                    // Continue scanning for duplicate top-level proxies keys.
                    // Flow style is handled separately by the caller below.
                    return arr
                }
                continue
            }
            if collecting {
                // YAML permits an unindented sequence immediately after a key.
                if indent == 0 && !t.hasPrefix("- ") && t != "-" { collecting = false }
                else { reader.lines.append(Line(indent: indent, text: t)) }
            }
        }
        guard found, !reader.lines.isEmpty else { throw NodeParseError.invalidInput }
        let result = try reader.block(reader.lines[0].indent, 0)
        guard reader.index == reader.lines.count, let arr = result as? [[String: Any]], !arr.isEmpty else { throw NodeParseError.invalidInput }
        return arr
    }
}
