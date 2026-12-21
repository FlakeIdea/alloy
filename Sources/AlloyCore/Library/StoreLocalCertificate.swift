import Foundation
import Security

/// A store's own certificate for a local address, which the store adds to Windows' trusted list so the web browser can
/// hand a finished sign-in back to the app.
///
/// Battle.net's "Continue with Google / Apple / Xbox…" opens the web browser; when the sign-in finishes there, Blizzard's
/// page calls Battle.net's local server at `https://localbattle.net:<port>/login-callback/…` (localbattle.net points to
/// 127.0.0.1). Battle.net makes that server's certificate when it's installed and trusts it in Windows. Under Wine it is
/// trusted only inside the environment, so the Mac's browser refused the call: the page said "You can now return to your
/// Battle.net game or app" and the app waited on "Use your browser to complete the login" for good (20 Dec).
///
/// Alloy offers to trust that one certificate on the Mac, for secure connections to that one host name only.
public struct StoreLocalCertificate: Equatable, Sendable {
    public var store: GameStore
    /// The certificate (DER).
    public var der: Data
    /// The only host name it's trusted for.
    public var host: String
    /// SHA-1 of the certificate, upper-case hex, as Windows names it in the registry.
    public var thumbprint: String

    /// The stores that use one, with its common name and host name.
    public static let known: [(store: GameStore, commonName: String, host: String)] = [
        (.battlenet, "Blizzard Battle.net Local Cert", "localbattle.net"),
    ]

    /// The certificate the store added to the environment's trusted list, when there is one and it is what it should
    /// be: self-signed, named as the store names it, for its one local host name, and not able to sign other
    /// certificates.
    public static func find(for store: GameStore, in prefix: WinePrefix) -> StoreLocalCertificate? {
        guard let entry = known.first(where: { $0.store == store }),
              let text = try? String(contentsOf: prefix.path.appendingPathComponent("system.reg"), encoding: .utf8) else { return nil }
        for (thumbprint, blob) in rootCertificateBlobs(inRegistry: text) {
            guard let der = certificate(inBlob: blob), let cert = SecCertificateCreateWithData(nil, der as CFData),
                  SecCertificateCopySubjectSummary(cert) as String? == entry.commonName,
                  isOnlyFor(host: entry.host, der: der) else { continue }
            return StoreLocalCertificate(store: store, der: der, host: entry.host, thumbprint: thumbprint)
        }
        return nil
    }

    /// Whether the Mac already accepts it for secure connections to its host.
    public var isTrustedOnThisMac: Bool {
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { return false }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(cert, SecPolicyCreateSSL(true, host as CFString), &trust) == errSecSuccess,
              let trust else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// Adds it to the login keychain, trusted for secure connections to its host only. macOS asks for the person's
    /// password (or Touch ID) first; nothing changes if they cancel.
    public func trustOnThisMac() throws {
        guard let cert = SecCertificateCreateWithData(nil, der as CFData) else { throw AlloyError.launchFailed("The certificate couldn't be read.") }
        let add = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: cert] as [CFString: Any] as CFDictionary, nil)
        guard add == errSecSuccess || add == errSecDuplicateItem else { throw Self.error(add) }
        let constraint: [String: Any] = [
            kSecTrustSettingsPolicy: SecPolicyCreateSSL(true, host as CFString),
            kSecTrustSettingsPolicyString: host,
            kSecTrustSettingsResult: NSNumber(value: SecTrustSettingsResult.trustRoot.rawValue),
        ]
        let status = SecTrustSettingsSetTrustSettings(cert, .user, [constraint] as CFArray)
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    private static func error(_ status: OSStatus) -> Error {
        if status == errSecAuthFailed || status == errAuthorizationCanceled || status == errSecUserCanceled {
            return AlloyError.launchFailed("Nothing was changed: macOS didn't get your OK.")
        }
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return AlloyError.launchFailed("macOS refused: \(text)")
    }

    // MARK: Reading the environment's registry

    /// `[Software\\Microsoft\\SystemCertificates\\Root\\Certificates\\<SHA-1>]` keys and their "Blob" values.
    static func rootCertificateBlobs(inRegistry text: String) -> [(thumbprint: String, blob: Data)] {
        let header = #"[Software\\Microsoft\\SystemCertificates\\Root\\Certificates\\"#
        var found: [(String, Data)] = []
        var thumbprint: String?
        var collecting: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var hex = collecting {
                hex += line
                if hex.hasSuffix("\\") { collecting = String(hex.dropLast()); continue }
                collecting = nil
                if let thumbprint, let data = bytes(hex) { found.append((thumbprint, data)) }
                continue
            }
            if line.hasPrefix("[") {
                thumbprint = nil
                if line.hasPrefix(header), let end = line.firstIndex(of: "]") {
                    let name = String(line[line.index(line.startIndex, offsetBy: header.count)..<end])
                    if name.count == 40, name.allSatisfy(\.isHexDigit) { thumbprint = name.uppercased() }
                }
                continue
            }
            if thumbprint != nil, line.hasPrefix(#""Blob"=hex:"#) {
                let hex = String(line.dropFirst(#""Blob"=hex:"#.count))
                if hex.hasSuffix("\\") { collecting = String(hex.dropLast()); continue }
                if let thumbprint, let data = bytes(hex) { found.append((thumbprint, data)) }
            }
        }
        return found
    }

    static func bytes(_ hex: String) -> Data? {
        var data = Data()
        for part in hex.split(separator: ",") {
            guard let byte = UInt8(part.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    /// The certificate in a serialized store entry: properties of (id, 1, length, bytes), the certificate is id 0x20.
    static func certificate(inBlob blob: Data) -> Data? {
        let bytes = [UInt8](blob)
        var at = 0
        func word(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24 }
        while at + 12 <= bytes.count {
            let id = word(at), length = word(at + 8)
            let start = at + 12
            guard length >= 0, start + length <= bytes.count else { return nil }
            if id == 0x20 { return Data(bytes[start..<(start + length)]) }
            at = start + length
        }
        return nil
    }

    /// True when the certificate names exactly this one host and can't sign other certificates. Read from the DER:
    /// the subject alternative name holds one DNS name, and there's no basic-constraints "CA" flag set.
    static func isOnlyFor(host: String, der: Data) -> Bool {
        guard let cert = SecCertificateCreateWithData(nil, der as CFData),
              let values = SecCertificateCopyValues(cert, [kSecOIDSubjectAltName, kSecOIDBasicConstraints] as CFArray, nil)
                as? [String: [String: Any]] else { return false }
        if let constraints = values[kSecOIDBasicConstraints as String]?[kSecPropertyKeyValue as String] as? [[String: Any]],
           constraints.contains(where: { ($0[kSecPropertyKeyLabel as String] as? String) == "Certificate Authority"
               && ($0[kSecPropertyKeyValue as String] as? String)?.lowercased() == "yes" }) {
            return false
        }
        guard let names = values[kSecOIDSubjectAltName as String]?[kSecPropertyKeyValue as String] as? [[String: Any]] else { return false }
        // Each name is labelled with its kind ("DNS Name", "IP Address"…); "Critical" is a flag, not a name.
        let named = names.filter { ($0[kSecPropertyKeyLabel as String] as? String) != "Critical" }
        return named.count == 1 && (named[0][kSecPropertyKeyLabel as String] as? String) == "DNS Name"
            && (named[0][kSecPropertyKeyValue as String] as? String)?.lowercased() == host
    }
}
