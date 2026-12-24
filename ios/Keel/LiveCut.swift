import SwiftUI

/// The headline of Home cuts itself: a messy sentence loses its "um" and its retake, and the sound closes up behind it.
struct LiveCut: View {
    private enum Step { case raw, marked, cut }
    private struct Piece: Identifiable { let id: Int; let text: String; var goes = false }

    private static let pieces = [Piece(id: 0, text: "So,", goes: true), Piece(id: 1, text: "um…", goes: true), Piece(id: 2, text: "this is,", goes: true),
                                 Piece(id: 3, text: "This is my"), Piece(id: 4, text: "favorite spot.")]
    /// Heights of the sound. The parts in `quiet` belong to the words that go.
    private static let bars: [Double] = [0.5, 0.8, 0.35, 0.12, 0.1, 0.45, 0.6, 0.3, 0.1, 0.1, 0.12, 0.55, 0.7, 0.4, 0.1, 0.12, 0.6, 0.95, 0.7, 0.4, 0.75, 1, 0.6, 0.35, 0.8, 0.9, 0.5, 0.65, 0.85, 0.45, 0.7, 0.95, 0.6, 0.3, 0.55, 0.8, 0.4, 0.2]
    private static let quiet = 0..<16

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var step = Step.raw

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // The hidden copy keeps the room of the longest state, so nothing below moves.
            words(Self.pieces, marked: false).hidden()
                .overlay(alignment: .bottomLeading) { words(Self.pieces.filter { step != .cut || !$0.goes }, marked: step == .marked) }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            HStack(spacing: 12) {
                HStack(spacing: 2.5) {
                    ForEach(Self.bars.indices, id: \.self) { i in
                        let goes = Self.quiet.contains(i)
                        if !(goes && step == .cut) {
                            Capsule().fill(goes && step == .marked ? Color.brass : .white.opacity(0.9)).frame(width: 3, height: max(3, 26 * Self.bars[i]))
                                .transition(.scale(scale: 0.01).combined(with: .opacity))
                        }
                    }
                }
                .frame(height: 26)
                Text(step == .cut ? "0:04" : "0:09").font(.subheadline.weight(.semibold).monospacedDigit()).contentTransition(.numericText(countsDown: true))
                    .foregroundStyle(step == .cut ? Color.brass : .white)
                Spacer(minLength: 0)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .foregroundStyle(.white)
        .accessibilityElement().accessibilityLabel("CapAI cuts pauses, ums and retakes out of what you say.")
        .task {
            // Without motion, the crossed-out words tell the same story.
            guard !still else { step = .marked; return }
            for round in 0..<3 {
                if round > 0 { withAnimation(.smooth(duration: 0.5)) { step = .raw } }
                guard await wait(1.4) else { return }
                withAnimation(.easeOut(duration: 0.35)) { step = .marked }
                guard await wait(1.1) else { return }
                withAnimation(.spring(duration: 0.65, bounce: 0.12)) { step = .cut }
                guard await wait(3.2) else { return }
            }
        }
    }

    private func wait(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    private func words(_ pieces: [Piece], marked: Bool) -> some View {
        FlowLayout {
            ForEach(pieces) { piece in
                Text(piece.text).font(.display(.largeTitle))
                    .foregroundStyle(marked && piece.goes ? Color.white.opacity(0.5) : .white)
                    .overlay(alignment: .leading) {
                        // The cut is drawn across the word, like a pen.
                        if piece.goes { Capsule().fill(Color.brass).frame(height: 3.5).scaleEffect(x: marked ? 1 : 0, anchor: .leading).offset(y: 2) }
                    }
                    .padding(.trailing, 9)
                    .transition(.scale(scale: 0.7, anchor: .leading).combined(with: .opacity))
            }
        }
    }
}
