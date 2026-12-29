import CouchloomCore
import Foundation
import Security

/// One of the two TLS identities of the tests (tools/make-test-identities.sh): a key and a
/// self-signed certificate shaped like a receiver's own.
public struct TestIdentity: @unchecked Sendable {
    public static let tvA = TestIdentity(name: "tv-a")
    public static let tvB = TestIdentity(name: "tv-b")

    public let identity: SecIdentity
    public let certificateDER: Data
    /// The pin as OpenSSL computed it when the identity was made.
    public let pin: TVPin

    init(name: String) {
        let folder = Bundle.module.resourceURL!.appendingPathComponent("identities")
        func file(_ ext: String) -> Data { try! Data(contentsOf: folder.appendingPathComponent("\(name).\(ext)")) }
        certificateDER = file("der")
        pin = TVPin(String(decoding: file("pin"), as: UTF8.self))!
        var options: [String: Any] = [kSecImportExportPassphrase as String: "couchloom-test"]
        #if os(macOS)
            // Keep the test key out of the keychain of the Mac that runs the tests.
            options[kSecImportToMemoryOnly as String] = true
        #endif
        var items: CFArray?
        let status = SecPKCS12Import(file("p12") as CFData, options as CFDictionary, &items)
        precondition(status == errSecSuccess, "SecPKCS12Import: \(status)")
        let first = (items as! [[String: Any]])[0]
        identity = first[kSecImportItemIdentity as String] as! SecIdentity
    }
}
