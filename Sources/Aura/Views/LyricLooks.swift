import SwiftUI

// The five signature lyric looks: Kinetic Poster, Stage, Liquid, Neon Synth, Echo.

// MARK: - Stage: calm, left-aligned lines; the current one fills word by word, the rest fall out of focus

struct StageLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let size = f.size * 0.78
        let first = max(0, m.line - 3)
        let last = min(f.lines.count - 1, max(m.line, 0) + 4)
        VStack(alignment: .leading, spacing: size * 0.55) {
            if m.line < 0 {
                GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: size * 0.28)
                    .alignmentGuide(.currentLine) { $0[.top] }
            }
            if f.lines.count > 0 {
                ForEach(first...last, id: \.self) { i in
                    lineView(i, size: size)
                }
            }
        }
        .padding(.horizontal, 90)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: .leading, vertical: .currentLine))
        .animation(.spring(response: 0.48, dampingFraction: 0.82), value: m.line)
    }

    @ViewBuilder
    private func lineView(_ i: Int, size: CGFloat) -> some View {
        let m = f.moment
        let d = i - m.line
        if d == 0 {
            VStack(alignment: .leading, spacing: size * 0.25) {
                if m.isGap {
                    GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: size * 0.28)
                } else {
                    FlowLayout(spacing: size * 0.26, lineSpacing: size * 0.08) {
                        ForEach(Array(m.words.enumerated()), id: \.offset) { k, w in
                            FilledWord(word: w, fill: m.fill(k), font: f.font.font(size, weight: .heavy),
                                       base: f.colors.secondary, lit: f.colors.text,
                                       glow: f.colors.highlight, glowAmount: k == m.word ? 0.35 + 0.3 * Double(f.beat) : 0,
                                       lift: 2, held: k == m.word ? m.heldAmount : 0, softness: f.softness)
                        }
                    }
                    if !m.backing.isEmpty {
                        Text(m.backing)
                            .font(f.font.font(size * 0.5, weight: .semibold))
                            .italic()
                            .foregroundStyle(f.colors.accent.opacity(0.85))
                            .opacity(min(1, max(0, (m.lineProgress - 0.3) * 3)))
                            .offset(x: size * 0.6)
                    }
                }
            }
            .alignmentGuide(.currentLine) { $0[.top] }
        } else {
            let distance = CGFloat(abs(d))
            Text(f.text(i).isEmpty ? "♪" : f.text(i))
                .font(f.font.font(size, weight: .heavy))
                .foregroundStyle(d < 0 ? f.colors.text.opacity(0.32) : f.colors.secondary.opacity(Double(max(0.12, 0.55 - 0.1 * distance))))
                .blur(radius: distance * (d < 0 ? 1.4 : 1.1))
                .scaleEffect(1 - min(0.18, distance * 0.05), anchor: .leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Kinetic Poster: each line is set as a poster; words land as they're sung

struct PosterLook: View {
    let f: LyricFrame

    var body: some View {
        GeometryReader { geo in
            let m = f.moment
            ZStack {
                if m.isGap {
                    VStack(spacing: 22) {
                        Text(f.title.uppercased())
                            .font(f.font.font(min(f.size * 1.4, geo.size.width / CGFloat(max(6, f.title.count)) * 1.5), weight: .black))
                            .foregroundStyle(f.colors.text.opacity(0.1))
                            .lineLimit(1)
                            .minimumScaleFactor(0.3)
                        GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: 18)
                    }
                    .transition(.opacity)
                } else {
                    PosterLine(f: f, size: geo.size)
                        .id(m.line)
                        .transition(.asymmetric(
                            insertion: .opacity,
                            removal: .opacity.combined(with: .scale(scale: 0.92)).combined(with: .offset(y: -30))))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeOut(duration: 0.28), value: m.line)
        }
    }
}

private struct PosterLine: View {
    let f: LyricFrame
    let size: CGSize

    var body: some View {
        let m = f.moment
        let seed = f.seed &+ m.line &* 7919
        let words = m.words
        let heroes = heroIndices(words, seed: seed)
        let totalChars = words.reduce(0) { $0 + $1.count }
        let base: CGFloat = f.size * (totalChars <= 16 ? 1.25 : totalChars <= 30 ? 1.0 : totalChars <= 48 ? 0.8 : 0.64)
        let template = Int(LyricTiming.hash01(seed, 3) * 3)
        let align: FlowLayout.Align = template == 0 ? .leading : (template == 1 ? .center : .trailing)
        let heroWord = heroes.first.map { words[$0] } ?? ""

        ZStack {
            // A huge, faint echo of the hero word drifting behind the poster.
            Text(heroWord.uppercased())
                .font(f.font.font(min(size.height * 0.7, size.width / CGFloat(max(3, heroWord.count)) * 1.6), weight: .black))
                .foregroundStyle(f.glow.opacity(0.09))
                .lineLimit(1)
                .fixedSize()
                .offset(x: CGFloat(sin(f.stageTime * 0.15 + Double(seed % 11))) * size.width * 0.06)
                .blur(radius: 1)

            VStack(alignment: alignment(align), spacing: base * 0.1) {
                // Poster details: line number and artist in small type.
                HStack(spacing: 10) {
                    Text(String(format: "%02d", m.line + 1)).monospacedDigit()
                    Rectangle().frame(width: 28, height: 1)
                    Text(f.artist.uppercased()).lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(f.colors.text.opacity(0.45))
                .padding(.bottom, base * 0.15)

                FlowLayout(spacing: base * 0.22, lineSpacing: -base * 0.12, align: align) {
                    ForEach(Array(words.enumerated()), id: \.offset) { k, w in
                        word(k, w, isHero: heroes.contains(k), base: base, seed: seed)
                    }
                }
                .frame(maxWidth: size.width - 160, alignment: frameAlignment(align))

                // Accent bar that grows with the line and kicks on the beat.
                Capsule()
                    .fill(LinearGradient(colors: [f.glow, f.glow2], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, CGFloat(m.lineProgress) * min(420, size.width * 0.4)), height: 5 + f.beat * 4)
                    .shadow(color: f.colors.highlight.opacity(0.6), radius: 10)
                    .padding(.top, base * 0.2)
            }
            .padding(.horizontal, 80)
            .frame(maxWidth: .infinity, alignment: frameAlignment(align))
        }
    }

    @ViewBuilder
    private func word(_ k: Int, _ w: String, isHero: Bool, base: CGFloat, seed: Int) -> some View {
        let m = f.moment
        let fill = m.fill(k)
        // Seconds since this word started (only the current word is still landing).
        let since: Double = k < m.word ? 10 : (k == m.word ? m.wordProgress * m.wordDuration : -1)
        let land: Double = since < 0 ? 0 : StageDirector.springOut(min(1, since / 0.32))
        let h = LyricTiming.hash01(seed, k, 11)
        let wordSize: CGFloat = isHero
            ? min(base * 2.1, (size.width - 160) / CGFloat(max(2, w.count)) * 1.55)
            : base * CGFloat(0.85 + 0.3 * h)
        let tilt: Double = (isHero ? 2.5 : 7) * (h - 0.5) * 2
        let shown = since >= 0
        let display = isHero || h > 0.8 ? w.uppercased() : w.lowercased()
        let font = f.font.font(wordSize, weight: isHero ? .black : (h > 0.5 ? .heavy : .bold))

        let pop: CGFloat = shown ? CGFloat(1.35 - 0.35 * land) : 0.8
        let kick: CGFloat = isHero ? 1 + f.beat * 0.04 * CGFloat(f.punch) : 1
        let angle: Double = shown ? tilt * (1 - land) * 3 + tilt * 0.25 : tilt
        let haze: CGFloat = shown ? CGFloat(1 - min(1, land * 1.4)) * 6 : 6
        let styled: Font = h > 0.72 && !isHero ? font.italic() : font

        FilledWord(word: display, fill: fill, font: styled,
                   base: (isHero ? f.colors.highlight : f.colors.text).opacity(0.28),
                   lit: isHero ? f.colors.highlight : f.colors.text,
                   glow: f.colors.highlight,
                   glowAmount: k == m.word ? 0.3 + 0.5 * Double(f.beat) * f.punch : (isHero && fill >= 1 ? 0.25 : 0),
                   lift: 0, held: k == m.word ? m.heldAmount : 0, softness: f.softness * 0.7)
            .scaleEffect(pop * kick)
            .rotationEffect(.degrees(angle))
            .opacity(shown ? min(1, land * 1.6) : 0)
            .blur(radius: haze)
    }

    /// The one or two words that carry the line: long, shouted, or the line's last word.
    private func heroIndices(_ words: [String], seed: Int) -> [Int] {
        guard !words.isEmpty else { return [] }
        let scored = words.enumerated().map { i, w -> (Int, Double) in
            let letters = w.filter { $0.isLetter }
            var score = Double(letters.count)
            if i == words.count - 1 { score += 3 }
            if letters.count > 1, letters == letters.uppercased() { score += 5 }
            if w.contains("!") { score += 3 }
            if ["the", "a", "an", "and", "to", "of", "i", "you", "it", "in", "on", "my", "me"].contains(letters.lowercased()) { score -= 6 }
            score += LyricTiming.hash01(seed, i, 5) * 3
            return (i, score)
        }
        let sorted = scored.sorted { $0.1 > $1.1 }
        return words.count > 5 ? [sorted[0].0, sorted[1].0] : [sorted[0].0]
    }

    private func alignment(_ a: FlowLayout.Align) -> HorizontalAlignment {
        switch a {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func frameAlignment(_ a: FlowLayout.Align) -> Alignment {
        switch a {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

// MARK: - Liquid: letters float on the stage and bass hits ripple through them

struct LiquidLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let size = f.size * 0.95
        VStack(spacing: size * 0.6) {
            Text(f.text(m.line - 1))
                .font(f.font.font(size * 0.42, weight: .semibold))
                .foregroundStyle(f.colors.text.opacity(0.3))
                .blur(radius: 2)
                .lineLimit(1)
            Group {
                if m.isGap {
                    GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: size * 0.26)
                } else {
                    FlowLayout(spacing: size * 0.3, lineSpacing: size * 0.12, align: .center) {
                        ForEach(Array(m.words.enumerated()), id: \.offset) { k, w in
                            letters(of: w, wordIndex: k, size: size)
                        }
                    }
                }
            }
            .frame(minHeight: size * 1.6)
            Text(f.text(m.line + 1))
                .font(f.font.font(size * 0.42, weight: .semibold))
                .foregroundStyle(f.colors.secondary.opacity(0.7))
                .blur(radius: 1.2)
                .lineLimit(1)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 90)
    }

    private func letters(of word: String, wordIndex k: Int, size: CGFloat) -> some View {
        let m = f.moment
        let chars = Array(word)
        let fill = m.fill(k)
        // Ripple: travels across the line, strongest around the word being sung.
        let amp = (3 + 16 * f.bass * CGFloat(f.punch) + 6 * f.beat) * (f.reduceMotion ? 0 : 1)
        return HStack(spacing: 0) {
            ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                let global = Double(k * 8 + i)
                let near = exp(-abs(Double(k - max(0, m.word))) * 0.7)
                let wave = sin(global * 0.55 - f.stageTime * 4.2)
                let lit = Double(i) < fill * Double(chars.count) + 0.0001 && fill > 0
                let hueShift = (sin(global * 0.4 + f.stageTime * 1.3) + 1) / 2
                Text(String(ch))
                    .font(f.font.font(size, weight: .heavy))
                    .foregroundStyle(lit
                        ? AnyShapeStyle(LinearGradient(colors: [f.colors.highlight, f.glow2],
                                                       startPoint: UnitPoint(x: 0, y: hueShift), endPoint: UnitPoint(x: 1, y: 1 - hueShift)))
                        : AnyShapeStyle(f.colors.text.opacity(0.28)))
                    .offset(y: CGFloat(wave) * amp * CGFloat(0.35 + 0.65 * near))
                    .scaleEffect(1 + CGFloat(max(0, wave)) * f.bass * 0.06 * CGFloat(near))
                    .shadow(color: lit ? f.colors.highlight.opacity(0.45) : .clear, radius: 14)
            }
        }
        .fixedSize()
    }
}

// MARK: - Neon Synth: words are glass tubes that switch on as they're sung, over a synthwave horizon

struct NeonSynthLook: View {
    let f: LyricFrame

    var body: some View {
        GeometryReader { geo in
            let m = f.moment
            let size = f.size * 0.95
            ZStack {
                LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                SynthScene(time: f.stageTime, beat: f.beat, bass: f.bass, sun: f.glow, grid: f.glow2)
                VStack(spacing: size * 0.35) {
                    if m.isGap {
                        GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: size * 0.26)
                    } else {
                        FlowLayout(spacing: size * 0.32, lineSpacing: size * 0.1, align: .center) {
                            ForEach(Array(m.words.enumerated()), id: \.offset) { k, w in
                                tube(w.uppercased(), index: k, size: size)
                            }
                        }
                    }
                    Text(f.text(m.line + 1).uppercased())
                        .font(f.font.font(size * 0.3, weight: .bold))
                        .foregroundStyle(.clear)
                        .overlay(Text(f.text(m.line + 1).uppercased())
                            .font(f.font.font(size * 0.3, weight: .bold))
                            .foregroundStyle(f.glow2.opacity(0.6)))
                        .shadow(color: f.glow2.opacity(0.6), radius: 6)
                        .lineLimit(1)
                }
                .padding(.horizontal, 80)
                .offset(y: -geo.size.height * 0.14)
            }
        }
    }

    private func tube(_ word: String, index k: Int, size: CGFloat) -> some View {
        let m = f.moment
        let isCurrent = k == m.word
        let on = k < m.word || isCurrent
        // Tubes flicker for the first moment after they switch on.
        let flickering = isCurrent && m.wordProgress * m.wordDuration < 0.14
        let flicker: Double = flickering ? (sin(f.wallTime * 95) > 0 ? 1 : 0.3) : 1
        let glow = f.glow
        let pulse = CGFloat(isCurrent ? 1 : 0.55) * f.beat * CGFloat(f.punch)
        return Text(word)
            .font(f.font.font(size, weight: .heavy))
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.1))
            .shadow(color: on ? glow : .clear, radius: 3)
            .shadow(color: on ? glow : glow.opacity(0.08), radius: 12 + pulse * 18)
            .shadow(color: on ? glow.opacity(0.7) : .clear, radius: 36)
            .opacity(on ? flicker * (isCurrent ? 1 : 0.85) : 1)
            .fixedSize()
    }
}

/// Retro sun and a perspective grid scrolling toward you.
struct SynthScene: View {
    let time: Double
    let beat: CGFloat
    let bass: CGFloat
    let sun: Color
    let grid: Color

    var body: some View {
        Canvas { ctx, size in
            let horizon = size.height * 0.62
            let r = size.height * (0.2 + 0.03 * bass)
            let center = CGPoint(x: size.width / 2, y: horizon - r * 0.35)
            let sunRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            ctx.drawLayer { layer in
                layer.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: horizon)))
                layer.fill(Path(ellipseIn: sunRect),
                           with: .linearGradient(Gradient(colors: [sun, .pink, .purple]),
                                                 startPoint: CGPoint(x: center.x, y: sunRect.minY),
                                                 endPoint: CGPoint(x: center.x, y: sunRect.maxY)))
                for i in 0..<6 {
                    let y = center.y + CGFloat(i) * r * 0.16
                    layer.fill(Path(CGRect(x: sunRect.minX, y: y, width: sunRect.width, height: r * 0.035 * CGFloat(i + 1))),
                               with: .color(.black))
                }
            }
            let lineColor = grid.opacity(0.7)
            for i in -12...12 {
                var p = Path()
                p.move(to: CGPoint(x: size.width / 2 + CGFloat(i) * 14, y: horizon))
                p.addLine(to: CGPoint(x: size.width / 2 + CGFloat(i) * size.width * 0.18, y: size.height))
                ctx.stroke(p, with: .color(lineColor), lineWidth: 1.2)
            }
            let scroll = (time * 0.6).truncatingRemainder(dividingBy: 1)
            for i in 0..<14 {
                let z = (Double(i) + scroll) / 14
                let y = horizon + CGFloat(z * z) * (size.height - horizon)
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(lineColor.opacity(0.3 + 0.7 * z)), lineWidth: 1 + CGFloat(z) * 1.5 + beat)
            }
        }
        .blendMode(.screen)
        .opacity(0.85)
    }
}

// MARK: - Echo: sung lines leave fading copies that drift away, like a delay made visible

struct EchoLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let size = f.size * 1.05
        let drift = CGFloat(min(3, m.secondsIntoLine)) * 6
        ZStack {
            // Earlier lines, each a fainter repeat drifting up and outward.
            ForEach(1...3, id: \.self) { k in
                let i = m.line - k
                if i >= 0 {
                    let side: CGFloat = k % 2 == 0 ? 1 : -1
                    Text(f.text(i))
                        .font(f.font.font(size * (1 - CGFloat(k) * 0.12), weight: .heavy))
                        .foregroundStyle((k % 2 == 0 ? f.glow2 : f.glow).opacity(0.6 / Double(k)))
                        .blur(radius: CGFloat(k) * 1.8)
                        .offset(x: side * CGFloat(k) * 26, y: -size * (0.75 + 1.25 * CGFloat(k)) - drift * CGFloat(k))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                }
            }

            if m.isGap {
                GapDots(progress: m.gapProgress, beat: f.beat, color: f.colors.highlight, size: size * 0.28)
            } else {
                let line = FlowLayout(spacing: size * 0.26, lineSpacing: size * 0.08, align: .center) {
                    ForEach(Array(m.words.enumerated()), id: \.offset) { k, w in
                        FilledWord(word: w, fill: m.fill(k), font: f.font.font(size, weight: .heavy),
                                   base: f.colors.secondary, lit: f.colors.text,
                                   glow: f.glow, glowAmount: k == m.word ? 0.5 : 0,
                                   lift: 3, held: k == m.word ? m.heldAmount : 0, softness: f.softness)
                    }
                }
                // Delay taps: two ghost copies that kick outward on the beat.
                let tap = (2 + 14 * f.beat * CGFloat(f.punch)) * (f.reduceMotion ? 0 : 1)
                line.colorMultiply(f.glow).opacity(0.22 * Double(0.3 + f.beat)).offset(x: tap, y: tap * 0.5).blendMode(.screen)
                line.colorMultiply(f.glow2).opacity(0.14 * Double(0.3 + f.beat)).offset(x: -tap * 1.6, y: -tap * 0.8).blendMode(.screen)
                line
            }
        }
        .padding(.horizontal, 100)
        .offset(y: f.size * 1.1)
    }
}
