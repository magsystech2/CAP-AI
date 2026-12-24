import Foundation

/// Boundaries are on the edited output clock, after speed changes and cuts.
public enum OutputParts: Sendable {
    case equal(Int)
    case interval(Double)
    case chapters([Double])

    public func ranges(duration: Double) -> [Range<Double>] {
        guard duration.isFinite, duration > 0 else { return [] }
        let marks: [Double]
        switch self {
        case .equal(let count):
            guard (1...120).contains(count) else { return [] }
            marks = (1..<count).map { duration * Double($0) / Double(count) }
        case .interval(let step):
            guard step.isFinite, step > 0, duration / step <= 120 else { return [] }
            marks = (1..<120).map { Double($0) * step }.filter { duration - $0 >= 0.1 } // a sliver joins the part before it
        case .chapters(let values):
            guard values.count < 120, values.allSatisfy({ $0.isFinite && $0 > 0 && $0 < duration }) else { return [] }
            marks = values.sorted()
        }
        let edges = [0.0] + marks + [duration]
        var result: [Range<Double>] = []
        for (a, b) in zip(edges, edges.dropFirst()) {
            guard b - a >= 0.1 else { return [] }
            result.append(a..<b)
        }
        return result
    }
}
