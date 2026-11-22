import AppKit
import MusicnoteCore
import MusicnotePractice
import SwiftUI

/// The stage: notes falling toward the keyboard along the bottom edge. A note reaches the
/// play line as it should be struck and its key lights while it sounds. Drawn every frame
/// from the engine's clock, so the picture stays on the sound at any speed.
struct PracticeStageView: View {
    var session: PracticeSessionModel
    var palette: PracticePalette
    /// Seconds of music between the top of the stage and the play line.
    var lookahead: Double
    /// Keys held on the connected keyboard, each right or wrong (empty when none is connected).
    var pressed: [Int: PracticeJudge.Verdict] = [:]
    /// Moves the picture later (positive) or earlier against the sound, in seconds.
    var visualOffset: Double = 0
    var playing: Bool

    /// What a mouse press on the stage is doing: sounding keys, picking notes by dragging a
    /// box (adding to what was picked when ⇧ was down), or a click not yet moved.
    private enum Press { case keys, box(keeping: Set<Int>), click }
    @ViewState private var press: Press?
    /// The box being dragged, in the stage's coordinates.
    @ViewState private var box: CGRect?
    /// Where the stage is in the window (top-left origin), for the debug driver.
    nonisolated(unsafe) static var debugFrame = CGRect.zero

    var body: some View {
        // Read here so a seek or a new loop redraws the stage while paused.
        let redraw = session.redraw
        let box = box
        GeometryReader { geo in
            TimelineView(.animation(paused: !playing)) { timeline in
                // The frame's date has to be an input of the canvas: SwiftUI redraws a canvas only
                // when what its closure captures has changed, and nothing else here changes
                // from frame to frame (the position is read from the engine while drawing). While
                // paused the date stands still, so the redraw count is an input too: without it a
                // seek (dragging the timeline) left the stage where it was.
                let frame = timeline.date
                Canvas(opaque: true) { ctx, size in
                    _ = frame; _ = redraw
                    draw(&ctx, size, box: box)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in drag(v, size: geo.size) }
                .onEnded { v in endDrag(v, size: geo.size) })
            .onAppear { Self.debugFrame = geo.frame(in: .global) }
            .onChange(of: geo.frame(in: .global)) { _, f in Self.debugFrame = f }
        }
        .accessibilityLabel("下落音符和键盘")
    }

    /// Where things are on a stage of a size at the current moment.
    func layout(_ size: CGSize) -> PracticeStageLayout {
        PracticeStageLayout(size: size, nowUs: session.visualUs(offsetSeconds: visualOffset), windowUs: Int64(lookahead * 1_000_000))
    }

    // MARK: Mouse

    /// The keyboard sounds under the mouse at any time; notes are picked only while paused.
    private func drag(_ v: DragGesture.Value, size: CGSize) {
        let l = layout(size)
        if press == nil {
            if v.startLocation.y >= l.stageHeight { press = .keys }
            else if playing { return }
            else { press = .click }
        }
        switch press {
        case .keys?: session.pressMouseKey(l.key(at: v.location))
        case .click?:
            guard hypot(v.translation.width, v.translation.height) >= 4 else { return }
            press = .box(keeping: NSEvent.modifierFlags.contains(.shift) ? session.selection : [])
            drag(v, size: size)
        case .box(let keeping)?:
            let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                           width: abs(v.translation.width), height: abs(v.translation.height))
            box = r
            session.select(keeping.union(notes(in: r, l)))
        case nil: break
        }
    }

    private func endDrag(_ v: DragGesture.Value, size: CGSize) {
        switch press {
        case .keys?: session.pressMouseKey(nil)
        case .click?:
            // A click takes a note out of the picked ones or adds it; a click on nothing clears.
            if let note = note(at: v.location, layout(size)) { session.toggleSelected(note) } else { session.clearSelection() }
        default: break
        }
        press = nil
        box = nil
    }

    /// The notes on the stage whose shapes meet a box.
    private func notes(in r: CGRect, _ l: PracticeStageLayout) -> Set<Int> {
        Set(session.timeline.visible(fromUs: l.nowUs, toUs: l.nowUs + l.windowUs).filter { i in
            l.noteRect(session.timeline.notes[i]).map { $0.intersects(r) } ?? false
        })
    }

    /// The note under a point; a black key's narrower note wins where the two touch.
    private func note(at p: CGPoint, _ l: PracticeStageLayout) -> Int? {
        let hits = session.timeline.visible(fromUs: l.nowUs, toUs: l.nowUs + l.windowUs).filter { i in
            l.noteRect(session.timeline.notes[i]).map { $0.insetBy(dx: -2, dy: -2).contains(p) } ?? false
        }
        return hits.first { PianoKeys.isBlack(session.timeline.notes[$0].pitch) } ?? hits.first
    }

    /// Frames drawn so far, for the debug driver to check that the stage animates by itself.
    nonisolated(unsafe) static var framesDrawn = 0
    /// The position the last frame was drawn at, for the debug driver.
    nonisolated(unsafe) static var lastDrawnUs: Int64 = 0
    /// The layout of the last frame, for the debug driver to aim the mouse.
    nonisolated(unsafe) static var lastLayout: PracticeStageLayout?

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, box: CGRect?) {
        Self.framesDrawn += 1
        let l = layout(size)
        let keysHeight = l.keysHeight, stageHeight = l.stageHeight, width = size.width
        let now = l.nowUs, windowUs = l.windowUs
        Self.lastDrawnUs = now
        Self.lastLayout = l
        func y(_ us: Int64) -> CGFloat { l.y(us) }

        ctx.fill(Path(CGRect(x: 0, y: 0, width: width, height: stageHeight)), with: .color(palette.stage))

        // Octave guides: a faint line at the left edge of every C.
        for pitch in stride(from: 24, through: 108, by: 12) {
            guard let f = PianoKeys.frame(pitch) else { continue }
            ctx.fill(Path(CGRect(x: CGFloat(f.x) * width, y: 0, width: 1, height: stageHeight)), with: .color(palette.line.opacity(0.05)))
        }

        // Bar lines with their numbers.
        for line in session.bars.lines where line.us >= now - 200_000 && line.us <= now + windowUs {
            let ly = y(line.us)
            ctx.fill(Path(CGRect(x: 0, y: ly, width: width, height: 1)), with: .color(palette.line.opacity(0.1)))
            ctx.draw(Text("\(line.number)").font(.system(size: 12).monospacedDigit()).foregroundColor(palette.barLabel),
                     at: CGPoint(x: 14, y: ly - 5), anchor: .bottomLeading)
        }

        // The loop's ends.
        if session.loopOn, let loop = session.loop {
            for (us, name) in [(loop.lowerBound, "A"), (loop.upperBound, "B")] where us >= now - 200_000 && us <= now + windowUs {
                let ly = y(us)
                ctx.fill(Path(CGRect(x: 0, y: ly - 0.5, width: width, height: 2)), with: .color(palette.accent.opacity(0.55)))
                ctx.draw(Text(name).font(.system(size: 12, weight: .semibold)).foregroundColor(palette.accent),
                         at: CGPoint(x: width - 14, y: ly - 5), anchor: .bottomTrailing)
            }
        }

        // The sustain pedal: a strip down the right edge while it is held.
        if !session.pedals.isEmpty {
            for span in session.pedals where span.endUs > now && span.startUs < now + windowUs {
                let top = max(0, y(span.endUs)), bottom = min(stageHeight, y(span.startUs))
                guard bottom > top else { continue }
                ctx.fill(Path(roundedRect: CGRect(x: width - 7, y: top, width: 3, height: bottom - top), cornerRadius: 1.5),
                         with: .color(palette.accent.opacity(0.5)))
            }
        }

        // Notes: the part above the play line, the sounding ones brighter with a glow. Notes
        // picked with the mouse are outlined.
        let notes = session.timeline.notes
        let picked = session.selection
        var sounding = Set<Int>()
        var glowing = Path()
        var outlined = Path()
        for i in session.timeline.visible(fromUs: now, toUs: now + windowUs) {
            let n = notes[i]
            guard let rect = l.noteRect(n) else { continue }
            let black = PianoKeys.isBlack(n.pitch)
            let path = Path(roundedRect: rect, cornerRadius: min(5, rect.height / 2, rect.width / 2))
            if picked.contains(i) {
                outlined.addPath(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: min(7, rect.height / 2 + 2, rect.width / 2 + 2)))
            }
            if n.startUs <= now {
                sounding.insert(n.pitch)
                glowing.addPath(path)
            } else {
                ctx.fill(path, with: .color(black ? palette.noteBlack : palette.note))
            }
        }
        if !glowing.isEmpty {
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: palette.glow, radius: 9))
                layer.fill(glowing, with: .color(palette.sounding))
            }
        }
        if !outlined.isEmpty { ctx.stroke(outlined, with: .color(palette.text), lineWidth: 2) }
        if let box {
            let r = box.intersection(CGRect(x: 0, y: 0, width: width, height: stageHeight))
            ctx.fill(Path(r), with: .color(palette.text.opacity(0.08)))
            ctx.stroke(Path(r), with: .color(palette.text.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }

        // The play line, where the stage meets the keys.
        ctx.drawLayer { layer in
            layer.addFilter(.shadow(color: palette.accent.opacity(0.7), radius: 8))
            layer.fill(Path(CGRect(x: 0, y: stageHeight - 2, width: width, height: 2)), with: .color(palette.accent))
        }

        // A right key answers with a spark on the play line above it.
        var sparks = Path()
        for (pitch, verdict) in pressed where verdict == .hit {
            guard let f = PianoKeys.frame(pitch) else { continue }
            sparks.addPath(Path(roundedRect: CGRect(x: CGFloat(f.x) * width, y: stageHeight - 5, width: CGFloat(f.width) * width, height: 6), cornerRadius: 3))
        }
        if !sparks.isEmpty {
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: palette.glow, radius: 12))
                layer.fill(sparks, with: .color(palette.sounding))
            }
        }

        // Waiting: the keys still owed are lit and marked, also when their note was short and
        // has already gone from the stage.
        let owed = session.awaitedPitches(atUs: now)
        // The picked notes' keys light too, and the key held with the mouse.
        var lit = sounding.union(owed).union(picked.map { notes[$0].pitch })
        if let key = session.mouseKey { lit.insert(key) }
        drawKeys(&ctx, CGRect(x: 0, y: stageHeight, width: width, height: keysHeight), sounding: lit, owed: owed)
    }

    /// The keyboard. A key is lit while its note sounds. With a keyboard connected, a key held
    /// shows how it was judged when it went down: brighter when right, the wrong colour when not.
    /// While waiting, a key still owed carries a dot until it is pressed.
    private func drawKeys(_ ctx: inout GraphicsContext, _ frame: CGRect, sounding: Set<Int>, owed: Set<Int> = []) {
        func dot(_ rect: CGRect, _ pitch: Int, y: CGFloat) {
            guard owed.contains(pitch), pressed[pitch] != .hit else { return }
            let d = min(rect.width * 0.5, 12)
            ctx.fill(Path(ellipseIn: CGRect(x: rect.midX - d / 2, y: y - d / 2, width: d, height: d)), with: .color(palette.litLabel))
        }
        ctx.fill(Path(frame), with: .color(palette.keyBed))
        func colour(_ pitch: Int, plain: Color) -> Color {
            switch pressed[pitch] {
            case .wrong?: return palette.wrong
            case .hit?: return palette.sounding
            case nil: return sounding.contains(pitch) ? palette.lit : plain
            }
        }
        for pitch in PianoKeys.lowest...PianoKeys.highest where !PianoKeys.isBlack(pitch) {
            guard let f = PianoKeys.frame(pitch) else { continue }
            let rect = CGRect(x: frame.minX + CGFloat(f.x) * frame.width, y: frame.minY, width: CGFloat(f.width) * frame.width - 1, height: frame.height)
            let path = Path(roundedRect: rect, cornerSize: CGSize(width: 3, height: 3))
            let lit = sounding.contains(pitch) || pressed[pitch] != nil
            ctx.fill(path, with: .color(colour(pitch, plain: palette.whiteKey)))
            if let label = PianoKeys.cLabel(pitch), rect.width >= 16 {
                ctx.draw(Text(label).font(.system(size: 10)).foregroundColor(lit ? palette.litLabel : palette.keyLabel),
                         at: CGPoint(x: rect.midX, y: rect.maxY - 8), anchor: .bottom)
            }
            dot(rect, pitch, y: rect.maxY - 34)
        }
        // The keys sit under the stage: a soft shadow along their top edge.
        ctx.fill(Path(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 9)),
                 with: .linearGradient(Gradient(colors: [.black.opacity(0.4), .black.opacity(0)]),
                                       startPoint: CGPoint(x: 0, y: frame.minY), endPoint: CGPoint(x: 0, y: frame.minY + 9)))
        for pitch in PianoKeys.lowest...PianoKeys.highest where PianoKeys.isBlack(pitch) {
            guard let f = PianoKeys.frame(pitch) else { continue }
            let rect = CGRect(x: frame.minX + CGFloat(f.x) * frame.width, y: frame.minY, width: CGFloat(f.width) * frame.width, height: frame.height * PracticeStageLayout.blackDepth)
            ctx.fill(Path(roundedRect: rect.offsetBy(dx: 0, dy: 2), cornerSize: CGSize(width: 2.5, height: 2.5)), with: .color(.black.opacity(0.45)))
            ctx.fill(Path(roundedRect: rect, cornerSize: CGSize(width: 2.5, height: 2.5)), with: .color(colour(pitch, plain: palette.blackKey)))
            dot(rect, pitch, y: rect.maxY - 14)
        }
    }
}

/// Where the stage puts things: notes falling to the play line over the keys. Shared by the
/// drawing and the mouse, so a click lands on what is drawn.
struct PracticeStageLayout {
    var size: CGSize
    var nowUs: Int64
    /// Music shown above the play line.
    var windowUs: Int64

    var keysHeight: CGFloat { min(160, max(96, size.height * 0.2)) }
    var stageHeight: CGFloat { size.height - keysHeight }
    /// The share of a key's height the black keys reach down.
    static let blackDepth: CGFloat = 0.6

    func y(_ us: Int64) -> CGFloat { stageHeight - CGFloat(us - nowUs) * stageHeight / CGFloat(max(windowUs, 1)) }

    /// A note's shape above the play line: as wide as its key (a white key's a little narrower).
    func noteRect(_ n: MidiNote) -> CGRect? {
        guard let f = PianoKeys.frame(n.pitch) else { return nil }
        let width = size.width
        let inset = PianoKeys.isBlack(n.pitch) ? 0 : CGFloat(f.width) * width * 0.1
        let top = y(n.endUs) + 1.5, bottom = min(stageHeight, y(n.startUs))
        return CGRect(x: CGFloat(f.x) * width + inset, y: min(top, bottom - 4), width: CGFloat(f.width) * width - inset * 2,
                      height: max(4, bottom - top))
    }

    /// The key under a point of the keyboard: a black key where it reaches, else the white one.
    func key(at p: CGPoint) -> Int? {
        guard p.y >= stageHeight, p.y <= size.height, size.width > 0 else { return nil }
        let x = Double(p.x / size.width)
        func covers(_ pitch: Int) -> Bool { PianoKeys.frame(pitch).map { x >= $0.x && x < $0.x + $0.width } ?? false }
        let keys = PianoKeys.lowest...PianoKeys.highest
        if p.y < stageHeight + keysHeight * Self.blackDepth, let black = keys.first(where: { PianoKeys.isBlack($0) && covers($0) }) { return black }
        return keys.first { !PianoKeys.isBlack($0) && covers($0) }
    }

    /// The middle of a key, for the debug driver.
    func keyCentre(_ pitch: Int) -> CGPoint? {
        guard let f = PianoKeys.frame(pitch) else { return nil }
        let depth = PianoKeys.isBlack(pitch) ? Self.blackDepth / 2 : 0.85
        return CGPoint(x: CGFloat(f.x + f.width / 2) * size.width, y: stageHeight + keysHeight * depth)
    }
}
