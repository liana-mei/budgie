import Foundation

enum SafeFile {
    private static let unfinished = ".new"

    static func unfinishedName(of name: String) -> String { name + unfinished }

    /// Puts the whole file on the disk before it takes the old one's place, so a power cut leaves the old or the new, never a mix.
    static func write(_ data: Data, to file: URL) throws(StorageError) {
        let new = file.path + unfinished
        let handle = open(new, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard handle >= 0 else { throw .cannotSave }
        let written = fchmod(handle, 0o600) == 0 && write(data, to: handle) && fcntl(handle, F_FULLFSYNC) == 0
        guard close(handle) == 0, written, rename(new, file.path) == 0 else {
            unlink(new)
            throw .cannotSave
        }
        // The new name has to reach the disk too. The file itself is already safe, so this can't fail the save.
        let folder = open(file.deletingLastPathComponent().path, O_RDONLY)
        if folder >= 0 {
            _ = fcntl(folder, F_FULLFSYNC)
            close(folder)
        }
    }

    private static func write(_ data: Data, to handle: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = Darwin.write(handle, bytes.baseAddress! + done, bytes.count - done)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            return true
        }
    }
}

/// Keeps a second copy of the app out of the folder until this is let go.
final class FolderLock {
    private let handle: Int32

    init(_ folder: URL) throws(StorageError) {
        handle = open(folder.path, O_RDONLY | O_CLOEXEC)
        guard handle >= 0 else { throw .cannotOpen }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            let isBusy = errno == EWOULDBLOCK
            throw isBusy ? .inUse : .cannotOpen
        }
    }

    // If init throws after opening, Swift still runs this, because the only property is set.
    deinit { if handle >= 0 { close(handle) } }
}
