@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import KeelCore

@Test func batchNamesAreDistinctAndStayInsideTheExportFolder() {
    var source = project(.silent(12))
    source.title = "../../Test: cut 🏖"
    let first = BatchOutput(project: source, position: 1, split: .equal(3))
    let second = BatchOutput(project: source, position: 2, split: .equal(3))
    #expect(first.names.first == "01-Test-cut-Part-001.mp4")
    #expect(Set(first.names + second.names).count == 6)
    source.title = "///"
    #expect(BatchOutput(project: source, position: 3, split: .equal(1)).names == ["03-Cut-Part-001.mp4"])
}

@Test func batchIntervalsRestartForEachRecording() throws {
    func source(_ duration: Double) -> Project {
        var p = project(.silent(duration))
        p.clips[0].info.duration = duration
        p.clips[0].info.fps = 30
        return p
    }
    for length in [525.648, 695.269] {
        let thirds = BatchOutput(project: source(length), position: 1, split: .equal(3))
        try #require(thirds.ranges.count == 3)
        #expect(thirds.ranges.first?.lowerBound == 0)
        #expect(thirds.ranges.last?.upperBound == length)
        for part in thirds.ranges {
            #expect(abs(part.upperBound - part.lowerBound - length / 3) < 0.001)
        }
    }
    let a = BatchOutput(project: source(526), position: 1, split: .interval(180))
    let b = BatchOutput(project: source(695), position: 2, split: .interval(180))
    #expect(a.ranges == [0.0..<180, 180..<360, 360..<526])
    #expect(b.ranges == [0.0..<180, 180..<360, 360..<540, 540..<695])
    #expect(BatchOutput(project: a.project, position: 1, split: .interval(1)).names.isEmpty)
}

@Test func sixFilesSurviveAFailedSecondSourceAndRetry() async throws {
    let folder = try workspace()
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = try await silentProject(folder)
    let a = BatchOutput(project: first, position: 1, split: .equal(3))
    let green = try await a.render(folder: folder, painter: CaptionPainter(), shortSide: 240) { _ in }
    defer { if let url = green.first { ProjectStore.removeExport(url) } }
    let secondFolder = try workspace()
    defer { try? FileManager.default.removeItem(at: secondFolder) }
    let other = secondFolder.appending(path: "other.mp4")
    try await film(other, red: 190, green: 50, blue: 50, seconds: 3)
    let info = try await Media.info(AVURLAsset(url: other))
    var second = Project(title: first.title, clip: Clip(file: "other.mp4", info: info),
                         take: .silent(info.duration), hasTranscript: false, hearsFillers: false)
    second.look.style = .off
    let b = BatchOutput(project: second, position: 2, split: .equal(3))
    do {
        let unexpected = try await b.render(folder: folder, painter: CaptionPainter(), shortSide: 240) { _ in }
        if let url = unexpected.first { ProjectStore.removeExport(url) }
        Issue.record("Missing source should fail")
    } catch {
        #expect(green.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
    let red = try await b.render(folder: secondFolder, painter: CaptionPainter(), shortSide: 240) { _ in }
    defer { if let url = red.first { ProjectStore.removeExport(url) } }
    #expect(Set((green + red).map(\.lastPathComponent)).count == 6)
    for (urls, job) in [(green, a), (red, b)] {
        try #require(urls.count == 3)
        for (i, url) in urls.enumerated() {
            let asset = AVURLAsset(url: url)
            let length = try await asset.load(.duration).seconds
            let range = job.ranges[i]
            #expect(abs(length - (range.upperBound - range.lowerBound)) < 0.1)
            let rgb = try await color(asset, at: 0.4)
            #expect((rgb[1] > rgb[0]) == (job.project.id == first.id))
        }
    }
}
