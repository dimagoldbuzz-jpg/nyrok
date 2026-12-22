import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let id = "b831381d-6324-4d53-ad4f-8cda48b30811"
let key = "Z84J2IelR9ch3k8VtlVhhs5ycBUlXA7wHBWcBrjqnAw"
let pin = String(repeating: "ab", count: 32)

func vmess(_ value: [String: Any]) -> String {
    "vmess://" + (try! JSONSerialization.data(withJSONObject: value)).base64EncodedString()
}

let links: [String: String] = [
    "live-vless": "vless://\(id)@127.0.0.1:21001?type=xhttp&path=%2Flive&security=none#Live",
    "live-shadowsocks": "ss://" + Data("aes-256-gcm:nyrok-test".utf8).base64EncodedString() + "@127.0.0.1:21002#Live",
    "live-trojan": "trojan://nyrok-test@127.0.0.1:21003?security=none#Live",
    "live-vmess": vmess(["v": "2", "ps": "Live", "add": "127.0.0.1", "port": "21004", "id": id, "aid": 0, "net": "ws", "path": "/live", "tls": ""]),
    "reality": "vless://\(id)@de.example.com:443?encryption=none&flow=xtls-rprx-vision&type=tcp&security=reality&sni=www.apple.com&fp=chrome&pbk=\(key)&sid=0123abcd&spx=%2F#🇩🇪 Германия, Франкфурт",
    "xhttp-tls": "vless://\(id)@nl.example.com:443?type=xhttp&mode=packet-up&path=%2Fx&host=cdn.example.com&security=tls&sni=cdn.example.com&alpn=h2&extra=%7B%22xPaddingBytes%22%3A%22100-1000%22%7D#NL",
    "ws-tls": "vless://\(id)@us.example.com:443?type=ws&path=%2Fws&security=tls#USA",
    "grpc-reality": "vless://\(id)@1.2.3.4:443?type=grpc&serviceName=api&mode=multi&security=reality&sni=www.apple.com&pbk=\(key)&sid=#Grpc",
    "httpupgrade": "vless://\(id)@[2001:db8::1]:8443?type=httpupgrade&path=%2Fup&security=tls&sni=a.example.com#V6",
    "http-header": "vless://\(id)@10.0.0.5:80?type=tcp&headerType=http&host=a.example.com&path=%2F&security=none&encryption=none#Header",
    "trojan-tls": "trojan://p%40ss@fi.example.com:443?sni=fi.example.com&fp=safari#Helsinki",
    "hysteria": "hy2://secret@jp.example.com:443/?sni=jp.example.com&obfs=salamander&obfs-password=mask&pinSHA256=\(pin)#Tokyo",
    "shadowsocks-2022": "ss://" + Data("2022-blake3-aes-256-gcm:\(Data(repeating: 7, count: 32).base64EncodedString())".utf8).base64EncodedString() + "@se.example.com:8388#SS",
    "socks": "socks://" + Data("user:pass".utf8).base64EncodedString() + "@10.0.0.1:1080#Socks"
]

var failures = 0
func expect(_ condition: Bool, _ what: String) {
    if !condition {
        failures += 1
        print("FAIL", what)
    }
}

for (name, link) in links {
    let found = Import.servers(from: link)
    expect(found.count == 1, "\(name) parses")
    guard let server = found.first else { continue }
    for mode in Mode.allCases {
        let text = try Config.build(server: server, options: Options(mode: mode))
        let suffix = mode == .all ? "" : "-\(mode.rawValue)"
        try text.write(to: output.appendingPathComponent(name + suffix + ".json"), atomically: true, encoding: .utf8)
    }
    let rules = Rules(direct: "example.org, *.test.com https://a.b.com/x 10.1.0.0/16 geosite:unknown", proxy: "geosite:category-ru full:one.com", block: "ads.com 8.8.4.4 geoip:ads 1.1.1.1/99")
    let tuned = try Config.build(server: server, options: Options(mode: .russiaDirect, rules: rules, fragment: Fragment(), mux: true, mtu: 1400))
    try tuned.write(to: output.appendingPathComponent(name + "-tuned.json"), atomically: true, encoding: .utf8)
    expect(!tuned.contains("unknown") && !tuned.contains("geoip:ads") && !tuned.contains("1.1.1.1/99"), "\(name) drops bad rules")
    try Config.probe(server: server, interface: name.hasPrefix("live") ? nil : "en0").write(to: output.appendingPathComponent(name + "-probe.json"), atomically: true, encoding: .utf8)
    let json = try server.json()
    let again = Import.servers(from: json)
    expect(again.count == 1 && again[0].host == server.host && again[0].port == server.port, "\(name) survives JSON export")
}

let plain = links.values.sorted().joined(separator: "\n")
expect(Import.servers(from: plain).count == links.count, "plain list")
expect(Import.servers(from: Data(plain.utf8).base64EncodedString()).count == links.count, "base64 list")
expect(Import.servers(from: "vless://broken\nhello\nkcp://a@b:1").isEmpty, "junk is ignored")
expect(Import.servers(from: "<html>404</html>").isEmpty, "html is ignored")
expect(Import.servers(from: "vless://\(id)@a.example.com:80?type=tcp&security=none#Open").isEmpty, "open vless is refused")
expect(Address.isPrivate("172.31.0.1") && !Address.isPrivate("172.32.0.1") && !Address.isPrivate("8.8.8.8"), "private addresses")
let profile = Data(#"{"Name":"T","GlobalProxy":"false","DirectSites":["geosite:ru","a.com"],"DirectIp":["10.0.0.0/8"],"BlockSites":["b.com"]}"#.utf8).base64EncodedString()
let imported = Rules(link: "happ://routing/onadd/\(profile)")
expect(imported?.isGlobal == false && imported?.direct.count == 3 && imported?.block == ["b.com"], "routing profile")
expect(Rules(link: "happ://routing/off") == nil, "routing off")
expect(Fragment(packets: "x", length: "5-1", delay: "0").length == "100-200" && Fragment(length: "3-9").length == "3-9", "fragment ranges")
let swapped = try Config.mapAddresses(try Config.build(server: Import.servers(from: links["reality"]!)[0], options: Options(resolver: .google))) { $0 == "de.example.com" ? "9.9.9.9" : $0 }
expect(swapped.contains("\"address\":\"9.9.9.9\"") && !swapped.contains("de.example.com"), "address is replaced")
print(failures == 0 ? "ok \(links.count) links" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
