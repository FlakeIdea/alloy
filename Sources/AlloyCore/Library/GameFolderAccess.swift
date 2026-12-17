import Foundation

/// Whether a game's own folder can be written to. Reads only that folder's attributes, never other folders on its drive.
public enum GameFolderAccess {
    public static func isReadOnly(_ folder: URL, fileManager: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return false }
        if (try? folder.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true { return true }
        return !fileManager.isWritableFile(atPath: folder.path)
    }
}
