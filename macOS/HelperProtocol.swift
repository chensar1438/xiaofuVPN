import Foundation
import Security

let helperLabel = "local.xiaofu.helper"
let helperDirectory = "/Library/PrivilegedHelperTools"
let helperHashFile = helperDirectory + "/local.xiaofu.clienthash"
let helperCore = helperDirectory + "/local.xiaofu.mihomo"
let helperExecutable = helperDirectory + "/local.xiaofu.helper"
let helperGeoIP = helperDirectory + "/local.xiaofu.geoip.dat"
let helperGeoSite = helperDirectory + "/local.xiaofu.geosite.dat"

@objc protocol HelperProtocol {
    func ping(_ reply: @escaping (Bool) -> Void)
    func start(_ node: Data, tun: Bool, reply: @escaping (Bool, String) -> Void)
    func switchTunnel(_ enabled: Bool, reply: @escaping (Bool, String) -> Void)
    func controller(_ reply: @escaping (Int, String) -> Void)
    func status(_ reply: @escaping (Bool, String) -> Void)
    func diagnostics(_ reply: @escaping (String) -> Void)
    func stop(_ reply: @escaping (Bool) -> Void)
}

func signingHash(_ code: SecCode) -> String? {
    var info: CFDictionary?
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let data = (info as? [String:Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
    return data.map { String(format: "%02x", $0) }.joined()
}
