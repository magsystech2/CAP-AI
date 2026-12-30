import CoreGraphics
import CoreImage
import Foundation
import simd

/// How near each part of a photo is. A camera that moves sees near things shift more than far
/// ones, and that is what makes a flat photo look 3D. From TrendFrame.
///
/// Many photos carry their own depth: Portrait photos, and most photos of people and pets from
/// newer iPhones. For all others it is worked out from what stands in the picture: the subject is
/// as near as the ground it stands on, and the ground gets nearer toward the bottom.
struct Relief: Equatable, Sendable {
    /// The grid the maps are made of. Its cells are square in a 9:16 picture.
    static let columns = 72, rows = 128

    /// How near each place is, row by row from the top: 0 is as far as the photo goes, 1 the
    /// nearest. `back` is the background, also where the subject hides it, `front` the subject.
    private(set) var back: [Float]
    private(set) var front: [Float]
    /// How near the subject is. It holds still, and everything else moves around it.
    private(set) var pivot: Float

    /// - Parameters:
    ///   - parts: which subject each cell belongs to, from 1; 0 is the background.
    ///   - near: how near each cell is, from the photo's own depth.
    init(parts: [UInt8], near: [Float]?) {
        let subjects = Subject.all(in: parts)
        let main = subjects.max { $0.weight < $1.weight }
        if let near {
            // The outline of the depth is less exact than the subject's own, so a little more is left out.
            let hidden = Self.grown(parts.map { $0 > 0 }, by: 2), inside = Self.grown(parts.map { $0 == 0 }, by: 1).map { !$0 }
            back = Self.softened(Self.filled(near, holes: hidden), subjects.isEmpty ? 2.6 : 2)
            front = subjects.isEmpty ? back : Self.softened(Self.spread(near, from: inside.contains(true) ? inside : parts.map { $0 > 0 }), 1.2)
            let own = near.indices.filter { cell in main.map { parts[cell] == $0.label } ?? Self.isMiddle(cell) }.map { near[$0] }.sorted()
            pivot = own.isEmpty ? 0.5 : own[own.count / 2]
            return
        }
        // Eye level: far things meet there. A standing subject's own eyes are near it.
        let stands = main.map { $0.bottom < 0.96 } ?? false
        let level: Float = main.map { stands ? min(max($0.top + 0.12 * ($0.bottom - $0.top), 0.34), $0.bottom - 0.1) : 0.5 } ?? 0.5
        // Without feet in the picture there may be no ground to see, just a wall.
        let slope: Float = main == nil || stands ? 1 : 0.45
        func ground(_ y: Float) -> Float {
            // Straight down to the nearest edge, with a soft start.
            let past = (y - level) / (1 - level), soft: Float = 0.07
            return past <= -soft ? 0 : past < soft ? (past + soft) * (past + soft) / (4 * soft) : past
        }
        back = (0..<Self.rows).flatMap { row in [Float](repeating: slope * ground((Float(row) + 0.5) / Float(Self.rows)), count: Self.columns) }
        // As near as the ground at its feet. What hangs in the air is somewhere in between.
        func nearness(_ subject: Subject) -> Float { subject.bottom >= 0.96 ? 1 : subject.bottom < level + 0.04 ? 0.45 : max(0.12, ground(subject.bottom)) }
        let known = Dictionary(uniqueKeysWithValues: subjects.map { ($0.label, nearness($0)) })
        // Nobody is flat: the middle is nearer than the outline, the more the larger someone is in the picture.
        let inside = Self.spread(parts.map { _ in 0 }, from: parts.map { $0 == 0 }, adding: 1), most = max(1, inside.max() ?? 1)
        let roundness = min(0.18, 0.5 * most / Float(Self.columns))
        let body = inside.map { let rim = 1 - $0 / most; return roundness * ((1 - rim * rim).squareRoot() - 0.6) }
        front = subjects.isEmpty ? back : Self.softened(Self.spread(parts.indices.map { (known[parts[$0]] ?? 0) + body[$0] }, from: parts.map { $0 > 0 }), 1.4)
        pivot = main.map(nearness) ?? 0.4
    }

    /// The middle of the picture, which stands in for the subject when none is found.
    private static func isMiddle(_ cell: Int) -> Bool {
        abs(Double(cell % columns) / Double(columns) - 0.5) < 0.16 && abs(Double(cell / columns) / Double(rows) - 0.5) < 0.12
    }

    // MARK: The camera

    /// Where the camera went: shares of the photo's width and height, and how much closer it came.
    struct Camera: Equatable, Sendable {
        var x = 0.0, y = 0.0, push = 0.0
        /// The point it closes in on, in shares of the photo.
        var toward = CGPoint(x: 0.5, y: 0.5)
    }

    /// For every cell of the picture this camera sees, how far away in the photo its content is.
    typealias Bend = [SIMD2<Float>]

    /// `front` for the subject, otherwise the background.
    func bend(front isFront: Bool, _ camera: Camera) -> Bend {
        let near = isFront ? front : back
        let slide = SIMD2(Float(camera.x), Float(camera.y)), push = Float(camera.push)
        let toward = SIMD2(Float(camera.toward.x), Float(camera.toward.y))
        var shifts = [SIMD2<Float>](repeating: .zero, count: near.count)
        near.withUnsafeBufferPointer { near in
            for row in 0..<Self.rows {
                for column in 0..<Self.columns {
                    let here = SIMD2((Float(column) + 0.5) / Float(Self.columns), (Float(row) + 0.5) / Float(Self.rows))
                    // What is seen here moved by its own nearness, so its place is found step by step.
                    var from = here
                    for _ in 0..<7 {
                        let more = Self.value(near, at: from) - pivot
                        let next = (here - more * (slide - toward * push)) / (1 + more * push), step = next - from
                        from = next
                        if abs(step.x) + abs(step.y) < 0.00002 { break }
                    }
                    shifts[row * Self.columns + column] = from - here
                }
            }
        }
        return shifts
    }

    /// The least zoom about the middle that keeps the photo's edges out of the frame while the camera goes up to this far.
    func cover(x: Double, y: Double = 0, push: Double = 0) -> Double {
        let sides = (0..<Self.rows).flatMap { [back[$0 * Self.columns], back[($0 + 1) * Self.columns - 1]] }, ends = back.prefix(Self.columns) + back.suffix(Self.columns)
        func most(_ values: some Sequence<Float>) -> Double { Double(values.map { abs($0 - pivot) }.max() ?? 0) }
        return 1 / max(0.5, 1 - max(2 * most(sides) * x, 2 * most(ends) * y) - 1.4 * max(most(sides), most(ends)) * push)
    }

    static func value(_ map: UnsafeBufferPointer<Float>, at place: SIMD2<Float>) -> Float {
        let x = min(max(place.x * Float(columns) - 0.5, 0), Float(columns - 1)), y = min(max(place.y * Float(rows) - 0.5, 0), Float(rows - 1))
        let left = min(Int(x), columns - 2), top = min(Int(y), rows - 2), across = x - Float(left), down = y - Float(top), at = top * columns + left
        let upper = map[at] + (map[at + 1] - map[at]) * across, lower = map[at + columns] + (map[at + columns + 1] - map[at + columns]) * across
        return upper + (lower - upper) * down
    }

    // MARK: Maps

    /// One person, pet or thing in front.
    private struct Subject {
        var label: UInt8, top: Float = 1, bottom: Float = 0, cells = 0, middle = 0.0
        /// Large, and near the middle of the picture.
        var weight: Double { Double(cells) * middle }

        static func all(in parts: [UInt8]) -> [Subject] {
            var found: [UInt8: Subject] = [:]
            for (cell, label) in parts.enumerated() where label > 0 {
                var one = found[label] ?? Subject(label: label)
                let y = Float(cell / Relief.columns), x = Double(cell % Relief.columns) / Double(Relief.columns)
                one.top = min(one.top, y / Float(Relief.rows)); one.bottom = max(one.bottom, (y + 1) / Float(Relief.rows))
                one.cells += 1; one.middle += (1.2 - abs(x - 0.5) - one.middle) / Double(one.cells)
                found[label] = one
            }
            return found.values.sorted { $0.label < $1.label }
        }
    }

    /// Cells next to a marked one are marked too, `by` times.
    private static func grown(_ marks: [Bool], by: Int) -> [Bool] {
        var out = marks
        for _ in 0..<by {
            let before = out
            for cell in before.indices where !before[cell] {
                let x = cell % columns, y = cell / columns
                out[cell] = (x > 0 && before[cell - 1]) || (x < columns - 1 && before[cell + 1]) || (y > 0 && before[cell - columns]) || (y < rows - 1 && before[cell + columns])
            }
        }
        return out
    }

    /// The background goes on behind the subject: from both sides, or from above and below where it spans the whole width.
    private static func filled(_ map: [Float], holes: [Bool]) -> [Float] {
        var out = map, empty: [Int] = []
        for y in 0..<rows {
            let row = y * columns
            guard let first = (0..<columns).first(where: { !holes[row + $0] }) else { empty.append(y); continue }
            var x = 0, left = map[row + first]
            while x < columns {
                if !holes[row + x] { left = map[row + x]; x += 1; continue }
                let end = (x..<columns).first { !holes[row + $0] } ?? columns
                let right = end < columns ? map[row + end] : left
                for hole in x..<end { out[row + hole] = left + (right - left) * Float(hole - x + 1) / Float(end - x + 1) }
                x = end
            }
        }
        guard empty.count < rows else { return [Float](repeating: 0, count: map.count) }
        let whole = Set(0..<rows).subtracting(empty)
        for y in empty {
            guard let from = whole.min(by: { abs($0 - y) < abs($1 - y) }) else { continue }
            for x in 0..<columns { out[y * columns + x] = out[from * columns + x] }
        }
        return out
    }

    /// The marked cells' values, carried on over all others from the nearest one, `adding` this much with every step.
    private static func spread(_ map: [Float], from marks: [Bool], adding: Float = 0) -> [Float] {
        var out = map, known = marks, edge = marks.indices.filter { marks[$0] }
        while !edge.isEmpty {
            var next: [Int] = []
            for cell in edge {
                let x = cell % columns, y = cell / columns
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where (0..<columns).contains(x + dx) && (0..<rows).contains(y + dy) {
                    let other = (y + dy) * columns + x + dx
                    if !known[other] { known[other] = true; out[other] = out[cell] + adding; next.append(other) }
                }
            }
            edge = next
        }
        return out
    }

    /// A blur of `sigma` cells. Without sharp steps no line in the photo breaks or bends when it moves.
    private static func softened(_ map: [Float], _ sigma: Double) -> [Float] {
        let reach = Int((sigma * 2.6).rounded(.up)), raw = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, sum = raw.reduce(0, +)
        let share = raw.map { Float($0 / sum) }
        var across = map, out = map
        for y in 0..<rows { for x in 0..<columns {
            var total: Float = 0
            for k in -reach...reach { total += share[k + reach] * map[y * columns + min(max(x + k, 0), columns - 1)] }
            across[y * columns + x] = total
        } }
        for y in 0..<rows { for x in 0..<columns {
            var total: Float = 0
            for k in -reach...reach { total += share[k + reach] * across[min(max(y + k, 0), rows - 1) * columns + x] }
            out[y * columns + x] = total
        } }
        return out
    }
}

/// The depth a photo carries: 0 = the background, 1 = what's closest. Upright, row by row from the top.
public struct PhotoDepth: Equatable, Sendable {
    let width: Int
    let height: Int
    private(set) var values: [Float]

    /// Nothing a camera can measure is closer than 10 cm (1 / meters).
    private static let closest: Float = 10
    /// The least difference between near and far that counts as depth (1 / meters),
    /// about the one between 3 and 5 meters.
    private static let leastSpan: Float = 0.15

    /// `raw` holds one value per pixel: nearness (1 / meters), or meters. Nil for a photo with hardly any depth.
    init?(raw: [Float], width: Int, height: Int, inMeters: Bool) {
        guard width > 8, height > 8, raw.count == width * height else { return nil }
        self.width = width
        self.height = height
        values = raw.map { value in
            let near = inMeters ? (value > 0 ? 1 / value : .nan) : value
            return near.isFinite && near < Self.closest ? near : .nan
        }
        fillHoles()
        guard stretch() else { return nil }
    }

    /// Small enough to travel inside the film the photo becomes: its size, then a byte for each place.
    var packed: Data {
        let step = max(1, (max(width, height) + 159) / 160), across = width / step, down = height / step
        var out = Data([UInt8(across), UInt8(down)])
        for y in 0..<down { for x in 0..<across {
            var sum: Float = 0
            for row in y * step..<(y + 1) * step { for column in x * step..<(x + 1) * step { sum += values[row * width + column] } }
            out.append(UInt8((sum / Float(step * step) * 255).rounded()))
        } }
        return out
    }
    /// As a gray picture of `size`, black where it is far away.
    static func picture(_ packed: Data, size: CGSize) -> CIImage? {
        let bytes = [UInt8](packed)
        guard bytes.count > 2, bytes[0] > 3, bytes[1] > 3, bytes.count == 2 + Int(bytes[0]) * Int(bytes[1]) else { return nil }
        let across = Int(bytes[0]), down = Int(bytes[1])
        return CIImage(bitmapData: Data(bytes.dropFirst(2)), bytesPerRow: across, size: CGSize(width: across, height: down), format: .R8, colorSpace: nil).clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: size.width / Double(across), y: size.height / Double(down))).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// The depth in a photo file. Nil when it has none, or none that fits the picture.
    public static func read(_ url: URL) -> PhotoDepth? {
        guard let depth = CIImage(contentsOf: url, options: [.auxiliaryDisparity: true, .applyOrientationProperty: true]),
              let photo = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), photo.extent.height > 0, depth.extent.height > 0,
              abs(depth.extent.width / depth.extent.height / (photo.extent.width / photo.extent.height) - 1) < 0.03
        else { return nil }
        // Some photos (LiDAR) store meters, and Core Image hands those over as they are.
        let inMeters = [kCVPixelFormatType_DepthFloat16, kCVPixelFormatType_DepthFloat32].contains(depth.depthData?.depthDataType ?? 0)
        let area = depth.extent.integral, width = Int(area.width), height = Int(area.height)
        var raw = [Float](repeating: 0, count: width * height)
        CIContext(options: [.cacheIntermediates: false]).render(depth, toBitmap: &raw, rowBytes: width * 4, bounds: area, format: .Rf, colorSpace: nil)
        return PhotoDepth(raw: raw, width: width, height: height, inMeters: inMeters)
    }

    /// Depth cameras leave holes, mostly beside something close, where one of their eyes
    /// can't see the background. So a hole gets the farther one of its two neighbors.
    private mutating func fillHoles() {
        var empty: [Int] = []
        for y in 0..<height {
            let row = y * width
            guard let first = (0..<width).first(where: { !values[row + $0].isNaN }) else {
                empty.append(y)
                continue
            }
            var left = values[row + first], x = 0
            while x < width {
                if !values[row + x].isNaN { left = values[row + x]; x += 1; continue }
                let end = (x..<width).first { !values[row + $0].isNaN } ?? width
                let fill = end < width ? min(left, values[row + end]) : left
                for hole in x..<end { values[row + hole] = fill }
                x = end
            }
        }
        guard empty.count < height else {
            values = Array(repeating: 0, count: values.count)
            return
        }
        let full = Set(0..<height).subtracting(empty)
        for y in empty {
            guard let from = full.min(by: { abs($0 - y) < abs($1 - y) }) else { continue }
            for x in 0..<width { values[y * width + x] = values[from * width + x] }
        }
    }

    /// Spreads the depth over 0...1. The closest and farthest 2% don't count, so one odd
    /// spot, or a finger in the corner, can't press everything else flat. The curve pulls
    /// the layers of the background apart, which are close together in nearness.
    private mutating func stretch() -> Bool {
        var sample: [Float] = []
        for y in stride(from: height / 32, to: height - height / 32, by: 3) {
            for x in stride(from: width / 32, to: width - width / 32, by: 3) { sample.append(values[y * width + x]) }
        }
        guard !sample.isEmpty else { return false }
        sample.sort()
        let low = sample[sample.count / 50], high = sample[sample.count - 1 - sample.count / 50], span = high - low
        guard span >= Self.leastSpan else { return false }
        values = values.map { pow(min(max(($0 - low) / span, 0), 1), 0.7) }
        return true
    }
}
