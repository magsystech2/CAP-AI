import CoreGraphics
import Foundation

/// Text, stickers, photos and captions that were clear of each other stay clear, whatever is edited.
extension Project {
    /// The size the video is shown at. Letters get a little narrower as they grow, so words measured at another size may break into other lines.
    public var picture: CGSize {
        let info = clips.first?.info, ratio = finish.shape.ratio ?? info.map { $0.width / max(1, $0.height) } ?? 9 / 16
        let short = template != nil ? 1080 : min(1080, info.map { min($0.width, $0.height) } ?? 1080)
        return ratio < 1 ? CGSize(width: short, height: short / ratio) : CGSize(width: short * ratio, height: short)
    }

    /// After an edit, what was added or changed makes room for what it covers now and didn't before. So does text that the captions reach now.
    /// One that runs into the next only because the cut got shorter ends when the next one starts. What someone moves by hand stays where they put it.
    public mutating func setApart(since old: Project) {
        let calm = old.look == look && old.edits == edits && old.take == take && old.finish.speed == finish.speed && old.finish.shape == finish.shape
        guard !overlays.isEmpty, !calm || old.overlays != overlays else { return }
        let was = Dictionary(old.overlays.map { ($0.id, $0) }) { first, _ in first }
        let edited = overlays.filter { was[$0.id] != $0 }.map(\.id)
        let put = Set(overlays.filter { one in was[one.id].map { $0.x != one.x || $0.y != one.y } ?? false }.map(\.id))
        // What was edited makes room first, then the newest.
        let movable = (edited + (calm ? [] : overlays.reversed().map(\.id).filter { !edited.contains($0) })).filter { !put.contains($0) }
        guard !movable.isEmpty else { return }
        // Someone who changes one by itself has chosen its time.
        let chosen = edited.count == 1 ? edited[0] : nil
        var then = Crowd(old), now = Crowd(self, like: calm ? then : nil)
        for id in movable {
            let before = then.covered(by: id).union(put)
            for other in now.covered(by: id).subtracting(before) where was[id] != nil && was[other] != nil && chosen != id && chosen != other && !then.together(id, other) {
                guard let own = now.span(id), let next = now.span(other) else { continue }
                let first = own.start <= next.start ? id : other, turn = abs(next.start - own.start)
                guard let at = overlays.firstIndex(where: { $0.id == first }), overlays[at].hold == nil, turn >= max(1, overlays[at].length / 2) else { continue }
                overlays[at].length = turn
                now.look(at: self)
            }
            guard !now.covered(by: id).subtracting(before).isEmpty, let at = overlays.firstIndex(where: { $0.id == id }) else { continue }
            let size = overlays[at].size, new = was[id] == nil
            var y = now.place(for: id, new: new)
            // New words are made smaller before they cover anything.
            while y == nil, new, overlays[at].kind == .text, overlays[at].size > size * 0.6 {
                overlays[at].size *= 0.9
                now = Crowd(self, like: now)
                y = now.place(for: id, new: new)
            }
            if let y { overlays[at].y = y } else { overlays[at].size = size }
            now.look(at: self)
        }
    }
}

/// Everything on the picture: when it shows, and how much room it takes.
private struct Crowd {
    /// The captions count as one more thing on the picture.
    private static let captions = UUID()
    private let plan: CutPlan, picture: CGSize, painter: CaptionPainter
    private var ones: [UUID: (overlay: Overlay, span: Span)] = [:]
    private var sizes: [UUID: CGSize] = [:]
    /// The captions with the most letters first, and the room of those that were measured.
    private let longest: [Int]
    private var lines: [Int: CGSize]

    /// Another one with the same cut and captions saves working them out again.
    init(_ project: Project, like other: Crowd? = nil) {
        plan = other?.plan ?? project.plan
        picture = project.picture
        painter = other?.painter ?? CaptionPainter(project, plan: plan, folder: .temporaryDirectory)
        let letters = other == nil ? painter.captions.map(\.text.count) : []
        longest = other?.longest ?? letters.indices.sorted { letters[$0] > letters[$1] }
        lines = other?.lines ?? [:]
        look(at: project)
    }

    /// Takes in new times and places. The room each one takes stays the same.
    mutating func look(at project: Project) {
        ones = [:]
        for overlay in project.overlays { if let span = project.shown(overlay, in: plan) { ones[overlay.id] = (overlay, span) } }
    }

    func span(_ id: UUID) -> Span? { ones[id]?.span }

    /// Whether two show at the same moment.
    func together(_ one: UUID, _ other: UUID) -> Bool {
        guard let one = span(one), let other = span(other) else { return false }
        return one.start < other.end - 0.001 && one.end > other.start + 0.001
    }

    private mutating func box(_ id: UUID) -> CGRect? {
        guard let overlay = ones[id]?.overlay else { return nil }
        let size = sizes[id] ?? painter.room(overlay, in: picture)
        sizes[id] = size
        return CGRect(x: overlay.x - size.width / 2, y: overlay.y - size.height / 2, width: size.width, height: size.height)
    }

    /// What shows while this one does, and where.
    private mutating func company(of id: UUID) -> [UUID: CGRect] {
        guard let own = span(id) else { return [:] }
        var out: [UUID: CGRect] = [:]
        for other in ones.keys where other != id && together(id, other) { out[other] = box(other) }
        out[Self.captions] = captions(during: own)
        return out
    }

    /// Where the captions stand between two moments, at their widest and tallest. The longest few are enough to know. Nil when there are none.
    private mutating func captions(during span: Span) -> CGRect? {
        let shown = longest.lazy.filter { [captions = painter.captions] in captions[$0].start < span.end - 0.001 && captions[$0].end > span.start + 0.001 }
        var room: CGSize?
        for index in shown.prefix(4) {
            let size = lines[index] ?? painter.room(painter.captions[index], in: picture)
            lines[index] = size
            room = CGSize(width: max(size.width, room?.width ?? 0), height: max(size.height, room?.height ?? 0))
        }
        return room.map { CGRect(x: 0.5 - $0.width / 2, y: painter.look.middle - $0.height / 2, width: $0.width, height: $0.height) }
    }

    mutating func covered(by id: UUID) -> Set<UUID> {
        guard let own = box(id) else { return [] }
        return Set(company(of: id).filter { $0.value.covers(own) }.keys)
    }

    /// The nearest height where it covers nothing. Something new goes below what is there while there is room, as the next line would.
    /// Where apps put their own words and buttons it only goes when there is nothing better. Nil when there is no room at all.
    mutating func place(for id: UUID, new: Bool) -> Double? {
        guard let own = box(id) else { return nil }
        let others = company(of: id).values.filter { $0.minX < own.maxX && $0.maxX > own.minX }
        let half = own.height / 2, gap = 0.008, up = new ? 1 : 0.001, out = new ? 40.0 : 4
        func cost(_ y: Double) -> Double {
            let outside = max(0, 0.11 - y + half) + max(0, y + half - 0.78), far = abs(y - own.midY)
            return far + outside * out + (y > own.midY ? 0 : up)
        }
        func isFree(_ y: Double) -> Bool {
            y >= half && y <= 1 - half && !others.contains { $0.minY < y + half - 0.001 && $0.maxY > y - half + 0.001 }
        }
        let spots: [Double] = others.flatMap { [$0.minY - gap - half, $0.maxY + gap + half] }
        return spots.filter(isFree).min { cost($0) < cost($1) }
    }
}

private extension CGRect {
    /// Shares some of the picture with another. Touching doesn't count.
    func covers(_ other: CGRect) -> Bool {
        width > 0 && other.width > 0 && minX < other.maxX - 0.002 && maxX > other.minX + 0.002 && minY < other.maxY - 0.002 && maxY > other.minY + 0.002
    }
}

private extension CaptionPainter {
    /// How much of the picture something takes, as shares of its width and height.
    func room(_ overlay: Overlay, in size: CGSize) -> CGSize {
        let bare = overlay.kind == .sticker || overlay.kind == .text && ![.dark, .light, .photo].contains(overlay.back)
        return tight(box(overlay, in: size), bare ? overlay.size : 0, in: size)
    }
    func room(_ caption: Caption, in size: CGSize) -> CGSize { tight(box(caption, in: size), look.style == .block ? 0 : look.share, in: size) }

    /// Bare words have a shadow round them that others may stand in, so most of it doesn't count. A box does.
    func tight(_ box: CGSize, _ bare: Double, in size: CGSize) -> CGSize {
        let air = bare * min(size.width, size.height) / 2
        return CGSize(width: max(0, box.width - air) / size.width, height: max(0, box.height - air) / size.height)
    }
}
