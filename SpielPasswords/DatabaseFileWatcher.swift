import Foundation

/// What `stat` says about the database file: cheap to read, and different after any write
/// from anywhere, including a replacement by another account (new inode, date, or size).
/// `nil` stands for a file that cannot be seen, which is not the same as a deleted one: a
/// file iCloud has not downloaded may have no `stat` either (`DatabaseFileAccess.isAwaitingDownload`),
/// so a missing signature is only a reason to ask, never a verdict. The session polls it
/// every few seconds and reads the file only when it changes
/// (`DatabaseSession.refreshFromDisk()`).
nonisolated struct FileSignature: Equatable, Sendable {
    let seconds: Int
    let nanoseconds: Int
    let size: Int64
    let inode: UInt64

    static func current(of url: URL) -> FileSignature? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileSignature(
            seconds: Int(info.st_mtimespec.tv_sec), nanoseconds: Int(info.st_mtimespec.tv_nsec),
            size: Int64(info.st_size), inode: UInt64(info.st_ino))
    }
}

/// Tells a session that the file it holds open was changed, moved, or deleted by something
/// else (`NSFilePresenter`). The callbacks arrive on the presenter's own operation queue,
/// not on the main actor; `handler` is called from there, and hops where it needs to.
/// Register with `NSFileCoordinator.addFilePresenter(_:)`, and remove when the session
/// locks or closes.
nonisolated final class DatabaseFilePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    enum Event: Sendable {
        /// Contents or attributes changed.
        case changed
        /// The file is about to be deleted.
        case deleted
        /// The file, or a folder above it, moved; this is the file's new location.
        case moved(URL)
        /// iCloud gained or resolved a conflict version of the file.
        case conflictsChanged
    }

    private let lock = NSLock()
    private var url: URL
    private let handler: @Sendable (Event) -> Void
    let presentedItemOperationQueue: OperationQueue

    init(url: URL, handler: @escaping @Sendable (Event) -> Void) {
        self.url = url
        self.handler = handler
        let queue = OperationQueue()
        queue.name = "SpielPasswords.filePresenter"
        queue.maxConcurrentOperationCount = 1
        presentedItemOperationQueue = queue
    }

    /// Read by the system from any thread, and changed when the file moves.
    var presentedItemURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return url
    }

    func presentedItemDidChange() {
        handler(.changed)
    }

    func presentedItemDidGain(_ version: NSFileVersion) {
        handler(.conflictsChanged)
    }

    func presentedItemDidResolveConflict(_ version: NSFileVersion) {
        handler(.conflictsChanged)
    }

    func presentedItemDidMove(to newURL: URL) {
        lock.lock()
        url = newURL
        lock.unlock()
        handler(.moved(newURL))
    }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
        handler(.deleted)
        completionHandler(nil)
    }
}
