import SwiftUI
import PhotosUI
import KeelCore

/// A static set of cut lines. No animations run behind the projects grid.
struct CutRibbon: View {
    var body: some View {
        Canvas { context, size in
            for i in 0..<26 {
                let f = CGFloat(i) / 25
                let w = size.width, h = size.height
                var path = Path()
                path.move(to: CGPoint(x: w * 0.12, y: h * (1.4 - 0.3 * f)))
                path.addCurve(to: CGPoint(x: w * 1.12, y: h * (-0.42 + 1.25 * f)),
                    control1: CGPoint(x: w * 0.57, y: h * (1.18 - 1.9 * f)),
                    control2: CGPoint(x: w * 0.86, y: h * (0.95 + 0.74 * f)))
                context.stroke(path, with: .color(.white.opacity(0.53)), lineWidth: 1.3)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct NewCutLabel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "plus").font(.title3.bold())
                .frame(width: 40, height: 40).background(.white.opacity(0.85), in: Circle())
            Spacer(minLength: 14)
            Text("New video").font(.title.bold()).tracking(-0.7)
            Text("Choose up to 10 clips").font(.subheadline.weight(.medium))
        }
        .foregroundStyle(Color.paper).padding(20)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .leading)
        .background {
            LinearGradient(colors: [Color.mint, Color.brass, Color.periwinkle], startPoint: .leading, endPoint: .trailing)
                .overlay { CutRibbon().mask(LinearGradient(colors: [.clear, .clear, .white, .white], startPoint: .leading, endPoint: .trailing)) }
        }
        .clipShape(.rect(cornerRadius: 24))
        .contentShape(.rect)
    }
}

struct StudioShortcut: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(tint)
                Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            }
            .padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 80)
            .background(Color.surface, in: .rect(cornerRadius: 18))
        }.buttonStyle(.plain)
    }
}

struct PosterTile: View {
    let project: Project
    let url: URL
    @State private var image: UIImage?
    @State private var duration = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.surface.aspectRatio(1.32, contentMode: .fit)
                .overlay {
                    if let image { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "film").foregroundStyle(Color.muted).font(.title) }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(duration).font(.caption2.monospacedDigit().bold())
                        .padding(.horizontal, 7).padding(.vertical, 4).background(.black.opacity(0.76), in: Capsule()).padding(9)
                }
                .clipShape(.rect(cornerRadius: 16))
            Text(project.title).lineLimit(1).font(.subheadline.weight(.semibold))
            HStack(spacing: 5) {
                if project.exported != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brass).accessibilityLabel("Exported") }
                Text(project.created, format: .dateTime.month().day())
            }.font(.caption).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
        .task(id: project) {
            let file = url, source = project
            let result = await Task.detached(priority: .utility) { (try? Data(contentsOf: file), source.plan.length) }.value
            guard !Task.isCancelled else { return }
            image = result.0.flatMap { UIImage(data: $0) }
            duration = clock(result.1)
        }
    }
}
