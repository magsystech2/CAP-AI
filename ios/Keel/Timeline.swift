import AVFoundation
import KeelCore
import SwiftUI

/// The cut as a strip of film. On an iPhone the white line stays put and the film slides under it.
/// On a Mac the film stays put and the line moves, until the film is wider than the window. Pinch to see more or less.
struct Timeline: View {
    let model: EditorModel
    @Binding var scale: Double // points per second
    let openOverlay: (UUID) -> Void
    let openSound: () -> Void
    /// Taller film with a lane each for sound and text, for editing by hand.
    var tall = false
    /// Taller film alone, before there is any sound or text.
    var roomy = false
    var addText: () -> Void = {}
    /// How tall the film is on a Mac, where a bigger window has room for more.
    var macFilm = 64.0
    /// Changes when the whole video should come back into view.
    var fit = 0
    private var film: Double { onMac ? macFilm : tall || roomy ? 76 : 56 }
    /// A lane each for sound and text. On a Mac the row that adds them comes last and keeps its place on the page.
    private var lanes: Int { onMac ? (model.project.sounds.isEmpty ? 0 : 1) + (model.project.overlays.isEmpty ? 0 : 1) : 2 }
    private var step: Double { tall ? (lanes == 2 && onMac ? 34 : 42) : 28 }
    @State private var scaleBefore: Double?
    @State private var dragFrom: Double?
    /// Where the film starts while it is dragged over, so it doesn't slide away under the pointer.
    @State private var held: Double?
    /// The scale that showed the whole video, until the person zooms.
    @State private var whole: Double?

    @State private var peaks: [String: [Float]] = [:]

    private func left(_ width: Double) -> Double {
        guard onMac else { return width / 2 - model.time * scale }
        if let held { return held }
        let edge = 12.0, long = model.length * scale
        // A film that fits stays where it is, so it isn't drawn again while the line moves over it.
        guard long > width - edge * 2 else { return edge }
        return min(edge, max(width / 2 - model.time * scale, width - edge - long))
    }

    private struct Playhead: View {
        let model: EditorModel
        let left, scale, height: Double
        var body: some View {
            Capsule().fill(onMac ? Color.brass : Color.ink).frame(width: 3, height: height).overlay { Capsule().stroke(Color.paper, lineWidth: 1) }
                .position(x: left + model.time * scale, y: 0).allowsHitTesting(false)
        }
    }

    private func show(_ width: Double, atMost most: Double) {
        scale = min(most, max(8, (width - 24) / max(0.1, model.length)))
        whole = scale
    }

    private struct Shot: Identifiable { var id: Int; var clip: Int; var start: Double; var length: Double; var span: Span; var gap: Span? }

    private var shots: [Shot] {
        let plan = model.playing
        var at = 0.0
        return plan.pieces.enumerated().map { index, piece in
            defer { at += piece.span.length / plan.speed }
            let next = index + 1 < plan.pieces.count ? plan.pieces[index + 1] : nil
            let gap = next.flatMap { $0.clip == piece.clip && $0.span.start - piece.span.end > 0.05 ? Span(piece.span.end, $0.span.start) : nil }
            return Shot(id: index, clip: piece.clip, start: at, length: piece.span.length / plan.speed, span: piece.span, gap: gap)
        }
    }

    /// Where the piece that Remove takes lies in the cut, with the breath round its words. While the video plays, nothing is about to go.
    private func goes(_ shots: [Shot]) -> Span? {
        guard !model.isPlaying, model.placed == nil, let scene = model.removableScene, let line = model.lines.first(where: { $0.id == scene.id }) else { return nil }
        let words = line.words.filter { model.kept.contains($0.id) }, plan = model.playing, breath = 0.2
        guard let first = words.first, let last = words.last else { return nil }
        var (from, to) = (plan.output(at: first.start), plan.output(at: last.end - 0.01))
        // The piece's own edge, unless another scene follows in the same piece.
        if let shot = shots.first(where: { from >= $0.start - 0.001 && from < $0.start + $0.length }), (from - shot.start) * plan.speed < breath { from = shot.start }
        if let shot = shots.first(where: { to >= $0.start && to < $0.start + $0.length + 0.001 }), (shot.start + shot.length - to) * plan.speed < breath { to = shot.start + shot.length }
        return to > from ? Span(from, to) : nil
    }

    var body: some View {
        if onMac {
            VStack(spacing: 4) {
                ruler
                track
            }
        } else {
            track
        }
    }

    /// Only draw the visible time marks.
    private var ruler: some View {
        let duration = model.length
        let spacing = [1.0, 2, 5, 10, 15].first { $0 * scale >= 72 } ?? 15
        return GeometryReader { box in
            let origin = left(box.size.width)
            Canvas { context, size in
                let first = max(0, Int(floor(-origin / (scale * spacing))))
                let count = Int(ceil(size.width / (spacing * scale))) + 2
                for index in first..<(first + count) {
                    let at = Double(index) * spacing
                    if at > duration { break }
                    let x = origin + at * scale
                    var label = context.resolve(Text(clock(at)).font(.caption.monospacedDigit()))
                    label.shading = .color(Color.muted)
                    context.draw(label, at: CGPoint(x: x, y: 9))
                    for tick in 0..<4 where at + Double(tick) * spacing / 4 <= duration {
                        let mark = x + Double(tick) * spacing * scale / 4
                        let height: CGFloat = tick == 0 ? 7 : 3
                        context.fill(Path(CGRect(x: mark, y: size.height - height, width: 1, height: height)), with: .color(.muted))
                    }
                }
            }
            .contentShape(.rect)
            .gesture(scrub(box.size.width))
        }
        .frame(height: 24).clipped().dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
    }

    private var track: some View {
        let shots = shots, rows = tall ? (onMac ? lanes + 1 : 2) : (model.project.overlays.isEmpty ? 0 : 1) + (model.project.sounds.contains { $0.kind != .music } ? 1 : 0)
        let down = tall && model.showsCut ? step * Double(lanes) : 0
        return GeometryReader { box in
            let left = left(box.size.width)
            ZStack(alignment: .topLeading) {
                strip(shots, left: left).frame(height: film)
                if let part = goes(shots) {
                    // Two lines, so it shows on dark and on light pictures.
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 4.5).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brass, lineWidth: 3) }
                        .frame(width: max(8, part.length * scale - 2), height: film).offset(x: left + part.start * scale).allowsHitTesting(false).accessibilityHidden(true)
                }
                if model.showsCut {
                    let cuts = shots.filter { shot in
                        let x = left + (shot.start + shot.length) * scale
                        return shot.gap != nil && x > -30 && x < box.size.width + 30
                    }
                    ForEach(cuts) { shot in cut(shot.gap!).position(x: left + (shot.start + shot.length) * scale, y: film / 2) }
                    if rows > 0 { lane(left: left, width: box.size.width).offset(y: film + (tall ? 10 : 4)) }
                }
                if onMac, tall { HStack(spacing: 10) { add("Add text", addText); add("Add sound", openSound) }.offset(x: 12, y: film + 10 + step * Double(lanes)) }
                Playhead(model: model, left: left, scale: scale, height: film + 8 + down).offset(y: film / 2 + down / 2)
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            .contentShape(.rect)
            .clipped()
            .gesture(scrub(box.size.width), isEnabled: onMac)
            // Before the marks and bars on the film: a finger that starts on one moves the film, and only a tap presses it.
            .highPriorityGesture(DragGesture().onChanged { drag in
                if dragFrom == nil { dragFrom = model.time + drag.translation.width / scale; model.pause(); model.scrubbing = true }
                model.seek((dragFrom ?? 0) - drag.translation.width / scale)
            }.onEnded { _ in dragFrom = nil; model.scrubbing = false }, isEnabled: !onMac)
            .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                if scaleBefore == nil { scaleBefore = scale }
                scale = min(240, max(8, (scaleBefore ?? 44) * pinch.magnification))
            }.onEnded { _ in scaleBefore = nil })
            .gesture(ScrollPan { move, began in
                if began || dragFrom == nil { dragFrom = model.time; model.pause(); model.scrubbing = true }
                model.seek((dragFrom ?? 0) - move / scale)
            } ended: { dragFrom = nil; model.scrubbing = false })
            // A project opens with the whole video in view, and keeps it there when the film gets more or less room.
            .onChange(of: onMac && model.length > 0 && box.size.width > 100 ? box.size.width : 0, initial: true) { _, width in
                guard width > 0, whole == nil || abs(scale - whole!) < 0.01 else { return }
                show(width, atMost: 120)
            }
            .onChange(of: fit) { show(box.size.width, atMost: 240) }
        }
        .frame(height: film + 2 + (model.showsCut || tall ? step * Double(rows) + (tall ? 10 : 0) : 0))
        .dynamicTypeSize(...(tall ? DynamicTypeSize.accessibility1 : .xLarge)) // the lanes keep their height
        .task(id: model.project.clips.map(\.file)) {
            for clip in model.project.clips where peaks[clip.file] == nil {
                guard !Task.isCancelled else { return }
                let data = await Media.waveform(url: model.file(clip.file), duration: clip.info.duration)
                guard !Task.isCancelled else { return }
                peaks[clip.file] = data
            }
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { model.time }, set: { model.seek($0) }), in: 0...max(0.1, model.length)) { Text("Position") }
                .accessibilityValue(model.place)
                .accessibilityAction(named: "Next piece") { model.jump(1); Spoken.say(model.place) }
                .accessibilityAction(named: "Previous piece") { model.jump(-1); Spoken.say(model.place) }
                .accessibilityActions { Button("Add text", action: addText); Button("Add sound", action: openSound) }
        }
    }

    /// A click or a drag moves the line to the pointer.
    private func scrub(_ width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { drag in
            if held == nil { held = left(width); model.pause(); model.scrubbing = true }
            model.seek((drag.location.x - (held ?? 0)) / scale)
        }.onEnded { _ in held = nil; model.scrubbing = false }
    }

    private func strip(_ shots: [Shot], left: Double) -> some View {
        let thumbs = model.thumbs, times = thumbs.map(\.time), speed = model.playing.speed
        let tile = min(100, max(30, film * model.frame.width / max(1, model.frame.height)))
        let clips = model.project.clips, waveforms = peaks
        return Canvas { context, size in
            for shot in shots {
                let x = left + shot.start * scale, width = max(2, shot.length * scale - 2)
                guard x < size.width, x + width > 0 else { continue }
                var inside = context
                inside.clip(to: Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: min(8, width / 3)))
                inside.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(.hairline))
                guard clips.indices.contains(shot.clip) else { continue }
                let clip = clips[shot.clip]
                for index in max(0, Int(-x / tile))..<max(1, Int((width / tile).rounded(.up))) {
                    let at = x + Double(index) * tile
                    guard at < size.width else { break }
                    let moment = shot.span.start + min(shot.length, (Double(index) + 0.5) * tile / scale) * speed
                    guard let nearest = Filmstrip.nearest(times, to: moment, from: clip.start, length: clip.info.duration) else { break }
                    let image = inside.resolve(thumbs[nearest].image), fit = max(tile / image.size.width, size.height / image.size.height)
                    var cell = inside
                    cell.clip(to: Path(CGRect(x: at, y: 0, width: tile, height: size.height)))
                    cell.draw(image, in: CGRect(x: at + (tile - image.size.width * fit) / 2, y: (size.height - image.size.height * fit) / 2,
                                                width: image.size.width * fit, height: image.size.height * fit))
                }
                guard let data = waveforms[clip.file], !data.isEmpty else { continue }
                let low = max(0, x), high = min(size.width, x + width)
                inside.fill(Path(CGRect(x: low, y: film - 20, width: high - low, height: 20)), with: .color(.black.opacity(0.65)))
                var trace = Path()
                for at in stride(from: low, to: high, by: 2.0) {
                    let source = shot.span.start - clip.start + (at - x) * speed / scale
                    let sample = Int(source * 20)
                    guard data.indices.contains(sample) else { continue }
                    let level = 0.5 + 8 * Double(data[sample])
                    trace.move(to: CGPoint(x: at, y: film - 10 - level))
                    trace.addLine(to: CGPoint(x: at, y: film - 10 + level))
                }
                inside.stroke(trace, with: .color(Color.onFilm), lineWidth: 1.3)
            }
        }
    }

    private func cut(_ gap: Span) -> some View {
        Button { model.restore(gap) } label: {
            Text(String(format: "%.1f", gap.length)).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.onIvory)
                .padding(.horizontal, 6).padding(.vertical, 3).background(Color.brass, in: .capsule)
                .overlay { Capsule().stroke(Color.paper, lineWidth: 1.5) }.ownFace()
                .frame(minWidth: onMac ? nil : 36, minHeight: onMac ? 24 : film).contentShape(.rect)
        }
        .quietButton()
    }

    private func lane(left: Double, width: Double) -> some View {
        let texts = tall && (!onMac || lanes == 2) ? step : 0, sounds = tall ? 0 : model.project.overlays.isEmpty ? 0 : step
        return ZStack(alignment: .topLeading) {
            // What adds something stays in sight when the film has moved on.
            if tall {
                ForEach(model.project.sounds.filter { $0.kind == .music }) { sound in tag(sound.title, "music.note", at: 0, length: model.length, left: left, action: openSound) }
                if !onMac, model.project.sounds.isEmpty { add("Add sound", openSound).offset(x: max(0, left)) }
                if !onMac, model.project.overlays.isEmpty { add("Add text", addText).offset(x: max(0, left), y: step) }
            }
            ForEach(model.project.sounds.filter { $0.kind != .music }) { sound in
                tag(sound.title, "waveform", at: model.plan.output(at: sound.start), length: 0.8, left: left, action: openSound).offset(y: sounds)
            }
            // The longest lies at the back, so one for the whole video leaves the others in reach.
            ForEach(spans, id: \.overlay.id) { overlay, span in
                tag(overlay.kind == .photo ? "Photo" : overlay.text, nil, at: span.start, length: span.length, left: left) { openOverlay(overlay.id) }.offset(y: texts)
            }
        }
        .frame(width: width, height: step * 3, alignment: .topLeading)
    }

    /// Where text, stickers and photos show, none of them past the end of the cut.
    private var spans: [(overlay: Overlay, span: Span)] {
        let plan = model.plan
        return model.project.overlays.compactMap { overlay in
            model.project.shown(overlay, in: plan).map { (overlay, Span($0.start, max($0.start, min($0.end, plan.length)))) }
        }
        .sorted { $0.span.length > $1.span.length }
    }

    private func add(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: "plus").font(.subheadline.weight(.medium)).foregroundStyle(Color.ink).padding(.horizontal, 14)
                .frame(height: step > 40 ? 36 : 30).background(Color.frost, in: .capsule)
                .overlay { Capsule().strokeBorder(Color.hairline) }.ownFace()
                .fixedSize().contentShape(.rect)
        }
        .quietButton()
    }

    private func tag(_ text: String, _ symbol: String?, at time: Double, length: Double, left: Double, action: @escaping () -> Void) -> some View {
        let wide = max(44, length * scale)
        return Button(action: action) {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol) }
                Text(text).lineLimit(1)
            }
            .font(.caption2).foregroundStyle(Color.ink).padding(.horizontal, 7)
            .frame(width: wide, height: step - 6, alignment: .leading)
            .background(Color.brassSoft, in: .capsule).overlay { Capsule().stroke(Color.brass.opacity(0.4)) }.ownFace()
            .contentShape(.rect)
        }
        .quietButton()
        // A short one at the end finishes with the film instead of sticking out past it.
        .offset(x: left + max(0, min(time * scale, model.length * scale - wide)))
    }
}

struct FullPreview: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            PlayerLayer(player: model.player).ignoresSafeArea().contentShape(.rect).onTapGesture { model.toggle() }
                .accessibilityElement().accessibilityLabel("Video preview").accessibilityAddTraits(.isButton).accessibilityAction { model.toggle() }
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(CircleIcon()).accessibilityLabel("Close").foregroundStyle(.white).padding(16)
        }
        .background { if onMac { PageKeys(keys: model.playKeys + [KeyPress(key: KeyPress.escape) { dismiss() }]).accessibilityHidden(true) } }
        .environment(\.colorScheme, .dark).preferredColorScheme(.dark)
    }
}

/// A video that can't be saved until its cuts have been looked at.
struct ReviewRow: View {
    let project: Project
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Text(project.title).foregroundStyle(Color.ink).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text("Review").fontWeight(.semibold).foregroundStyle(Color.brass)
            }
            .padding(.horizontal, 16).frame(minHeight: 50).contentShape(.rect)
        }
        .quietButton().accessibilityLabel("Review the cuts in \(project.title)")
    }
}

struct SavingView: View {
    @Environment(Library.self) private var library
    var body: some View {
        let now = library.saving
        VStack(spacing: 16) {
            Spacer()
            if let now {
                if now.blocked { words("LineCut can't add to Photos", "Allow Photos for LineCut in Settings, then try again. \(now.saved) saved.")
                    if let settings = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: settings) }
                }
                else if now.finished {
                    if now.saved > 0, now.failed.isEmpty { LivelyBeaver(act: .cheering, height: 130).padding(.bottom, 8) }
                    words(now.count == 0 ? "Review the cuts first" : now.count == 1 && now.saved == 1 ? "Saved to Photos" : "\(now.saved) saved to Photos", now.count == 0 ? "LineCut only saves a video once you have looked at what it cut." : now.failed.isEmpty ? (now.waiting.isEmpty ? "All done." : "The rest need a look at their cuts first.") : "These didn't save: \(now.failed.joined(separator: ", ")). Open them to see why.")
                    let waiting = library.projects.filter { now.waiting.contains($0.id) }
                    if !waiting.isEmpty {
                        ScrollView {
                            VStack(spacing: 0) { ForEach(waiting) { project in ReviewRow(project: project) { library.closeSaving(); library.wantsReview = project.id } } }
                        }
                        .scrollBounceBehavior(.basedOnSize).frame(maxWidth: 460, maxHeight: 320).fixedSize(horizontal: false, vertical: true).card(18)
                    }
                } else {
                    words(now.count == 1 ? "Saving your video" : "Saving \(now.number) of \(now.count)", "Keep LineCut open until this finishes.")
                    ProgressView(value: now.progress).tint(.brass)
                }
            }
            Spacer()
            Button(now?.finished == true || now?.blocked == true ? "Done" : "Stop") { library.closeSaving() }.plainButton()
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).backdrop()
    }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.display(.title2)).foregroundStyle(Color.ink)
            Text(detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
    }
}
