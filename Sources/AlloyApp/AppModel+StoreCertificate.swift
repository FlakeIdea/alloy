import AppKit
import AlloyCore

/// Battle.net's browser sign-ins (Google, Apple, Xbox, PlayStation…) finish only when the Mac trusts the certificate
/// Battle.net made for its local address (`StoreLocalCertificate`). Offered before Battle.net, or a game in its
/// environment, starts; never changed without the person's OK and macOS's own password prompt.
extension AppModel {
    /// Certificates the person said "Not Now" to while Alloy runs (asked again after Alloy restarts).
    private static var certificatesNotNow: Set<String> = []

    /// True when the question is shown; `start` runs once it's answered (whatever the answer).
    func offerStoreCertificate(before game: Game, then start: @escaping () -> Void) -> Bool {
        guard let prefix = prefix(game.prefixID) else { return false }
        let stores = Set(games.filter { $0.prefixID == game.prefixID }.compactMap { GameStore.store(for: $0) })
        guard let certificate = StoreLocalCertificate.known.lazy.filter({ stores.contains($0.store) })
                  .compactMap({ StoreLocalCertificate.find(for: $0.store, in: prefix) }).first,
              !Self.certificatesNotNow.contains(certificate.thumbprint),
              !certificate.isTrustedOnThisMac else { return false }
        let name = certificate.store.displayName
        let ask = NSAlert()
        ask.messageText = "Let \(name) finish sign-ins from your web browser?"
        ask.informativeText = """
            Signing in to \(name) with Google, Apple, Xbox, PlayStation or another account opens your web browser. \
            The browser sends the sign-in back to \(name) at \(certificate.host), an address on this Mac, using a \
            certificate \(name) made when it was installed. Windows trusts it; your Mac doesn't yet, so those sign-ins \
            never finish.

            Alloy can add it to your keychain, trusted only for \(certificate.host) and nothing else. macOS asks for \
            your password. Signing in with email and password works without this.
            """
        ask.addButton(withTitle: "Trust for \(certificate.host)…")
        ask.addButton(withTitle: "Not Now")
        guard ask.runModal() == .alertFirstButtonReturn else {
            Self.certificatesNotNow.insert(certificate.thumbprint)
            start()
            return true
        }
        Task.detached {
            let failure: String?
            do { try certificate.trustOnThisMac(); failure = nil } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            await MainActor.run {
                if let failure {
                    Self.certificatesNotNow.insert(certificate.thumbprint)
                    self.alert = AlertItem(title: "\(name)’s certificate wasn’t trusted",
                                           message: failure + " Signing in with email and password still works.")
                }
                start()
            }
        }
        return true
    }
}
