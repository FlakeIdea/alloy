import Foundation
import Testing
@testable import AlloyCore

/// Start-up reads the games' folders off the main thread: the window never waits behind a macOS question about a
/// folder (an external drive, Downloads). `BackgroundRead` hands the result over at once when it is ready within a
/// moment, later otherwise; `GameFolderCheck` is the look at the folders that used to run in place.
@Suite struct StartUpReadTests {
    @Test func aQuickReadIsUsedAtOnce() {
        let read = BackgroundRead { 7 }
        let later = Counter()
        // A generous wait: the read is a few instructions long, and the wait ends as soon as it is done.
        #expect(read.value(within: 30) { _ in later.add() } == 7)
        #expect(later.count == 0)
    }

    @Test func aReadHeldUpComesLaterAndTheCallerIsNotKept() {
        // The read is held the way a macOS question holds one, until the test lets it go.
        let answered = DispatchSemaphore(value: 0), arrived = DispatchSemaphore(value: 0)
        let read = BackgroundRead { () -> Int in answered.wait(); return 7 }
        let late = Box<Int?>(nil), calls = Counter()
        let started = Date()
        let ready = read.value(within: 0.05) { value in late.value = value; calls.add(); arrived.signal() }
        #expect(ready == nil)
        // The caller went on while the read was still held (it would have waited for good otherwise).
        #expect(Date().timeIntervalSince(started) < 20)
        #expect(calls.count == 0)
        answered.signal()
        #expect(arrived.wait(timeout: .now() + 30) == .success)
        #expect(late.value == 7)
        #expect(calls.count == 1)
    }

    @Test func foldersThatAreGoneAreToldFromFoldersOnADiskThatIsNotConnected() throws {
        let dir = TempDir()
        let here = Game(name: "Here", folder: dir.url.appendingPathComponent("Here"), executableRelativePath: "game.exe")
        try FileManager.default.createDirectory(at: here.folder, withIntermediateDirectories: true)
        let gone = Game(name: "Gone", folder: dir.url.appendingPathComponent("Gone"), executableRelativePath: "game.exe")
        let unplugged = Game(name: "Unplugged", folder: URL(fileURLWithPath: "/Volumes/No Such Drive \(UUID().uuidString)/Games/Unplugged"),
                             executableRelativePath: "game.exe")
        let result = GameFolderCheck.run(games: [here, gone, unplugged], environmentStorage: dir.url)
        #expect(result.present == [here.id])
        #expect(result.gone == [gone.id])
        #expect(result.missingDisk == nil)
    }

    @Test func environmentsOnADiskThatIsNotConnectedAreNamed() {
        let dir = TempDir()
        let name = "No Such Drive \(UUID().uuidString)"
        let gone = Game(name: "Gone", folder: dir.url.appendingPathComponent("Gone"), executableRelativePath: "game.exe")
        let result = GameFolderCheck.run(games: [gone], environmentStorage: URL(fileURLWithPath: "/Volumes/\(name)/Alloy"))
        #expect(result.missingDisk == name)
        // The folders are still looked at: a message about a folder that's back is dropped either way.
        #expect(result.gone == [gone.id])
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func add() { lock.withLock { n += 1 } }
    var count: Int { lock.withLock { n } }
}

private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
