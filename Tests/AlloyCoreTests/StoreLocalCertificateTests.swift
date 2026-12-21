import Foundation
import Testing
@testable import AlloyCore

@Suite struct StoreLocalCertificateTests {
    /// Wine keeps Windows' trusted certificates in system.reg as "Blob" values split over lines ending in `\`.
    @Test func readsRootCertificatesFromTheRegistry() {
        let thumb = String(repeating: "AB", count: 20)
        let text = #"""
            [Software\\Microsoft\\SystemCertificates\\Root\\Certificates\\\#(thumb)] 1797774121
            #time=1dd9087e402e26c
            "Blob"=hex:03,00,00,00,01,00,00,00,02,00,00,00,aa,bb,20,00,00,00,01,00,00,00,\
              03,00,00,00,30,01,02

            [Software\\Microsoft\\SystemCertificates\\CA\\Certificates\\\#(thumb)] 1797774121
            "Blob"=hex:20,00,00,00,01,00,00,00,01,00,00,00,99

            [Software\\Microsoft\\SystemCertificates\\Root\\Certificates\\NOTAHASH] 1
            "Blob"=hex:20,00,00,00,01,00,00,00,01,00,00,00,99
            """#
        let blobs = StoreLocalCertificate.rootCertificateBlobs(inRegistry: text)
        #expect(blobs.count == 1)
        #expect(blobs.first?.thumbprint == thumb)
        #expect(blobs.first.flatMap { StoreLocalCertificate.certificate(inBlob: $0.blob) } == Data([0x30, 0x01, 0x02]))
    }

    @Test func aBlobWithoutACertificateOrCutShortGivesNothing() {
        #expect(StoreLocalCertificate.certificate(inBlob: Data([3, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 7])) == nil)
        #expect(StoreLocalCertificate.certificate(inBlob: Data([0x20, 0, 0, 0, 1, 0, 0, 0, 9, 0, 0, 0, 1])) == nil)
        #expect(StoreLocalCertificate.bytes("0a,zz") == nil)
    }

    /// Only Battle.net, and only for its one local host name.
    @Test func onlyBattleNetsLocalCertificateIsKnown() {
        #expect(StoreLocalCertificate.known.map(\.store) == [.battlenet])
        #expect(StoreLocalCertificate.known.first?.host == "localbattle.net")
        #expect(!StoreLocalCertificate.isOnlyFor(host: "localbattle.net", der: Data([0x30, 0x00])))
    }
}
