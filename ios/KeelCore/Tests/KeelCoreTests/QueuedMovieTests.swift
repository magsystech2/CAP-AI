import XCTest
import KeelCore

final class QueuedMovieTests: XCTestCase {
    func testRetryAfterConsumedAttemptAndCleanup() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Café.MOV")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: input)
        let saved: URL
        do {
            let job = QueuedMovie(owningTemporaryCopy: input)
            let first = try job.makeAttempt()
            try files.removeItem(at: first)
            saved = try job.makeAttempt()
            XCTAssertNotEqual(first, saved)
            XCTAssertEqual(saved.pathExtension, "MOV")
        }
        XCTAssertFalse(files.fileExists(atPath: input.path))
        XCTAssertEqual(try Data(contentsOf: saved), bytes)
    }

    func testAbandonBeforeStarting() throws {
        let input = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: input)
        _ = QueuedMovie(owningTemporaryCopy: input)
        XCTAssertFalse(FileManager.default.fileExists(atPath: input.path))
    }
}
