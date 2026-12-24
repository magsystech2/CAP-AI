import AVFoundation
import KeelCore
import SwiftUI

/// The cut as a strip of film. The white line stays put and the film slides under it. Pinch to see more or less.
struct Timeline: View {
    let model: EditorModel
    let openOverlay: (UUID) -> Void
    let openSound: () -> Void
    @State private var scale = 44.0 // points per second
    @State private var scaleBefore: Double?
    @State private var dragFrom: Double?

    @State private var peaks: [String: [Float]] = [:]

    private struct Shot: Identifiable { var id: Int; var clip: Int; var start: Double; var length: Double; var span: Span; var gap: Span? }

    @State private var shots: [Shot] = []

    private func makeShots(_ plan: CutPlan) -> [Shot] {
        var at = 0.0
        return plan.pieces.enumerated().map { index, piece in
            defer { at += piece.span.length / plan.speed }
            let next = index + 1 < plan.pieces.count ? plan.pieces[index + 1] : nil
            let gap = next.flatMap { $0.clip == piece.clip && $0.span.start - piece.span.end > 0.05 ? Span(piece.span.end, $0.span.start) : nil }
            return Shot(id: index, clip: piece.clip, start: at, length: piece.span.length / plan.speed, span: piece.span, gap: gap)
        }
    }

    var body: some View {
        let rows = (model.project.overlays.isEmpty ? 0 : 1) + (model.project.sounds.contains { $0.kind != .music } ? 1 : 0)
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Text(clock(model.time)).foregroundStyle(Color.brass)
                Text("/ " + clock(model.length)).foregroundStyle(Color.muted)
                Spacer()
                Text(model.showsCut ? "Edited" : "Original").foregroundStyle(Color.muted)
            }.font(.caption.monospacedDigit().weight(.medium)).padding(.horizontal, 16)
            GeometryReader { box in
            let left = box.size.width / 2 - model.time * scale
            ZStack(alignment: .topLeading) {
                film(shots, left: left).frame(height: 56)
                if model.showsCut {
                    ForEach(shots.filter { $0.gap != nil }) { shot in
                        let x = left + (shot.start + shot.length) * scale
                        if x > -30, x < box.size.width + 30 { cut(shot.gap!).position(x: x, y: 28) }
                    }
                    if rows > 0 { lane(left: left, width: box.size.width).offset(y: 60) }
                }
                Capsule().fill(Color.ink).frame(width: 2, height: box.size.height)
                    .shadow(color: .black, radius: 2)
                    .position(x: box.size.width / 2, y: box.size.height / 2).allowsHitTesting(false)
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            .contentShape(.rect)
            .clipped()
            .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
                if dragFrom == nil { dragFrom = model.time; model.pause(); model.scrubbing = true }
                model.seek((dragFrom ?? 0) - drag.translation.width / scale)
            }.onEnded { _ in dragFrom = nil; model.scrubbing = false })
            .simultaneousGesture(MagnifyGesture().onChanged { pinch in
                if scaleBefore == nil { scaleBefore = scale }
                scale = min(240, max(8, (scaleBefore ?? 44) * pinch.magnification))
            }.onEnded { _ in scaleBefore = nil })
        }
        .frame(height: model.showsCut ? 58 + 28 * Double(rows) : 58)
        }
        .onChange(of: model.playing, initial: true) { _, plan in shots = makeShots(plan) }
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
                .accessibilityValue(clock(model.time))
        }
    }

    private func film(_ shots: [Shot], left: Double) -> some View {
        let thumbs = model.thumbs, speed = model.playing.speed
        let tile = min(100, max(30, 56 * model.frame.width / max(1, model.frame.height)))
        let clips = model.project.clips, waveforms = peaks
        return Canvas { context, size in
            for shot in shots {
                let x = left + shot.start * scale, width = max(2, shot.length * scale - 2)
                guard x < size.width, x + width > 0 else { continue }
                var inside = context
                inside.clip(to: Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: min(8, width / 3)))
                inside.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(.hairline))
                let first = max(0, Int(-x / tile))
                let last = min(first + Int(size.width / tile) + 2, max(1, Int((width / tile).rounded(.up))))
                guard first < last else { continue }
                for index in first..<last {
                    let at = x + Double(index) * tile
                    guard at < size.width else { break }
                    let moment = shot.span.start + min(shot.length, (Double(index) + 0.5) * tile / scale) * speed
                    guard !thumbs.isEmpty else { break }
                    var lo = 0, hi = thumbs.count
                    while lo < hi {
                        let middle = (lo + hi) / 2
                        if thumbs[middle].time < moment { lo = middle + 1 } else { hi = middle }
                    }
                    let a = thumbs[max(0, lo - 1)], b = thumbs[min(lo, thumbs.count - 1)]
                    let nearest = abs(a.time - moment) <= abs(b.time - moment) ? a : b
                    let image = inside.resolve(nearest.image), fit = max(tile / image.size.width, size.height / image.size.height)
                    var cell = inside
                    cell.clip(to: Path(CGRect(x: at, y: 0, width: tile, height: size.height)))
                    cell.draw(image, in: CGRect(x: at + (tile - image.size.width * fit) / 2, y: (size.height - image.size.height * fit) / 2,
                                                width: image.size.width * fit, height: image.size.height * fit))
                }
                guard clips.indices.contains(shot.clip) else { continue }
                let clip = clips[shot.clip]
                guard let data = waveforms[clip.file], !data.isEmpty else { continue }
                let low = max(0, x), high = min(size.width, x + width)
                inside.fill(Path(CGRect(x: low, y: 36, width: high - low, height: 20)), with: .color(.black.opacity(0.65)))
                var trace = Path()
                for at in stride(from: low, to: high, by: 2.0) {
                    let source = shot.span.start - clip.start + (at - x) * speed / scale
                    let sample = Int(source * 20)
                    guard data.indices.contains(sample) else { continue }
                    let level = 0.5 + 8 * Double(data[sample])
                    trace.move(to: CGPoint(x: at, y: 46 - level))
                    trace.addLine(to: CGPoint(x: at, y: 46 + level))
                }
                inside.stroke(trace, with: .color(Color.brass), lineWidth: 1.3)
            }
        }
    }

    private func cut(_ gap: Span) -> some View {
        Button { model.restore(gap) } label: {
            Text(String(format: "%.1f", gap.length)).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(Color.paper)
                .padding(.horizontal, 5).padding(.vertical, 3).background(Color.brass, in: .capsule)
                .overlay { Capsule().stroke(.white, lineWidth: 1) }
                .frame(minWidth: 36, minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func lane(left: Double, width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.project.sounds.filter { $0.kind != .music }) { sound in
                tag(sound.title, "waveform", at: model.plan.output(at: sound.start), length: 0.8, left: left, action: openSound).offset(y: model.project.overlays.isEmpty ? 0 : 28)
            }
            ForEach(model.project.overlays) { overlay in
                tag(overlay.kind == .photo ? "Photo" : overlay.text, nil, at: model.plan.output(at: overlay.start), length: overlay.length, left: left) { openOverlay(overlay.id) }
            }
        }
        .frame(width: width, height: 56, alignment: .topLeading)
    }

    private func tag(_ text: String, _ symbol: String?, at time: Double, length: Double, left: Double, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let symbol { Image(systemName: symbol) }
                Text(text).lineLimit(1)
            }
            .font(.caption2).foregroundStyle(Color.ink).padding(.horizontal, 7)
            .frame(width: max(44, length * scale), height: 24, alignment: .leading)
            .background(Color.brassSoft, in: .capsule).overlay { Capsule().stroke(Color.brass.opacity(0.4)) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .offset(x: left + time * scale)
    }
}

struct FullPreview: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            PlayerLayer(player: model.player).ignoresSafeArea().contentShape(.rect).onTapGesture { model.toggle() }
                .accessibilityLabel("Video preview").accessibilityAddTraits(.isButton)
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(CircleIcon()).foregroundStyle(.white).padding(16)
        }
        .environment(\.colorScheme, .dark)
    }
}

struct SavingView: View {
    @Environment(Library.self) private var library
    var body: some View {
        let now = library.saving
        VStack(spacing: 16) {
            Spacer()
            if let now {
                if now.blocked { words("CapAI can't add to Photos", "Allow Photos for CapAI in Settings, then try again. \(now.saved) saved.") }
                else if now.finished {
                    words("\(now.saved) saved to Photos", now.failed.isEmpty ? "All done." : "These didn't save: \(now.failed.joined(separator: ", ")). Open them to see why.")
                } else {
                    words("Saving \(now.number) of \(now.count)", "Keep CapAI open until this finishes.")
                    ProgressView(value: now.progress).tint(.brass)
                }
            }
            Spacer()
            Button(now?.finished == true || now?.blocked == true ? "Done" : "Stop") { library.closeSaving() }.buttonStyle(.bordered).controlSize(.large)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper)
    }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title2.weight(.semibold)).fontDesign(.serif).foregroundStyle(Color.ink)
            Text(detail).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
    }
}
