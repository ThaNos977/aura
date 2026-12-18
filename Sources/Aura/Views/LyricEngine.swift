import SwiftUI

// Shared pieces of the lyric engine, used by every signature look.

/// One word whose color fills from left to right as it is sung, with a soft edge.
struct FilledWord: View {
    let word: String
    /// 0 = not sung yet, 1 = fully sung.
    let fill: Double
    let font: Font
    let base: Color
    let lit: Color
    var glow: Color = .clear
    var glowAmount: Double = 0
    /// Points the word rises as it is sung.
    var lift: CGFloat = 2
    /// 0...1: how held the note is (letters spread and glow).
    var held: Double = 0
    /// Width of the fill's soft edge (0.05 crisp ... 0.2 soft).
    var softness: Double = 0.1

    var body: some View {
        let a = fill * (1 + 2 * softness) - softness
        let s0 = min(1, max(0, a - softness))
        let s1 = min(1, max(s0, a + softness))
        let tracking = CGFloat(held) * 3.5
        ZStack {
            Text(word).font(font).tracking(tracking).foregroundStyle(base)
            Text(word).font(font).tracking(tracking).foregroundStyle(lit)
                .mask(LinearGradient(stops: [.init(color: .black, location: s0), .init(color: .clear, location: s1)],
                                     startPoint: .leading, endPoint: .trailing))
        }
        .fixedSize()
        .shadow(color: glow.opacity(min(1, glowAmount + held * 0.6)), radius: 12 + CGFloat(held) * 18)
        .offset(y: -lift * CGFloat(min(1, fill * 3)))
    }
}

/// Lays words out left to right and wraps them, like text, but each word is its own view.
struct FlowLayout: Layout {
    enum Align { case leading, center, trailing }
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 4
    var align: Align = .leading

    private struct Row { var items: [(Int, CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].items.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > maxWidth, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append((i, size))
            rows[rows.count - 1] = row
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let r = rows(subviews, maxWidth: maxWidth)
        let width = r.map(\.width).max() ?? 0
        let height = r.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, r.count - 1))
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, maxWidth: bounds.width) {
            var x: CGFloat
            switch align {
            case .leading: x = bounds.minX
            case .center: x = bounds.minX + (bounds.width - row.width) / 2
            case .trailing: x = bounds.maxX - row.width
            }
            for (i, size) in row.items {
                // Words share a baseline-ish bottom edge within the row.
                subviews[i].place(at: CGPoint(x: x, y: y + row.height - size.height),
                                  anchor: .topLeading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

/// Three dots that breathe on the beat and fill up as the next line approaches.
struct GapDots: View {
    let progress: Double
    let beat: CGFloat
    var color: Color = .white
    var size: CGFloat = 16

    var body: some View {
        HStack(spacing: size * 1.2) {
            ForEach(0..<3, id: \.self) { i in
                let fill = min(1, max(0, progress * 3 - Double(i)))
                ZStack {
                    Circle().fill(color.opacity(0.22))
                    Circle().fill(color).opacity(fill)
                }
                .frame(width: size, height: size)
                .scaleEffect(1 + beat * (0.35 - CGFloat(i) * 0.08) + CGFloat(fill) * 0.15)
                .shadow(color: color.opacity(0.6 * fill), radius: 10)
            }
        }
    }
}

/// Lets a stack align its current line at a fixed height on screen (38% from the top).
extension VerticalAlignment {
    private enum CurrentLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height * 0.38 }
    }
    static let currentLine = VerticalAlignment(CurrentLine.self)
}

/// Old lyrics lift away and blur out when a song changes.
struct LiftBlur: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content.offset(y: -28 * amount).blur(radius: 14 * amount).opacity(Double(1 - amount))
    }
}

extension AnyTransition {
    static var liftBlur: AnyTransition {
        .asymmetric(insertion: .opacity,
                    removal: .modifier(active: LiftBlur(amount: 1), identity: LiftBlur(amount: 0)))
    }
}
