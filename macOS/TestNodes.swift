import Foundation

@main
struct TestNodes {
    static func main() throws {
        let uuid = "12345678-1234-4234-8234-123456789abc"
        let ssAuth = Data("aes-128-gcm:synthetic".utf8).base64EncodedString()
        let links = """
        ss://\(ssAuth)@example.com:443#SS
        vless://\(uuid)@example.com:443?security=tls&type=ws&path=%2Ftest&host=example.com#VL
        trojan://synthetic@example.com:443?sni=example.com
        hy2://synthetic@example.com:443
        """
        let nodes = try parseNodes(links)
        precondition(nodes.count == 4 && nodes[1]["network"] as? String == "ws")
        let encoded = Data(links.utf8).base64EncodedString()
        let decoded = try parseNodes(encoded)
        precondition(decoded.count == 4)
        let vm: [String: Any] = ["add":"example.com","port":"443","id":uuid,"aid":"0","net":"ws","path":"/test"]
        let vmData = try JSONSerialization.data(withJSONObject: vm)
        let vmNodes = try parseNodes("vmess://" + vmData.base64EncodedString())
        precondition(vmNodes[0]["type"] as? String == "vmess")
        let json = try JSONSerialization.data(withJSONObject: ["proxies":nodes])
        let roundtrip = try parseNodes(String(decoding: json, as: UTF8.self))
        precondition(roundtrip.count == 4)
        let bad = [
            "{\"proxies\":[{\"type\":\"ss\",\"server\":\"example.com\",\"port\":443,\"plugin\":\"evil\"}]}",
            "{\"proxies\":[{\"type\":\"vless\",\"server\":\"example.com\",\"port\":443,\"uuid\":\"\(uuid)\",\"ws-opts\":{\"headers\":{\"Authorization\":\"x\"}}}]}",
            "trojan://synthetic@example.com:443?plugin=x",
            "file:///tmp/synthetic",
            "vless://bad@example.com:443",
            "trojan://synthetic@example.com:70000"
        ]
        for s in bad {
            do { _ = try parseNodes(s); fatalError("Expected rejection") }
            catch is NodeParseError { }
        }
        print("Offline node tests passed")
    }
}
