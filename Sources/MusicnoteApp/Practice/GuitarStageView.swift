import MusicnoteCore
import MusicnotePractice
import SwiftUI

/// The guitar stage: the tab scrolls left past a fixed play line, and under it a stretch of
/// the neck twelve frets long follows the hand. A note sounding lights in the same amber on
/// the tab and on the fretboard; everything else stays grey. Drawn every frame from the
/// engine's clock, like the piano stage.
struct GuitarStageView: View {
    var session: PracticeSessionModel
    var guitar: GuitarPractice
    var palette: PracticePalette
    var visualOffset: Double = 0
    var playing: Bool

    /// Where the neck window is, eased toward where it should be.
    @ViewState private var neck = NeckState()

    var body: some View {
        let redraw = session.redraw
        TimelineView(.animation(paused: !playing)) { timeline in
            let frame = timeline.date
            Canvas(opaque: true) { ctx, size in
                _ = frame; _ = redraw
                draw(&ctx, size)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onEnded { v in tap(v) })
        .accessibilityLabel("六线谱和指板")
    }

    // MARK: Geometry

    private static let names = ["e", "B", "G", "D", "A", "E"]
    private static let tabStringGap: CGFloat = 30
    private static let playheadFraction: CGFloat = 0.29
    private static let wood = Color(.sRGB, red: 0x22 / 255, green: 0x1E / 255, blue: 0x1A / 255)
    private static let woodLow = Color(.sRGB, red: 0x1A / 255, green: 0x17 / 255, blue: 0x14 / 255)
    private static let nickel = Color(.sRGB, red: 0xA3 / 255, green: 0x9D / 255, blue: 0x92 / 255)
    private static let bone = Color(.sRGB, red: 0xE9 / 255, green: 0xE3 / 255, blue: 0xD6 / 255)
    private static let steel = Color(.sRGB, red: 0xD8 / 255, green: 0xD1 / 255, blue: 0xC4 / 255)
    private static let mono = Font.system(size: 17, weight: .medium, design: .monospaced)

    private struct Layout {
        var size: CGSize
        var tabTop: CGFloat
        var neckTop: CGFloat
        var neckGap: CGFloat
        var playheadX: CGFloat
        var pxPerUs: Double
        var nowUs: Int64
        var nutX: CGFloat { 88 }
        var windowX: CGFloat { 176 }
        var windowWidth: CGFloat { size.width - windowX - 40 }
        var neckHeight: CGFloat { neckGap * 5 + 44 }
        func tabY(_ string: Int) -> CGFloat { tabTop + CGFloat(string - 1) * GuitarStageView.tabStringGap }
        func neckY(_ string: Int) -> CGFloat { neckTop + 22 + CGFloat(string - 1) * neckGap }
        func x(_ us: Int64) -> CGFloat { playheadX + CGFloat(Double(us - nowUs) * pxPerUs) }
    }

    private func layout(_ size: CGSize) -> Layout {
        let tabBlock = Self.tabStringGap * 5 + 96
        let neckGap = min(40, max(26, (size.height - tabBlock - 120) / 5))
        let neckHeight = neckGap * 5 + 44
        let free = max(0, size.height - tabBlock - neckHeight - 40)
        let tabTop = 56 + free * 0.3
        return Layout(size: size, tabTop: tabTop, neckTop: tabTop + Self.tabStringGap * 5 + 40 + free * 0.4, neckGap: neckGap,
                      playheadX: max(160, size.width * Self.playheadFraction), pxPerUs: neck.pxPerUs(guitar.notes, bpm: session.bpm),
                      nowUs: session.visualUs(offsetSeconds: visualOffset))
    }

    // MARK: Mouse

    /// A click on the tab moves there (while paused, so the hands can find the place).
    private func tap(_ v: DragGesture.Value) {
        guard hypot(v.translation.width, v.translation.height) < 4 else { return }
        let l = layout(neck.lastSize)
        guard v.location.y < l.neckTop - 16 else { return }
        session.seek(toUs: l.nowUs + Int64(Double(v.location.x - l.playheadX) / l.pxPerUs))
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        neck.lastSize = size
        let l = layout(size)
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.stage))
        let notes = guitar.notes
        let moment = GuitarNeck.moment(notes, atUs: l.nowUs)
        drawTab(&ctx, l, notes: notes, sounding: Set(moment.sounding))
        drawNeck(&ctx, l, notes: notes, moment: moment)
    }

    private func drawTab(_ ctx: inout GraphicsContext, _ l: Layout, notes: [GuitarTabNote], sounding: Set<Int>) {
        let width = l.size.width
        let left: CGFloat = 96
        for s in 1...6 {
            let y = l.tabY(s)
            ctx.draw(Text(Self.names[s - 1]).font(.system(size: 13, design: .monospaced)).foregroundColor(palette.barLabel), at: CGPoint(x: 56, y: y))
            ctx.fill(Path(CGRect(x: left, y: y - 0.5, width: width - left, height: 1)), with: .color(palette.line.opacity(0.12)))
        }
        var clip = ctx
        clip.clip(to: Path(CGRect(x: left, y: 0, width: width - left, height: l.neckTop - 8)))
        let fromUs = l.nowUs - Int64(Double(l.playheadX - left) / l.pxPerUs) - 200_000
        let toUs = l.nowUs + Int64(Double(width - l.playheadX) / l.pxPerUs) + 200_000

        // Bar lines and numbers; the loop's ends.
        for line in session.bars.lines where line.us >= fromUs && line.us <= toUs {
            let x = l.x(line.us)
            clip.fill(Path(CGRect(x: x - 0.75, y: l.tabY(1), width: 1.5, height: l.tabY(6) - l.tabY(1))), with: .color(palette.line.opacity(0.22)))
            clip.draw(Text("\(line.number)").font(.system(size: 12).monospacedDigit()).foregroundColor(palette.barLabel),
                      at: CGPoint(x: x + 6, y: l.tabY(1) - 26), anchor: .leading)
        }
        if session.loopOn, let loop = session.loop {
            for (us, name) in [(loop.lowerBound, "A"), (loop.upperBound, "B")] where us >= fromUs && us <= toUs {
                let x = l.x(us)
                clip.fill(Path(CGRect(x: x - 1, y: l.tabY(1) - 36, width: 2, height: l.tabY(6) - l.tabY(1) + 48)), with: .color(palette.accent.opacity(0.55)))
                clip.draw(Text(name).font(.system(size: 12, weight: .semibold)).foregroundColor(palette.accent),
                          at: CGPoint(x: x + 5, y: l.tabY(1) - 40), anchor: .leading)
            }
        }

        // The play line, under the notes so a fret number on it stays readable.
        clip.fill(Path(CGRect(x: l.playheadX - 1, y: l.tabY(1) - 30, width: 2, height: l.tabY(6) - l.tabY(1) + 54)), with: .color(palette.line.opacity(0.75)))

        // Palm mutes: P.M. over a dashed line across the run of muted notes.
        var pmStart: Int64?, pmEnd: Int64 = 0
        func flushPM() {
            guard let a = pmStart else { return }
            let y = l.tabY(1) - 44
            clip.draw(Text("P.M.").font(.system(size: 11, design: .monospaced)).foregroundColor(palette.secondary), at: CGPoint(x: l.x(a), y: y), anchor: .leading)
            var dash = Path(); dash.move(to: CGPoint(x: l.x(a) + 34, y: y)); dash.addLine(to: CGPoint(x: max(l.x(a) + 40, l.x(pmEnd)), y: y))
            clip.stroke(dash, with: .color(palette.secondary.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            pmStart = nil
        }

        var lastStrum: Int64 = -1_000_000_000
        for (i, n) in notes.enumerated() where n.endUs >= fromUs && n.startUs <= toUs {
            let x = l.x(n.startUs), y = l.tabY(n.string)
            let on = sounding.contains(i)
            let past = !on && n.endUs <= l.nowUs
            let ink = on ? palette.sounding : past ? palette.barLabel.opacity(0.7) : palette.text
            let marks = palette.secondary.opacity(past ? 0.5 : 1)
            let dead = n.techniques.contains(.mute)
            let label = dead ? "×" : n.techniques.contains(.harmonic) ? "<\(n.fret)>" : "\(n.fret)"
            let w = CGFloat(label.count) * 10.5 + 4
            // A held note keeps a line along its string.
            let endX = l.x(n.endUs)
            if !dead, endX - x > 40 {
                clip.fill(Path(roundedRect: CGRect(x: x + w / 2 + 2, y: y - 1.5, width: endX - x - w / 2 - 6, height: 3), cornerRadius: 1.5),
                          with: .color(on ? palette.accent.opacity(0.55) : palette.line.opacity(0.14)))
            }
            if on {
                clip.fill(Path(roundedRect: CGRect(x: x - w / 2 - 5, y: y - 12, width: w + 10, height: 24), cornerRadius: 6), with: .color(palette.accent.opacity(0.18)))
            } else {
                clip.fill(Path(CGRect(x: x - w / 2 - 2, y: y - 10, width: w + 4, height: 20)), with: .color(palette.stage))
            }
            clip.draw(Text(label).font(Self.mono).foregroundColor(ink), at: CGPoint(x: x, y: y))

            for t in n.techniques {
                switch t {
                case .hammer, .pull:
                    let prev = notes[..<i].last { $0.string == n.string && $0.startUs < n.startUs }
                    let px = prev.map { l.x($0.startUs) } ?? x - 40
                    var arc = Path(); arc.move(to: CGPoint(x: px + 6, y: y - 14)); arc.addQuadCurve(to: CGPoint(x: x - 6, y: y - 14), control: CGPoint(x: (px + x) / 2, y: y - 26))
                    clip.stroke(arc, with: .color(marks), lineWidth: 1.2)
                    clip.draw(Text(t == .hammer ? "h" : "p").font(.system(size: 11, design: .monospaced)).foregroundColor(marks), at: CGPoint(x: (px + x) / 2, y: y - 31))
                case .slideUp, .slideDown, .slideIn, .slideOut:
                    let up = t == .slideUp || t == .slideIn
                    let (a, b): (CGFloat, CGFloat) = t == .slideOut ? (x + w / 2 + 4, x + w / 2 + 26) : (x - w / 2 - 26, x - w / 2 - 4)
                    var p = Path(); p.move(to: CGPoint(x: a, y: y + (up ? 6 : -6))); p.addLine(to: CGPoint(x: b, y: y + (up ? -6 : 6)))
                    clip.stroke(p, with: .color(marks), lineWidth: 1.4)
                case .bend:
                    var p = Path(); p.move(to: CGPoint(x: x + w / 2 + 2, y: y)); p.addQuadCurve(to: CGPoint(x: x + w / 2 + 26, y: y - 30), control: CGPoint(x: x + w / 2 + 22, y: y))
                    p.move(to: CGPoint(x: x + w / 2 + 21, y: y - 24)); p.addLine(to: CGPoint(x: x + w / 2 + 26, y: y - 31)); p.addLine(to: CGPoint(x: x + w / 2 + 30, y: y - 24))
                    clip.stroke(p, with: .color(marks), lineWidth: 1.4)
                    clip.draw(Text(bendText(n.bend ?? 2)).font(.system(size: 11)).foregroundColor(marks), at: CGPoint(x: x + w / 2 + 28, y: y - 40))
                case .release:
                    clip.draw(Text("r").font(.system(size: 11, design: .monospaced)).foregroundColor(marks), at: CGPoint(x: x + w / 2 + 10, y: y - 16))
                case .vibrato:
                    var p = Path(); p.move(to: CGPoint(x: x + w / 2 + 2, y: y - 16))
                    for k in 0..<4 { p.addQuadCurve(to: CGPoint(x: x + w / 2 + 10 + CGFloat(k) * 8, y: y - 16), control: CGPoint(x: x + w / 2 + 6 + CGFloat(k) * 8, y: k % 2 == 0 ? y - 21 : y - 11)) }
                    clip.stroke(p, with: .color(marks), lineWidth: 1.3)
                case .strumDown, .strumUp:
                    guard n.startUs - lastStrum > GuitarNeck.strumUs else { break }
                    lastStrum = n.startUs
                    clip.draw(Text(t == .strumDown ? "↓" : "↑").font(.system(size: 12)).foregroundColor(marks), at: CGPoint(x: x, y: l.tabY(6) + 22))
                default: break
                }
            }
            if n.techniques.contains(.palmMute) {
                if pmStart == nil || n.startUs - pmEnd > Int64(session.bars.barUs / 4) { flushPM(); pmStart = n.startUs }
                pmEnd = max(pmEnd, n.startUs)
            }
        }
        flushPM()

    }

    private func bendText(_ semitones: Double) -> String {
        switch semitones {
        case ..<0.75: "¼"
        case ..<1.5: "½"
        case ..<2.5: "全"
        case ..<3.5: "1½"
        default: "2"
        }
    }

    private func drawNeck(_ ctx: inout GraphicsContext, _ l: Layout, notes: [GuitarTabNote], moment: GuitarNeck.Moment) {
        let capo = guitar.capo
        // The window: kept while the next two bars fit in it, eased when it moves.
        let ahead = Int64(session.bars.barUs * 2)
        let target = GuitarNeck.windowStart(frets: GuitarNeck.upcomingFrets(notes, capo: capo, fromUs: l.nowUs, aheadUs: ahead), capo: capo, current: neck.target)
        neck.advance(to: target, animated: playing)
        let ws = neck.start

        let top = l.neckTop, h = l.neckHeight, bottom = top + h
        func fx(_ fret: Double) -> CGFloat { l.windowX + CGFloat(GuitarNeck.x(fret, windowStart: ws)) * l.windowWidth }
        let woodFill = GraphicsContext.Shading.linearGradient(Gradient(colors: [Self.wood, Self.woodLow]), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom))

        // The nut and the open strings, always at the left, broken off from the window.
        ctx.fill(Path(CGRect(x: l.nutX + 8, y: top, width: 40, height: h)), with: woodFill)
        ctx.fill(Path(roundedRect: CGRect(x: l.nutX + 2, y: top - 2, width: 7, height: h + 4), cornerRadius: 2), with: .color(Self.bone))
        ctx.draw(Text(capo > 0 ? "夹 \(capo)" : "0").font(.system(size: 12, design: .monospaced)).foregroundColor(palette.barLabel), at: CGPoint(x: l.nutX - 20, y: bottom + 22))
        for dx: CGFloat in [0, 8] {
            var p = Path(); p.move(to: CGPoint(x: l.nutX + 60 + dx, y: top - 6)); p.addLine(to: CGPoint(x: l.nutX + 54 + dx, y: top + h / 2)); p.addLine(to: CGPoint(x: l.nutX + 60 + dx, y: bottom + 6))
            ctx.stroke(p, with: .color(palette.line.opacity(0.22)), lineWidth: 1.5)
        }

        // The window of the neck.
        var win = ctx
        win.clip(to: Path(CGRect(x: l.windowX - 2, y: top - 4, width: l.windowWidth + 4, height: h + 40)))
        win.fill(Path(CGRect(x: l.windowX, y: top, width: l.windowWidth, height: h)), with: woodFill)
        let first = Int(ws.rounded(.down)), last = min(GuitarNeck.frets, Int((ws + Double(GuitarNeck.windowFrets)).rounded(.up)))
        let mid = top + h / 2
        for n in max(1, first)...max(1, last) {
            let cx = (fx(Double(n - 1)) + fx(Double(n))) / 2
            if [3, 5, 7, 9, 15, 17, 19, 21].contains(n) {
                win.fill(Path(ellipseIn: CGRect(x: cx - 7, y: mid - 7, width: 14, height: 14)), with: .color(Self.bone.opacity(0.13)))
            } else if n == 12 || n == 24 {
                for dy in [-l.neckGap * 1.5, l.neckGap * 1.5] {
                    win.fill(Path(ellipseIn: CGRect(x: cx - 7, y: mid + dy - 7, width: 14, height: 14)), with: .color(Self.bone.opacity(0.13)))
                }
            }
            let labelOn = [5, 7, 9, 12, 15, 17, 19, 21, 24].contains(n)
            win.draw(Text("\(n)").font(.system(size: 12, design: .monospaced)).foregroundColor(labelOn ? palette.secondary : palette.barLabel),
                     at: CGPoint(x: cx, y: bottom + 22))
        }
        for n in first...last {
            win.fill(Path(CGRect(x: fx(Double(n)) - 1.5, y: top, width: 3, height: h)), with: .color(Self.nickel.opacity(0.85)))
        }
        if capo > 0 {
            let x = fx(Double(capo)) - 9
            win.fill(Path(roundedRect: CGRect(x: x - 5, y: top - 6, width: 10, height: h + 12), cornerRadius: 4), with: .color(Self.bone.opacity(0.85)))
        }

        // Strings across both, thicker toward the low E.
        let thick: [CGFloat] = [1, 1.3, 1.7, 2.1, 2.6, 3.1]
        for s in 1...6 {
            let y = l.neckY(s)
            ctx.draw(Text(Self.names[s - 1]).font(.system(size: 13, design: .monospaced)).foregroundColor(palette.barLabel), at: CGPoint(x: 40, y: y))
            let color = Self.steel.opacity(0.55 + Double(s - 1) * 0.05)
            ctx.fill(Path(CGRect(x: l.nutX - 40, y: y - thick[s - 1] / 2, width: 96, height: thick[s - 1])), with: .color(color))
            ctx.fill(Path(CGRect(x: l.nutX + 72, y: y - thick[s - 1] / 2, width: l.size.width - l.nutX - 82, height: thick[s - 1])), with: .color(color))
        }

        // Where the notes are: sounding ones lit, the next two onsets as rings.
        func spot(_ n: GuitarTabNote) -> CGPoint {
            let y = l.neckY(n.string)
            guard n.fret > 0 else {
                // Open (or at the capo): beside the capo when it is in view, else at the nut.
                if capo > 0, Double(capo) > ws, Double(capo) <= ws + Double(GuitarNeck.windowFrets) { return CGPoint(x: fx(Double(capo)) - 24, y: y) }
                return CGPoint(x: l.nutX - 20, y: y)
            }
            let f = Double(n.fret + capo)
            return CGPoint(x: (fx(f - 1) + fx(f)) / 2, y: y)
        }
        for (indices, alpha) in [(moment.afterNext, 0.4), (moment.next, 0.75)] {
            for i in indices {
                let p = spot(notes[i])
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)), with: .color(palette.accent.opacity(alpha)), lineWidth: 2)
            }
        }
        for i in moment.sounding {
            let n = notes[i], p = spot(n)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 15, y: p.y - 15, width: 30, height: 30)), with: .color(palette.sounding))
            let name = n.techniques.contains(.mute) ? "×" : GuitarNeck.noteName(n.pitch)
            ctx.draw(Text(name).font(.system(size: 13, weight: .semibold)).foregroundColor(palette.litLabel), at: p)
        }
    }
}

/// The neck window's position between frames, and the tab's scale for a track.
final class NeckState {
    var target = 0
    var start = 0.0
    var lastSize = CGSize.zero
    private var lastFrame = Date()
    private var scale: (count: Int, bpm: Double, value: Double)?

    func advance(to t: Int, animated: Bool) {
        let now = Date()
        let dt = now.timeIntervalSince(lastFrame)
        lastFrame = now
        target = t
        if !animated || dt > 0.5 { start = Double(t); return }
        start += (Double(t) - start) * min(1, dt / 0.09)
        if abs(start - Double(t)) < 0.005 { start = Double(t) }
    }

    /// An eighth note 60 px wide, wider when the track has faster runs so that two-digit frets
    /// played back to back don't touch.
    func pxPerUs(_ notes: [GuitarTabNote], bpm: Double) -> Double {
        if let s = scale, s.count == notes.count, s.bpm == bpm { return s.value }
        let beatUs = 60_000_000 / max(bpm, 1)
        var onsets: [Int64] = []
        for n in notes where onsets.last.map({ n.startUs - $0 > GuitarNeck.strumUs }) ?? true { onsets.append(n.startUs) }
        var gaps = zip(onsets.dropFirst(), onsets).map { Double($0 - $1) }.sorted()
        if gaps.count > 10 { gaps.removeFirst(gaps.count / 20) }  // a stray flam doesn't set the scale
        let perBeat = max(120.0, min(320.0, 30 * beatUs / max(gaps.first ?? beatUs, 1)))
        let v = perBeat / beatUs
        scale = (notes.count, bpm, v)
        return v
    }
}
