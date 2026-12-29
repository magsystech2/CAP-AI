import KeelCore
import SwiftUI

extension ReviewItem {
    var name: String {
        switch why {
        case .filler: "Filler"
        case .retake: "Said again later"
        case .pause: ids.count == 1 ? "Long pause" : "\(ids.count) long pauses"
        case .fitted: "Left out to fit"
        case .alike: "Maybe a second try"
        }
    }
    var symbol: String {
        switch why { case .filler: "ellipsis.bubble"; case .retake: "arrow.triangle.2.circlepath"; case .pause: "pause.circle"; case .fitted: "timer"; case .alike: "questionmark.bubble" }
    }
    /// What was cut, in words.
    var said: String { why == .pause ? "\(seconds.formatted(.number.precision(.fractionLength(1)))) seconds of silence" : text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.")) }
    var then: String? { other?.trimmingCharacters(in: CharacterSet(charactersIn: " ,.")) }
    /// For VoiceOver, with its place in the list.
    func told(_ at: Int, of count: Int) -> String {
        guard let then else { return "Cut \(at + 1) of \(count), \(name). \(said)" }
        return "\(at + 1) of \(count), \(name). \(said). Then: \(then)"
    }
}

/// Steps through what LineCut cut, one at a time. The video can be exported once the person says it looks right.
struct CutReviewBar: View {
    let model: EditorModel
    /// Saving is what the review was opened for, so it comes right after.
    let save: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let item = model.reviewItem, let at = model.reviewAt {
            let cut = model.isCut(item), left = model.unopened
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    step("Previous cut", "chevron.left", to: at - 1)
                    VStack(spacing: 3) {
                        Label("\(at + 1) of \(model.review.count)  ·  \(item.name)", systemImage: item.symbol)
                            .font(.footnote.weight(.semibold)).foregroundStyle(Color.brass)
                        Text(item.said).font(.display(.callout, .regular)).strikethrough(cut, color: .brass).foregroundStyle(cut ? Color.muted : Color.ink)
                            .lineLimit(2).multilineTextAlignment(.center)
                        if let then = item.then {
                            Text("then: \(then)").font(.display(.callout, .regular)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.told(at, of: model.review.count))
                    .accessibilityValue(item.why == .alike ? (cut ? "The first one is cut" : "Both are in the video") : cut ? "Cut" : "Back in the video")
                    step("Next cut", "chevron.right", to: at + 1)
                }
                HStack(spacing: 10) {
                    quiet(item.why == .alike ? "Hear both" : "Hear it", "play") { model.hear(item) }.keyTag("⌥H").accessibilityHint("Plays the video around this cut")
                    quiet(cut ? "Put back" : item.why == .alike ? "Cut the first" : "Cut it", cut ? "arrow.uturn.backward" : "scissors") { move { model.flip(item) } }.keyTag("⌥↩")
                }
                if model.project.laterTake(of: item) != nil {
                    let earlier = model.project.usesEarlier(item)
                    quiet(earlier ? "Use the later take again" : "Use this take instead", "arrow.left.arrow.right") { move { model.swapTakes(item) } }
                        .accessibilityHint(earlier ? "Cuts this take and brings the later one back" : "Keeps this take and cuts the one said later")
                }
                HStack(spacing: 10) {
                    quiet("Not now") { move { model.leaveReview() } }.accessibilityHint("Closes the review. You can't export until it's done")
                    Button { move { model.confirmReview() }; save() } label: {
                        Text(!model.needsReview ? "Save video" : left == 0 ? "Looks right, save" : "Skip \(left) and save").fontWeight(.semibold).foregroundStyle(Color.onWalnut).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: onMac ? 36 : 48).solid(.rect(cornerRadius: 11)).contentShape(.rect)
                    }
                    .keyTag("⌥⌘↩", .corner).accessibilityLabel(!model.needsReview ? "Save video" : left == 0 ? "Looks right, save" : "Looks right, skip the \(left) you haven't opened and save")
                    .accessibilityHint("Confirms the cuts and opens the page that saves the video").help(left == 0 ? "The cuts are right. Go on to saving (⌥⌘↩)" : "Trust the \(left) you haven't looked at, and go on to saving (⌥⌘↩)")
                }
            }
            .quietButton(11)
            // Any larger, and no words would be left in sight above it.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityElement(children: .contain).accessibilityLabel("Review the cuts")
        }
    }

    private func move(_ act: () -> Void) { withAnimation(reduceMotion ? nil : .default) { act() } }

    private func step(_ name: String, _ symbol: String, to index: Int) -> some View {
        let there = model.review.indices.contains(index)
        return Button { move { model.look(at: index) } } label: {
            Image(systemName: symbol).fontWeight(.semibold).foregroundStyle(Color.brass).frame(width: 44, height: 44).contentShape(.rect)
        }
        .keyTag(symbol == "chevron.left" ? "⌥←" : "⌥→", .foot).disabled(!there).opacity(there ? 1 : 0.3).accessibilityLabel(name).help("\(name) (\(symbol == "chevron.left" ? "⌥←" : "⌥→"))")
    }

    private func quiet(_ title: String, _ symbol: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).foregroundStyle(Color.brass).accessibilityHidden(true) }
                Text(title).fontWeight(.medium)
            }
            .foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: onMac ? 36 : 46)
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.hairline, lineWidth: 1).allowsHitTesting(false) }.contentShape(.rect)
        }
    }
}
