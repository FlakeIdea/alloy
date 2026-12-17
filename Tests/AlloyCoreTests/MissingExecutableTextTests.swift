import Foundation
import Testing
@testable import AlloyCore

@Suite struct MissingExecutableTextTests {
    private let path = "/Volumes/Games Drive/All Games/Some Game/Game.exe"

    @Test func aDriveThatIsNotConnectedIsNamed() {
        let text = AlloyError.missingExecutableText(path: path, exists: { _ in false }, canList: { _ in false })
        #expect(text == "The drive “Games Drive” isn't connected, so Game.exe can't be found. Connect the drive and press Play again.")
        #expect(AlloyError.executableNotFound(path: "/Volumes/alloy-test-no-such-drive/Game/Game.exe").errorDescription?
            .hasPrefix("The drive “alloy-test-no-such-drive” isn't connected") == true)
    }

    @Test func aDriveMacOSKeepsAlloyOutOfIsSaidWithWhereToAllowIt() {
        let text = AlloyError.missingExecutableText(path: path, exists: { $0 == "/Volumes/Games Drive" }, canList: { _ in false })
        #expect(text.hasPrefix("macOS isn't letting Alloy read the drive “Games Drive”, so Game.exe can't be found."))
        #expect(text.contains("Files and Folders > Alloy > Removable Volumes"))
    }

    @Test func aFileThatIsReallyGoneIsStillSaidAsBefore() {
        let gone = "The executable could not be found at \(path). It may have been moved, renamed or deleted."
        #expect(AlloyError.missingExecutableText(path: path, exists: { _ in true }, canList: { _ in true }) == gone)
        // Not on an external drive: nothing about drives.
        let home = "/Users/a/Games/Some Game/Game.exe"
        #expect(AlloyError.missingExecutableText(path: home, exists: { _ in false }, canList: { _ in false })
                == "The executable could not be found at \(home). It may have been moved, renamed or deleted.")
        // A file at the top of a drive's name space that isn't on a drive.
        #expect(AlloyError.missingExecutableText(path: "/Volumes/Game.exe", exists: { _ in false }, canList: { _ in false })
            .hasPrefix("The executable could not be found"))
    }
}
