import AVFoundation
import Foundation

/// A file that takes up a little room until it is needed, so the newest edits can still be saved when a device is full.
public struct StorageReserve: Sendable {
    let file: URL
    let size: Int
    public init(_ file: URL, size: Int = 8 << 20) { self.file = file; self.size = size }

    /// Takes the room. Nothing happens when it is taken already, or when it would be missed.
    public func hold() {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let home = file.deletingLastPathComponent()
        let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? 0
        guard free > size * 16 else { return }
        do {
            // Not zeros, which a file system may keep without setting any room aside.
            try Data(repeating: 0x4C, count: size).write(to: file, options: .atomic)
            var file = file, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
        } catch { try? FileManager.default.removeItem(at: file) }
    }

    /// Gives the room up. False when there was none.
    public func release() -> Bool { (try? FileManager.default.removeItem(at: file)) != nil }
}

extension Error {
    /// Whether this happened because the device has no room left, also when another error is wrapped around it.
    public var isOutOfSpace: Bool {
        let error = self as NSError
        switch error.domain {
        case NSCocoaErrorDomain where error.code == CocoaError.fileWriteOutOfSpace.rawValue: return true
        case NSPOSIXErrorDomain where error.code == Int(ENOSPC): return true
        case AVFoundationErrorDomain where error.code == AVError.diskFull.rawValue: return true
        default: return error.underlyingErrors.contains(where: \.isOutOfSpace)
        }
    }
}
