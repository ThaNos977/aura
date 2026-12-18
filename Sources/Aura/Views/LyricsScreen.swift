import SwiftUI

/// Everything a lyric look needs for one frame.
struct LyricFrame {
    let lines: [LyricLine]
    let moment: LyricMoment
    let colors: LyricColors
    let font: LyricFont
    let size: CGFloat
    let beat: CGFloat        // 0...1 pulse on the beat
    let bass: CGFloat        // 0...1
    let time: Double         // wall-clock seconds, for ambient motion
    let title: String
    let artist: String
    var stageTime: Double = 0      // stage clock: slows while paused, follows mood speed
    var punch: Double = 0.5        // how hard the mood hits (0...1)
    var softness: Double = 0.1     // word-fill edge: soft for calm songs, crisp for energetic
    var seed: Int = 0              // per song, so each song keeps its own layouts
    var reduceMotion = false
    /// Vivid album + mood colors for decoration (grids, echoes, bars). Not for reading text.
    var glow: Color = .purple
    var glow2: Color = .cyan
    var wallTime: Double { time }

    func text(_ i: Int) -> String { i >= 0 && i < lines.count ? lines[i].text : "" }
}

/// Full lyrics experience: status states, then the chosen look, updated every frame.
struct LyricsScreen: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var mood: MoodEngine
    @EnvironmentObject private var director: StageDirector

    /// Away mode passes a smaller size.
    var sizeScale: CGFloat = 1

    var body: some View {
        ZStack {
            switch nowPlaying.lyricsStatus {
            case .loading:
                // The song landing shows the title meanwhile; only show a spinner if loading is slow.
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    ProgressView().controlSize(.large).opacity(director.elapsed() > 2.5 ? 1 : 0)
                }
                .transition(.opacity)
            case .none, .notFound:
                notice("No lyrics found for this song", icon: "text.badge.xmark")
                    .transition(.opacity)
            case .instrumental:
                notice("Instrumental", icon: "music.note")
                    .transition(.opacity)
            case .plain:
                PlainLyrics(lines: nowPlaying.lyrics, font: settings.lyricFont, size: settings.lyricsSize * 0.5 * sizeScale)
                    .transition(.liftBlur)
            case .synced:
                GeometryReader { geo in
                // Type scales with the space it has: a small window gets smaller lyrics.
                let fit = min(1.25, max(0.55, min(geo.size.width / 1300, geo.size.height / 620)))
                TimelineView(.animation(minimumInterval: settings.isSavingPower ? 1.0 / 60 : nil)) { context in
                    let frame = makeFrame(date: context.date, fit: fit)
                    let now = CACurrentMediaTime()
                    // New song: lyrics rise into place as the title clears.
                    let enter: Double = director.sameAlbum ? director.phase(0.2, 0.7, now: now) : director.phase(1.1, 1.7, now: now)
                    let seekBlur = max(0, 1 - (now - director.seekAt) / 0.45)
                    LyricsStage(frame: frame, look: settings.lyricsLook)
                        .opacity(enter)
                        .offset(y: CGFloat(1 - enter) * 26)
                        .blur(radius: CGFloat(1 - enter) * 10 + CGFloat(seekBlur) * 9)
                }
                }
                .transition(.liftBlur)
            }
        }
        .animation(.easeOut(duration: 0.35), value: nowPlaying.lyricsStatus)
    }

    private func makeFrame(date: Date, fit: CGFloat) -> LyricFrame {
        let t = nowPlaying.progressSeconds + settings.lyricsOffset
        let snap = audio.snapshot()
        let m = mood.snapshot()
        let speed = director.speedNow
        let stage = ColorEngine.stage(palette: nowPlaying.palette, mood: m, moodMix: max(0.35, settings.moodMix))
        return LyricFrame(
            lines: nowPlaying.lyrics,
            moment: LyricTiming.moment(lines: nowPlaying.lyrics, at: t),
            colors: settings.lyricColors(palette: nowPlaying.palette, mood: m),
            font: settings.lyricFont,
            size: settings.lyricsSize * sizeScale * fit,
            beat: CGFloat(snap.beatPulse) * CGFloat(speed),
            bass: CGFloat(snap.bass) * CGFloat(speed),
            time: date.timeIntervalSinceReferenceDate,
            title: nowPlaying.title,
            artist: nowPlaying.artist,
            stageTime: director.stageTime() * m.speed,
            punch: m.punch,
            softness: 0.05 + (1 - m.punch) * 0.12,
            seed: LyricTiming.seed(nowPlaying.trackID ?? nowPlaying.title),
            reduceMotion: director.reduceMotion,
            glow: Color(nsColor: ColorEngine.vivid(stage.0)),
            glow2: Color(nsColor: ColorEngine.vivid(stage.1)))
    }

    private func notice(_ text: String, icon: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44))
            Text(text).font(.title2.weight(.semibold))
        }
        .foregroundStyle(.white.opacity(0.6))
    }
}

/// Picks the look (Mix rotates looks every 6 lines).
struct LyricsStage: View {
    let frame: LyricFrame
    let look: LyricsLook

    var body: some View {
        let active: LyricsLook = look == .mix
            ? LyricsLook.mixable[(max(0, frame.moment.line) / 6) % LyricsLook.mixable.count]
            : look
        GeometryReader { geo in
            Group {
                switch active {
                case .stage: StageLook(f: frame)
                case .poster: PosterLook(f: frame)
                case .liquid: LiquidLook(f: frame)
                case .neon: NeonSynthLook(f: frame)
                case .echo: EchoLook(f: frame)
                case .focus, .mix: FocusLook(f: frame)
                case .depth: DepthLook(f: frame)
                case .constellation: ConstellationLook(f: frame)
                case .kinetic: KineticLook(f: frame)
                case .messages: MessagesLook(f: frame)
                case .stack: StackLook(f: frame)
                case .code: CodeLook(f: frame)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .id(active)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.8), value: active)
    }
}

// MARK: - Shared pieces

/// A line where sung words light up in the highlight color, the current word glows, the rest wait dimmed.
struct SungLine: View {
    let f: LyricFrame
    let size: CGFloat
    var alignment: TextAlignment = .center

    var body: some View {
        let words = f.moment.words
        var text = Text("")
        for (i, w) in words.enumerated() {
            let color: Color
            if i < f.moment.word { color = f.colors.text }
            else if i == f.moment.word { color = f.colors.highlight }
            else { color = f.colors.secondary }
            text = text + Text(w + (i < words.count - 1 ? " " : "")).foregroundColor(color)
        }
        return text
            .font(f.font.font(size, weight: .heavy))
            .multilineTextAlignment(alignment)
            .shadow(color: f.colors.highlight.opacity(0.35 + 0.4 * Double(f.beat)), radius: 18)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct BeatDots: View {
    let pulse: CGFloat
    var color: Color = .white

    var body: some View {
        HStack(spacing: 22) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(color.opacity(0.85))
                    .frame(width: 16, height: 16)
                    .scaleEffect(1 + pulse * (0.6 - CGFloat(i) * 0.15))
            }
        }
    }
}

// MARK: - Focus: one big line, previous above, next below

private struct FocusLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let enter = min(1, m.secondsIntoLine / 0.45)
        VStack(spacing: f.size * 0.5) {
            Text(f.text(m.line - 1))
                .font(f.font.font(f.size * 0.42, weight: .bold))
                .foregroundStyle(f.colors.secondary.opacity(0.6))
                .blur(radius: 1.5)
                .lineLimit(2)
            Group {
                if m.isGap {
                    BeatDots(pulse: f.beat, color: f.colors.highlight)
                } else {
                    SungLine(f: f, size: f.size)
                        .scaleEffect(1 + f.beat * 0.03)
                }
            }
            .frame(minHeight: f.size * 2.4)
            .offset(y: (1 - enter) * 50)
            .blur(radius: (1 - enter) * 12)
            .opacity(enter)
            Text(f.text(m.line + 1))
                .font(f.font.font(f.size * 0.42, weight: .bold))
                .foregroundStyle(f.colors.secondary)
                .lineLimit(2)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 80)
    }
}

// MARK: - Depth: lines float at different depths; the current one surfaces

private struct DepthLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let enter = min(1, m.secondsIntoLine / 0.6)
        ZStack {
            ForEach(-3...3, id: \.self) { k in
                let index = m.line + k
                if index >= 0, index < f.lines.count, k != 0 {
                    let depth = CGFloat(abs(k))
                    Text(f.lines[index].text)
                        .font(f.font.font(f.size * (0.75 - depth * 0.08), weight: .bold))
                        .foregroundStyle(f.colors.secondary.opacity(Double(0.55 - depth * 0.12)))
                        .blur(radius: depth * 2.2)
                        .scaleEffect(1 - depth * 0.06)
                        .offset(y: (CGFloat(k) - (1 - enter) * 1) * f.size * 1.15)
                        .multilineTextAlignment(.center)
                }
            }
            Group {
                if m.isGap { BeatDots(pulse: f.beat, color: f.colors.highlight) }
                else { SungLine(f: f, size: f.size) }
            }
            .offset(y: (1 - enter) * f.size * 1.15)
            .scaleEffect(0.92 + 0.08 * enter + f.beat * 0.02)
        }
        .padding(.horizontal, 90)
    }
}

// MARK: - Constellation: words become stars joined by lines

private struct ConstellationLook: View {
    let f: LyricFrame

    private struct Star: Identifiable {
        let id: String
        let text: String
        let point: CGPoint
        let state: Int        // 0 old line, 1 sung, 2 current, 3 upcoming
        let line: Int
    }

    var body: some View {
        GeometryReader { geo in
            let stars = layout(in: geo.size)
            ZStack {
                Canvas { ctx, _ in
                    // Lines between consecutive words of each line.
                    for line in Set(stars.map(\.line)) {
                        let pts = stars.filter { $0.line == line }
                        guard pts.count > 1 else { continue }
                        for i in 1..<pts.count {
                            let a = pts[i - 1], b = pts[i]
                            if b.state == 3 { continue }
                            var end = b.point
                            if b.state == 2 {
                                let p = CGFloat(min(1, f.moment.wordProgress * 2.5))
                                end = CGPoint(x: a.point.x + (b.point.x - a.point.x) * p,
                                              y: a.point.y + (b.point.y - a.point.y) * p)
                            }
                            var path = Path()
                            path.move(to: a.point)
                            path.addLine(to: end)
                            let opacity = a.state == 0 ? 0.18 : 0.55
                            ctx.stroke(path, with: .color(.white.opacity(opacity)), lineWidth: a.state == 0 ? 0.8 : 1.3)
                        }
                    }
                    // Twinkling star at each word.
                    for s in stars where s.state != 3 {
                        let tw = 0.6 + 0.4 * sin(f.time * 2.3 + Double(s.point.x) * 0.05)
                        let r: CGFloat = s.state == 2 ? 8 + f.beat * 7 : (s.state == 1 ? 4 : 2.5)
                        if s.state == 2 {
                            let halo = CGRect(x: s.point.x - r * 2.2, y: s.point.y - r * 2.2, width: r * 4.4, height: r * 4.4)
                            ctx.fill(Path(ellipseIn: halo), with: .color(f.colors.highlight.opacity(0.22 + 0.18 * Double(f.beat))))
                        }
                        ctx.fill(sparkle(at: s.point, r: r * CGFloat(tw)),
                                 with: .color(s.state == 2 ? f.colors.highlight : .white.opacity(s.state == 0 ? 0.35 : 0.85)))
                    }
                }
                ForEach(stars.filter { $0.state != 3 }) { s in
                    Text(s.text)
                        .font(f.font.font(fontSize(for: s.state), weight: s.state == 2 ? .heavy : .semibold))
                        .foregroundStyle(color(for: s.state))
                        .shadow(color: s.state == 2 ? f.colors.highlight.opacity(0.8) : .clear, radius: 20)
                        .scaleEffect(s.state == 2 ? 1 + f.beat * 0.08 : 1)
                        .position(x: s.point.x, y: s.point.y - fontSize(for: s.state) * 0.75)
                }
            }
        }
    }

    private func fontSize(for state: Int) -> CGFloat {
        switch state {
        case 2: return f.size * 1.15
        case 1: return f.size * 0.42
        default: return f.size * 0.28
        }
    }

    private func color(for state: Int) -> Color {
        switch state {
        case 2: return f.colors.highlight
        case 1: return f.colors.text.opacity(0.85)
        default: return f.colors.secondary.opacity(0.5)
        }
    }

    private func layout(in size: CGSize) -> [Star] {
        var stars: [Star] = []
        let m = f.moment
        guard m.line >= 0 else { return [] }
        let margin = CGSize(width: size.width * 0.1, height: size.height * 0.14)
        for line in max(0, m.line - 2)...m.line {
            let words = LyricTiming.words(f.lines[line].text)
            for (w, word) in words.enumerated() {
                // Each line wanders across the sky along its own gentle path.
                let x = margin.width + (size.width - 2 * margin.width)
                    * (Double(w) + 0.5 + 0.35 * (LyricTiming.hash01(line, w, 1) - 0.5)) / Double(max(1, words.count))
                let wave = sin(Double(w) * 1.7 + Double(line)) * 0.18
                let y = margin.height + (size.height - 2 * margin.height)
                    * min(0.95, max(0.05, LyricTiming.hash01(line, 0, 7) * 0.6 + 0.2 + wave
                                    + (LyricTiming.hash01(line, w, 3) - 0.5) * 0.25))
                let state: Int
                if line < m.line { state = 0 }
                else if w < m.word { state = 1 }
                else if w == m.word { state = 2 }
                else { state = 3 }
                stars.append(Star(id: "\(line)-\(w)", text: word, point: CGPoint(x: x, y: y), state: state, line: line))
            }
        }
        return stars
    }

    private func sparkle(at p: CGPoint, r: CGFloat) -> Path {
        var path = Path()
        let k = r * 0.22
        path.move(to: CGPoint(x: p.x, y: p.y - r))
        path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + k, y: p.y - k))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x + k, y: p.y + k))
        path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - k, y: p.y + k))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x - k, y: p.y - k))
        return path
    }
}

// MARK: - 3D Kinetic: the current word in huge extruded type that swings in, with expressive emojis

private enum LyricEmoji {
    private static let map: [(String, String)] = [
        ("love", "🧡"), ("heart", "❤️"), ("broken", "💔"), ("baby", "🫶"),
        ("time", "🕒"), ("hour", "🕒"), ("minute", "🕒"), ("ready", "🕒"), ("wait", "⏳"),
        ("eye", "👁️"), ("eyes", "👁️"), ("look", "👀"), ("see", "👁️"), ("show", "👁️"),
        ("open", "🔓"), ("lock", "🔒"), ("key", "🗝️"),
        ("fire", "🔥"), ("burn", "🔥"), ("hot", "🔥"), ("lit", "🔥"),
        ("star", "✨"), ("stars", "✨"), ("shine", "✨"), ("flash", "⚡"), ("light", "✨"),
        ("night", "🌙"), ("moon", "🌙"), ("midnight", "🌙"), ("late", "🌙"),
        ("money", "💸"), ("cash", "💸"), ("pay", "💳"), ("gold", "🪙"), ("diamond", "💎"),
        ("car", "🚗"), ("drive", "🚗"), ("ride", "🏎️"), ("fast", "💨"),
        ("phone", "📱"), ("ring", "📞"), ("call", "📞"),
        ("cry", "💧"), ("tears", "💧"), ("rain", "🌧️"),
        ("crown", "👑"), ("king", "👑"), ("queen", "👑"),
        ("fly", "🦋"), ("wings", "🪽"), ("sky", "☁️"), ("high", "🚀"),
        ("party", "🪩"), ("dance", "🪩"), ("music", "🎵"), ("song", "🎶"),
        ("sun", "☀️"), ("dream", "💭"), ("sleep", "😴"), ("world", "🌍"),
    ]

    static func emoji(for word: String) -> String? {
        let clean = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard !clean.isEmpty else { return nil }
        return map.first { clean == $0.0 }?.1
    }
}

private struct KineticLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        ZStack {
            if m.isGap {
                BeatDots(pulse: f.beat, color: f.colors.highlight)
            } else {
                let word = m.words[max(0, min(m.word, m.words.count - 1))]
                let emoji = LyricEmoji.emoji(for: word)
                let enter = min(1, m.wordProgress * 3)
                let swing = (1 - enter) * 65 * (m.word.isMultiple(of: 2) ? 1 : -1)
                HStack(spacing: f.size * 0.35) {
                    ZStack {
                        // Extrusion: stacked copies fading into depth.
                        ForEach((1...9).reversed(), id: \.self) { k in
                            Text(word)
                                .font(f.font.font(f.size * 2.1, weight: .black))
                                .foregroundStyle(f.colors.accent.opacity(0.12 + 0.05 * Double(9 - k)))
                                .offset(x: CGFloat(k) * 2.5, y: CGFloat(k) * 4.5)
                        }
                        Text(word)
                            .font(f.font.font(f.size * 2.1, weight: .black))
                            .foregroundStyle(
                                LinearGradient(colors: [f.colors.text, f.colors.highlight],
                                               startPoint: .top, endPoint: .bottom))
                            .shadow(color: f.colors.highlight.opacity(0.6), radius: 24)
                    }
                    if let emoji {
                        Text(emoji)
                            .font(.system(size: f.size * 1.45))
                            .rotationEffect(.degrees(Double(m.word.isMultiple(of: 2) ? -8 : 8) + Double(f.beat) * 6))
                            .scaleEffect(0.85 + 0.15 * enter + f.beat * 0.12)
                            .shadow(color: f.colors.highlight.opacity(0.45), radius: 18)
                    }
                }
                .rotation3DEffect(.degrees(swing), axis: (x: 0.3, y: 1, z: 0), perspective: 0.5)
                .scaleEffect((0.6 + 0.4 * enter) * (1 + f.beat * 0.07))
                .opacity(enter)

                // Next word waits underneath, the line so far floats above.
                VStack {
                    Text(m.words.prefix(m.word).joined(separator: " "))
                        .font(f.font.font(f.size * 0.4, weight: .semibold))
                        .foregroundStyle(f.colors.secondary)
                        .lineLimit(1)
                    Spacer()
                    if m.word + 1 < m.words.count {
                        Text(m.words[m.word + 1])
                            .font(f.font.font(f.size * 0.7, weight: .heavy))
                            .foregroundStyle(f.colors.accent.opacity(0.85))
                            .rotation3DEffect(.degrees(25), axis: (x: 1, y: 0, z: 0))
                    }
                }
                .padding(.vertical, f.size * 0.9)
            }
        }
        .padding(.horizontal, 40)
    }
}

// MARK: - Messages: each line arrives as a chat bubble or a card

private struct MessagesLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            ForEach(Array(max(0, m.line - 4)...max(0, m.line)), id: \.self) { i in
                if m.line >= 0 {
                    bubble(for: i)
                }
            }
            if m.line + 1 < f.lines.count, m.lineProgress > 0.85 {
                TypingIndicator(time: f.time, incoming: !(m.line + 1).isMultiple(of: 2))
            }
        }
        .padding(.horizontal, 90)
        .padding(.vertical, 40)
        .frame(maxWidth: 900)
    }

    @ViewBuilder
    private func bubble(for i: Int) -> some View {
        let isCurrent = i == f.moment.line
        let text = isCurrent ? f.moment.words.prefix(f.moment.word + 1).joined(separator: " ") : f.text(i)
        let enter = isCurrent ? min(1, f.moment.secondsIntoLine / 0.35) : 1
        let outgoing = i.isMultiple(of: 2)
        Group {
            if text.isEmpty {
                EmptyView()
            } else if i % 7 == 3 {
                PlaceCard(text: text, subtitle: f.artist, lineIndex: i, seed: f.seed, colors: f.colors, font: f.font, size: f.size)
            } else if i % 7 == 5 {
                PayCard(text: text, artist: f.artist, colors: f.colors, font: f.font, size: f.size)
            } else {
                let isGreen = i % 5 == 0 && outgoing
                Text(text)
                    .font(f.font.font(f.size * 0.42, weight: .medium))
                    .foregroundStyle(outgoing ? Color.white : f.colors.text)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(isGreen
                                  ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#34C759"), Color(hex: "#28A745")],
                                                                 startPoint: .top, endPoint: .bottom))
                                  : (outgoing
                                     ? AnyShapeStyle(LinearGradient(colors: [Color(hex: "#2F8CFF"), Color(hex: "#0A6CFF")],
                                                                    startPoint: .top, endPoint: .bottom))
                                     : AnyShapeStyle(Color.white.opacity(0.16)))))
                    .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
            }
        }
        .opacity(isCurrent ? 1 : 0.75)
        .scaleEffect(0.7 + 0.3 * enter, anchor: outgoing ? .bottomTrailing : .bottomLeading)
        .opacity(enter)
    }
}

private struct TypingIndicator: View {
    let time: Double
    let incoming: Bool

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(.white.opacity(0.75)).frame(width: 8, height: 8)
                    .offset(y: -3 * sin(time * 8 - Double(i) * 0.8))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(Capsule().fill(.white.opacity(0.14)))
        .frame(maxWidth: .infinity, alignment: incoming ? .leading : .trailing)
    }
}

private struct PlaceCard: View {
    let text: String
    let subtitle: String
    let lineIndex: Int
    let seed: Int
    let colors: LyricColors
    let font: LyricFont
    let size: CGFloat

    private static let places = [
        "Shibuya Crossing, Tokyo",
        "Brooklyn Bridge, New York",
        "Marina Bay, Singapore",
        "Sunset Blvd, Los Angeles",
        "Abbey Road, London",
    ]

    var body: some View {
        let place = Self.places[abs(seed &+ lineIndex) % Self.places.count]
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [colors.accent.opacity(0.45), colors.highlight.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                // Stylised Apple Maps street grid with a location pin.
                Canvas { ctx, sz in
                    for i in 0..<6 {
                        var p = Path()
                        p.move(to: CGPoint(x: CGFloat(i) * sz.width / 5, y: 0))
                        p.addLine(to: CGPoint(x: CGFloat(i) * sz.width / 5 - 30, y: sz.height))
                        ctx.stroke(p, with: .color(.white.opacity(0.16)), lineWidth: 2)
                    }
                    var h = Path()
                    h.move(to: CGPoint(x: 0, y: sz.height * 0.6))
                    h.addLine(to: CGPoint(x: sz.width, y: sz.height * 0.4))
                    ctx.stroke(h, with: .color(.white.opacity(0.28)), lineWidth: 5)
                }
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white, .red)
                    .shadow(color: .black.opacity(0.4), radius: 6)
            }
            .frame(height: 82)
            VStack(alignment: .leading, spacing: 4) {
                Label(place, systemImage: "location.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Text(text).font(font.font(size * 0.36, weight: .bold)).foregroundStyle(.white)
                Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            .padding(12)
        }
        .frame(width: 360)
        .background(Color.black.opacity(0.62))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.14)))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PayCard: View {
    let text: String
    let artist: String
    let colors: LyricColors
    let font: LyricFont
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Pay", systemImage: "applelogo")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                    Text("Done").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(.white.opacity(0.12)))
            }
            Text("Pay \(artist.isEmpty ? "Artist" : artist)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.6))
            Text(text)
                .font(font.font(size * 0.38, weight: .bold))
                .foregroundStyle(.white)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.09)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(colors.highlight.opacity(0.35)))
        .shadow(color: colors.highlight.opacity(0.25), radius: 20)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// MARK: - Word Stack: big words pile up as they're sung

private struct StackLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let shown = m.isGap ? [] : Array(m.words.prefix(m.word + 1).suffix(5))
        let offset = max(0, m.word + 1 - shown.count)
        VStack(alignment: .leading, spacing: -f.size * 0.18) {
            ForEach(Array(shown.enumerated()), id: \.offset) { idx, word in
                let index = offset + idx
                let isCurrent = index == m.word
                let pop = isCurrent ? min(1, m.wordProgress * 4) : 1
                Text(word.lowercased())
                    .font(f.font.font(f.size * (isCurrent ? 1.7 : 1.2), weight: .black))
                    .italic(index % 3 == 1)
                    .foregroundStyle(stackColor(index))
                    .shadow(color: stackColor(index).opacity(isCurrent ? 0.7 : 0.2), radius: 18)
                    .rotationEffect(.degrees((LyricTiming.hash01(m.line, index, 5) - 0.5) * 8))
                    .scaleEffect(0.5 + 0.5 * pop + (isCurrent ? f.beat * 0.06 : 0), anchor: .leading)
                    .offset(x: CGFloat(LyricTiming.hash01(m.line, index, 9)) * f.size * 1.2)
                    .opacity(pop)
            }
            if m.isGap { BeatDots(pulse: f.beat, color: f.colors.highlight) }
        }
        .padding(.horizontal, 80)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stackColor(_ i: Int) -> Color {
        switch i % 3 {
        case 0: return f.colors.highlight
        case 1: return f.colors.text
        default: return f.colors.accent
        }
    }
}

// MARK: - Code: lyrics type themselves into an editor window

private struct CodeLook: View {
    let f: LyricFrame

    var body: some View {
        let m = f.moment
        let first = max(0, m.line - 9)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: "#FF5F57")).frame(width: 12, height: 12)
                Circle().fill(Color(hex: "#FEBC2E")).frame(width: 12, height: 12)
                Circle().fill(Color(hex: "#28C840")).frame(width: 12, height: 12)
                Spacer()
                Text(fileName).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
            .padding(12)
            .background(Color.white.opacity(0.06))

            VStack(alignment: .leading, spacing: 6) {
                if m.line >= 0 {
                    ForEach(first...m.line, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 18) {
                            Text("\(i + 1)").foregroundStyle(.white.opacity(0.25)).frame(width: 34, alignment: .trailing)
                            codeLine(i)
                        }
                    }
                }
            }
            .font(.system(size: f.size * 0.4, weight: .regular, design: .monospaced))
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(hex: "#15161C").opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.6), radius: 40)
        .frame(maxWidth: 980)
        .padding(60)
    }

    private var fileName: String {
        let base = f.title.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "_")
        return (base.isEmpty ? "now_playing" : base) + ".lyrics"
    }

    private func codeLine(_ i: Int) -> Text {
        let full = f.text(i)
        let isCurrent = i == f.moment.line
        let chars = isCurrent ? Int(Double(full.count) * min(1, f.moment.lineProgress * 1.15)) : full.count
        let shown = String(full.prefix(chars))
        let words = LyricTiming.words(shown)
        var text = Text("")
        for (k, w) in words.enumerated() {
            let color: Color
            if k == 0 { color = Color(hex: "#FF7AB2") }                       // keyword
            else if w.first?.isUppercase == true { color = Color(hex: "#5DD8FF") } // type
            else if w.contains("'") || w.contains("\"") { color = Color(hex: "#FC6A5D") } // string
            else if k % 4 == 2 { color = Color(hex: "#D0BF69") }               // number-ish
            else { color = .white.opacity(isCurrent ? 0.95 : 0.65) }
            text = text + Text(w + " ").foregroundColor(color)
        }
        if full.isEmpty { text = Text("// ♪").foregroundColor(Color(hex: "#6C7986")) }
        if isCurrent {
            let blink = sin(f.time * 7) > 0
            text = text + Text("▍").foregroundColor(f.colors.highlight.opacity(blink ? 1 : 0))
        }
        return text
    }
}

// MARK: - Unsynced lyrics

private struct PlainLyrics: View {
    let lines: [LyricLine]
    let font: LyricFont
    let size: Double

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                Text("These lyrics aren't time-synced").font(.callout).foregroundStyle(.secondary).padding(.bottom, 20)
                ForEach(lines) { line in
                    Text(line.text)
                        .font(font.font(size, weight: .bold))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.vertical, 120)
            .padding(.horizontal, 160)
        }
    }
}
