import Foundation
import Darwin

private func wgFamily(_ s: String) -> Int32? {
    var v4 = in_addr()
    var v6 = in6_addr()
    if inet_pton(AF_INET, s, &v4) == 1 { return AF_INET }
    if inet_pton(AF_INET6, s, &v6) == 1 { return AF_INET6 }
    return nil
}

func parseWireGuard(_ text: String, name: String = "WireGuard") throws -> [String:Any] {
    let invalid = NodeParseError.invalidInput
    guard text.utf8.count <= 65536 else { throw NodeParseError.limitExceeded }
    var section = ""
    var fields = [String:String]()
    for raw in text.components(separatedBy: .newlines) {
        let line = String(raw.prefix { $0 != "#" && $0 != ";" }).trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { continue }
        if line.lowercased() == "[interface]", section.isEmpty { section = "interface"; continue }
        if line.lowercased() == "[peer]", section == "interface" { section = "peer"; continue }
        let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[1].isEmpty else { throw invalid }
        let key = parts[0].lowercased()
        let allowed: Set<String> = section == "interface"
            ? ["privatekey","address","dns","mtu","listenport","table","fwmark","saveconfig"]
            : section == "peer" ? ["publickey","presharedkey","endpoint","allowedips","persistentkeepalive"] : []
        guard allowed.contains(key) else { throw NodeParseError.unsupported }
        if let old = fields[key] {
            guard ["address","dns","allowedips"].contains(key) else { throw invalid }
            fields[key] = old + "," + parts[1]
        } else { fields[key] = parts[1] }
    }
    guard section == "peer" else { throw invalid }
    func items(_ key: String) -> [String] {
        (fields[key] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    func keyValue(_ key: String) throws -> String {
        guard let s = fields[key], let data = Data(base64Encoded: s), data.count == 32,
              data.base64EncodedString() == s, data.contains(where: { $0 != 0 }) else { throw invalid }
        return s
    }
    let endpoint = fields["endpoint"] ?? ""
    guard let colon = endpoint.lastIndex(of: ":"),
          let port = Int(endpoint[endpoint.index(after: colon)...]), (1...65535).contains(port) else { throw invalid }
    var host = String(endpoint[..<colon])
    if host.hasPrefix("["), host.hasSuffix("]") {
        host = String(host.dropFirst().dropLast())
        guard wgFamily(host) == AF_INET6 else { throw invalid }
    } else {
        guard !host.isEmpty, host.count <= 253,
              host.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else { throw invalid }
    }
    let allowed = items("allowedips")
    guard allowed.contains("0.0.0.0/0"), allowed.allSatisfy({ ["0.0.0.0/0","::/0"].contains($0) }) else { throw NodeParseError.unsupported }
    let safeName = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._-")).contains($0) }.prefix(40))
    var node: [String:Any] = ["type":"wireguard","name":safeName.isEmpty ? "WireGuard" : safeName,
        "server":host,"port":port,"udp":true,"private-key":try keyValue("privatekey"),"public-key":try keyValue("publickey")]
    if fields["presharedkey"] != nil { node["pre-shared-key"] = try keyValue("presharedkey") }
    for addr in items("address") {
        let parts = addr.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, let family = wgFamily(parts[0]) else { throw invalid }
        if parts.count == 2 {
            guard let prefix = Int(parts[1]), (0...(family == AF_INET ? 32 : 128)).contains(prefix) else { throw invalid }
        }
        if family == AF_INET6 && !allowed.contains("::/0") { continue }
        let field = family == AF_INET ? "ip" : "ipv6"
        guard node[field] == nil else { throw NodeParseError.unsupported }
        node[field] = parts[0]
    }
    guard node["ip"] != nil else { throw invalid }
    for (source, target, range) in [("mtu","mtu",576...65535),("persistentkeepalive","persistent-keepalive",0...65535)] {
        if let s = fields[source] {
            guard let n = Int(s), range.contains(n) else { throw invalid }
            node[target] = n
        }
    }
    let dns = items("dns").filter { wgFamily($0) == AF_INET || (node["ipv6"] != nil && wgFamily($0) == AF_INET6) }
    if !dns.isEmpty { node["dns"] = dns; node["remote-dns-resolve"] = true }
    return node
}

// Revalidate the structured profile at the privileged service boundary.
func validateWireGuardNode(_ node: [String:Any]) throws -> [String:Any] {
    let keys: Set<String> = ["name","type","server","port","udp","private-key","public-key","pre-shared-key",
                             "ip","ipv6","mtu","persistent-keepalive","dns","remote-dns-resolve"]
    guard Set(node.keys).isSubset(of: keys),
          let host = node["server"] as? String, !host.isEmpty, host.count <= 253,
          host.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:").contains($0) }),
          let port = node["port"] as? Int, (1...65535).contains(port),
          let ip = node["ip"] as? String, wgFamily(ip) == AF_INET,
          let privateKey = node["private-key"] as? String, let publicKey = node["public-key"] as? String,
          Data(base64Encoded: privateKey)?.count == 32, Data(base64Encoded: publicKey)?.count == 32 else {
        throw NodeParseError.invalidInput
    }
    var addresses = [ip]
    if let ipv6 = node["ipv6"] as? String {
        guard wgFamily(ipv6) == AF_INET6 else { throw NodeParseError.invalidInput }
        addresses.append(ipv6)
    }
    let endpoint = host.contains(":") ? "[" + host + "]:" + String(port) : host + ":" + String(port)
    var lines = ["[Interface]", "PrivateKey = " + privateKey, "Address = " + addresses.joined(separator: ","),
                 "[Peer]", "PublicKey = " + publicKey, "Endpoint = " + endpoint,
                 "AllowedIPs = " + (addresses.count == 2 ? "0.0.0.0/0,::/0" : "0.0.0.0/0")]
    if let key = node["pre-shared-key"] as? String {
        guard Data(base64Encoded: key)?.count == 32 else { throw NodeParseError.invalidInput }
        lines.append("PresharedKey = " + key)
    }
    if let dns = node["dns"] as? [String], !dns.isEmpty {
        guard dns.count <= 8, dns.allSatisfy({ wgFamily($0) != nil }) else { throw NodeParseError.invalidInput }
        lines.insert("DNS = " + dns.joined(separator: ","), at: 2)
    }
    if let mtu = node["mtu"] as? Int { lines.insert("Mtu = " + String(mtu), at: 1) }
    if let keepalive = node["persistent-keepalive"] as? Int {
        lines.append("PersistentKeepalive = " + String(keepalive))
    }
    return try parseWireGuard(lines.joined(separator: "\n"))
}

// Both the connection helper and the temporary latency core accept the same fields.
func validatedProxies(_ nodes: [[String:Any]]) throws -> [[String:Any]] {
    try nodes.enumerated().map { index, node in
        var copy = try node["type"] as? String == "wireguard" ? validateWireGuardNode(node) : validateNode(node)
        copy["name"] = "line" + String(index)
        return copy
    }
}
