import Foundation
import os

/// Locks for the changes this app makes to an image file: a metadata rewrite
/// (read, rebuild, swap), a cull flag or rating write, and a move to the Trash
/// or another folder. Holding a file's lock makes each of them whole with
/// respect to the others on that file, so a flag set while a rewrite runs isn't
/// lost to the swap, and a rewrite can't bring back a file moved away while it ran.
///
/// The locks are shared out by path: one file always takes the same lock, and
/// work on another file (an export, a copy in the Outgoing cache) almost never
/// waits on it. Not reentrant: a body must never take another of these locks.
nonisolated enum ImageFileLock {
    private static let stripes = (0 ..< 64).map { _ in OSAllocatedUnfairLock() }

    static func withLock<T: Sendable>(path: String, _ body: @Sendable () throws -> T) rethrows -> T {
        let key = (path as NSString).standardizingPath
        let index = Int(UInt(bitPattern: key.hashValue) % UInt(stripes.count))
        return try stripes[index].withLock { try body() }
    }
}
