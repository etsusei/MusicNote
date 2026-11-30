import AppKit
import MusicnoteCore
import SwiftUI

private struct CellFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Bars in rows of four; each chord placed at its beat and sized by its length. With `edit`,
/// chords are edited directly: drag to move (a snapped ghost shows where it lands), drag an
/// edge to change the length (across bar lines too), click empty time to add, double-click to
/// rename. Covered time is given up to the dragged chord.
struct BarProgressionView: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var harmony: HarmonyRevision
    var auto: AutoHarmony?
    var grid: BeatGrid
    typealias Edit = (inout HarmonyEdit.State, BeatGrid, KeySignature?) throws -> Void
    var edit: ((Edit) -> Void)? = nil
    var undo: (() -> Void)? = nil
    var undoCount = 0
    /// Notes to play chords from (the draft's, when edits rewrote voicings).
    var notes: [MidiNote]? = nil
    /// The chord sounding while the original + chords play (lit up).
    var playingId: String? = nil
    /// Clicking a bar number: play from that bar (default: audition the original bar).
    var onBarTap: ((Int) -> Void)? = nil

    @AppStorage("foldPushes") private var foldPushes = true
    @ViewState private var selected: String?
    @ViewState private var hovered: String?
    @ViewState private var hoveredBar: Int?
    @ViewState private var plus: (bar: Int, us: Int64)?
    /// Transient: resets by itself when the gesture ends or is cancelled (no stuck ghosts).
    @GestureState private var drag: DragState?
    @ViewState private var frames: [Int: CGRect] = [:]
    @ViewState private var minBars = 0
    @ViewState private var lastClick: (id: String, at: Date)?
    @ViewState private var renaming: String?
    @ViewState private var pendingAdd: (start: Int64, end: Int64)?
    @ViewState private var nameText = ""
    /// Where the name popover points: the bar and the position across it.
    @ViewState private var popoverAt: (bar: Int, x: CGFloat)?

    struct DragState: Equatable {
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.kind == b.kind && a.ghost == b.ghost && a.moved == b.moved }
        enum Kind { case move, left, right }
        var id: String
        var kind: Kind
        var grabOffset: Int64
        var ghost: (start: Int64, end: Int64)
        var moved = false
    }

    private var editable: Bool { edit != nil }
    private let edgeWidth: CGFloat = 6
    private var perBarUs: Double { grid.beatUs * grid.meter.quarterBeatsPerBar }
    private var eighthUs: Int64 { Int64(grid.beatUs / 2) }

    // MARK: Layout

    /// Chords as read in the bar: anticipations (struck up to an eighth early, held through the
    /// beat) start on the beat they anticipate; a chord touching the next runs to its reading start.
    private var reading: [(ev: ChordEvent, s: Int64, e: Int64, pushed: Bool)] {
        BarEvidence.readingSpans(harmony.events, grid: grid, foldPushes: foldPushes)
    }

    private func barOf(_ us: Int64) -> Int { Int(floor((grid.q(atUs: us) - grid.barAnchorQ) / grid.meter.quarterBeatsPerBar)) + 1 }

    /// Bars that hold chords; trailing empty bars drop away, "+" adds one.
    private var chordBars: Int { max(1, barOf((harmony.events.map(\.endUs).max() ?? 1) - 1)) }
    private var barCount: Int { max(chordBars, minBars) }

    var body: some View {
        let bars = barCount
        VStack(alignment: .leading, spacing: 8) {
            if editable { toolbar }
            // One sheet, four bars a row, bar lines between them and a final double bar. The "+"
            // takes the next slot at full size so every row lines up.
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(stride(from: 1, through: bars + (editable ? 1 : 0), by: 4)), id: \.self) { first in
                    GridRow {
                        ForEach(first..<(first + 4), id: \.self) { slot in
                            if slot <= bars { barCell(slot) }
                            else if slot == bars + 1 && editable { addBarButton.padding(8) }
                            else { Color.clear.gridCellUnsizedAxes(.vertical) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        }
        .coordinateSpace(name: "bars")
        .onPreferenceChange(CellFramesKey.self) { frames = $0 }
        .onChange(of: chordBars) { _, n in if n >= minBars { minBars = 0 } }
    }

    private var addBarButton: some View {
        Button { minBars = barCount + 1 } label: {
            VStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 15, weight: .medium))
                Text("加一小节").font(.system(size: 10))
            }
            .foregroundStyle(Theme.textSecondary.opacity(0.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.controlBorder, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain).help("在最后加一个小节")
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            if let ev = harmony.events.first(where: { $0.id == selected }) {
                Text("\(ev.symbol ?? "?") · \(harmony.position(of: ev.startUs, grid: grid))").font(.system(size: 12, weight: .semibold))
                Button("改名") { startRename(ev) }
                Button("删除") { let id = ev.id; selected = nil; edit? { st, g, _ in try HarmonyEdit.delete(&st, id: id, grid: g) } }
                    .disabled(harmony.events.count < 2)
            } else {
                Text("拖和弦移动，拖边缘改长度；空白处点 ＋ 添加；双击改名").foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button { undo?() } label: { Label(undoCount > 0 ? "撤销（\(undoCount)）" : "撤销", systemImage: "arrow.uturn.backward") }
                .disabled(undoCount == 0)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11))
    }

    // MARK: Pointer → time

    /// Time under a point in the shared space: the row nearest vertically, the cell under x
    /// (or the nearest one in that row), position within the bar.
    private func time(at p: CGPoint) -> Int64? {
        guard let rowY = frames.values.map(\.midY).min(by: { abs($0 - p.y) < abs($1 - p.y) }) else { return nil }
        let row = frames.filter { abs($0.value.midY - rowY) < 1 }.sorted { $0.key < $1.key }
        guard let (bar, f) = row.first(where: { p.x <= $0.value.maxX }) ?? row.last else { return nil }
        let frac = min(1, max(0, Double((p.x - f.minX) / max(1, f.width))))
        return BarEvidence.barStartUs(bar, grid: grid) + Int64(frac * perBarUs)
    }

    private func snap(_ us: Int64) -> Int64 { max(0, HarmonyEdit.snapEighth(us, grid: grid)) }

    // MARK: Cells

    private func barCell(_ bar: Int) -> some View {
        let s = BarEvidence.barStartUs(bar, grid: grid), e = BarEvidence.barStartUs(bar + 1, grid: grid)
        let span = Double(e - s)
        let segs = reading.filter { $0.s < e && $0.e > s }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    if let onBarTap { onBarTap(bar) } else { model.audition(item.id, startUs: max(0, s), endUs: min(item.durationUs, e), original: true) }
                } label: {
                    HStack(spacing: 3) {
                        Text("\(bar)").font(.system(size: 11)).monospacedDigit()
                        Image(systemName: onBarTap == nil ? "speaker.wave.2" : "play.fill").font(.system(size: 8))
                            .opacity(hoveredBar == bar ? 1 : 0)
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(hoveredBar == bar ? Theme.textSecondary : Theme.textMuted)
                    .help(onBarTap == nil ? "听原曲第 \(bar) 小节" : "从第 \(bar) 小节起播放原曲和和弦；拖进灵感进行就是整小节")
                    .onDrag { editable ? NSItemProvider() : provider(barPayload(bar)) }
                Spacer()
                if editable && bar == barCount && bar > chordBars {
                    // An empty bar added at the end (or left over): remove it.
                    Button { minBars = barCount - 1 <= chordBars ? 0 : barCount - 1 } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                        .buttonStyle(.borderless).foregroundStyle(Theme.textSecondary).help("删除这个空小节")
                }
            }
            GeometryReader { geo in
                let w = geo.size.width
                let x = { (us: Int64) -> CGFloat in w * CGFloat(Double(us - s) / span) }
                ZStack(alignment: .topLeading) {
                    if editable { emptyLayer(bar: bar, s: s, e: e, span: span, width: w) }
                    ForEach(1..<Int(grid.meter.quarterBeatsPerBar.rounded()), id: \.self) { b in
                        Rectangle().fill(Theme.textPrimary.opacity(0.14)).frame(width: 1, height: 6)
                            .offset(x: w * CGFloat(Double(b) / grid.meter.quarterBeatsPerBar), y: geo.size.height - 6)
                            .allowsHitTesting(false)
                    }
                    if let p = plus, p.bar == bar, drag == nil {
                        Image(systemName: "plus.circle").font(.system(size: 13)).foregroundStyle(Theme.accent.opacity(0.55))
                            .offset(x: x(p.us) - 6, y: geo.size.height / 2 - 11).allowsHitTesting(false)
                    }
                    ForEach(segs, id: \.ev.id) { r in
                        let x0 = max(s, r.s), x1 = min(e, r.e)
                        let cw = max(14, x(x1) - x(x0) - 2)
                        let origin = CGPoint(x: (frames[bar]?.minX ?? 0) + x(x0), y: frames[bar]?.minY ?? 0)
                        chip(r.ev, continued: r.s < s - 20_000, endsHere: r.e <= e + 20_000, roomy: cw > 70,
                             pushed: r.pushed && r.s >= s - 20_000, width: cw, origin: origin,
                             anchor: (bar, (x(x0) + cw / 2) / max(1, w)))
                            .frame(width: cw, height: geo.size.height - 8)
                            .offset(x: x(x0))
                            .opacity(drag?.id == r.ev.id && drag?.moved == true ? 0.35 : 1)
                    }
                    if let d = drag, d.moved, d.ghost.start < e, d.ghost.end > s {
                        let g0 = max(s, d.ghost.start), g1 = min(e, d.ghost.end)
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.accent.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2])))
                            .overlay(alignment: .leading) {
                                if d.ghost.start >= s { Text(harmony.events.first { $0.id == d.id }?.symbol ?? "").font(.system(size: 12, weight: .semibold)).padding(.leading, 4) }
                            }
                            .frame(width: max(6, x(g1) - x(g0) - 2), height: geo.size.height - 8)
                            .offset(x: x(g0))
                            .allowsHitTesting(false)
                    }
                }
                .background(GeometryReader { g in Color.clear.preference(key: CellFramesKey.self, value: [bar: g.frame(in: .named("bars"))]) })
            }
            .frame(height: editable ? 50 : 52)
        }
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hoveredBar = $0 ? bar : (hoveredBar == bar ? nil : hoveredBar) }
        .overlay(alignment: .leading) { BarLine() }
        .overlay(alignment: .trailing) {
            // The end of a row, and a double bar after the last bar.
            if bar == barCount { HStack(spacing: 2) { BarLine(); BarLine(width: 3) } }
            else if bar % 4 == 0 { BarLine() }
        }
        // The name popover points at this bar's edge, under where the "+" or the chord was.
        .popover(isPresented: Binding(get: { popoverAt?.bar == bar && (renaming != nil || pendingAdd != nil) },
                                      set: { if !$0 { renaming = nil; pendingAdd = nil; popoverAt = nil } }),
                 attachmentAnchor: .point(UnitPoint(x: popoverAt?.bar == bar ? popoverAt!.x : 0.5, y: 1)), arrowEdge: .bottom) { namePopover }
    }

    /// Empty time: a faint "+" follows the pointer (snapped); clicking adds a chord there that
    /// runs to the next chord or the end of the bar.
    private func emptyLayer(bar: Int, s: Int64, e: Int64, span: Double, width: CGFloat) -> some View {
        func at(_ x: CGFloat) -> Int64 { snap(s + Int64(Double(x / max(1, width)) * span)) }
        func free(_ t: Int64) -> Bool { !reading.contains { $0.s <= t && $0.e > t } }
        return Rectangle().fill(Color.clear).contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                if case .active(let p) = phase, drag == nil {
                    let t = at(p.x)
                    plus = free(t) && t < e ? (bar, t) : nil
                } else { plus = nil }
            }
            .onTapGesture(coordinateSpace: .local) { p in
                let t = at(p.x)
                guard free(t), t < e else { return }
                let next = harmony.events.map(\.startUs).filter { $0 > t }.min() ?? e
                let end = min(next, e)
                guard end - t >= eighthUs - 2_000 else { return }
                renaming = nil; nameText = ""; pendingAdd = (t, end)
                popoverAt = (bar, min(1, max(0, p.x / max(1, width))))
            }
    }

    // MARK: Chips

    /// `origin`: this segment's top-left in the shared "bars" space, to turn chip-local pointer
    /// positions into times anywhere in the grid (drags can cross bars).
    @ViewBuilder private func chip(_ ev: ChordEvent, continued: Bool, endsHere: Bool, roomy: Bool, pushed: Bool, width: CGFloat, origin: CGPoint,
                                   anchor: (bar: Int, x: CGFloat)) -> some View {
        let info = auto?.chordInfo[ev.id]
        let strong = info?.role == "backbone" || info?.role == nil
        // Points to confirm belong to checking; a confirmed harmony shows none.
        let confirm = editable && (auto?.toConfirm.contains { $0.eventId == ev.id } ?? false)
        let isSelected = editable && selected == ev.id
        let isHovered = editable && hovered == ev.id
        let isPlaying = playingId == ev.id
        if !editable {
            sheetChip(ev, strong: strong, continued: continued, pushed: pushed, isPlaying: isPlaying, info: info)
        } else {
        let label = HStack(spacing: 2) {
            Text(continued ? "↳" : Self.breakable(ev.symbol ?? "?")).font(.system(size: strong ? 13 : 11, weight: strong ? .semibold : .medium))
                .lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
            if pushed && !continued { Image(systemName: "arrow.uturn.backward").font(.system(size: 8, weight: .semibold)).opacity(0.7) }
            if ev.manualOverride && editable && !continued && roomy { Image(systemName: "pencil").font(.system(size: 8)).opacity(0.7) }
            if confirm && !continued && roomy { Image(systemName: "questionmark.circle.fill").font(.system(size: 9)).foregroundStyle(Theme.warning) }
        }
        .padding(.horizontal, roomy ? 4 : 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isPlaying ? Theme.accent : (strong ? Theme.chipFill.opacity(continued ? 0.5 : 1) : Theme.surface)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isPlaying ? .clear : (isSelected ? Theme.accent : (isHovered ? Theme.accent.opacity(0.5) : (confirm ? Theme.warning : (strong ? .clear : Theme.chipLine)))),
                                                         style: StrokeStyle(lineWidth: isSelected ? 2 : (isHovered || confirm ? 1.5 : 1),
                                                                            dash: strong || isSelected || isHovered ? [] : [3, 2])))
        .foregroundStyle(isPlaying ? Theme.onAccent : Theme.chipText.opacity(continued ? 0.6 : 1))
        .animation(.easeOut(duration: 0.12), value: isPlaying)
        .help("\(ev.symbol ?? "?")（\(info?.roleDisplay ?? "")）：\(info?.reason ?? "")" + (pushed ? "\n提前一个八分音符按下（按它进入的拍子显示）" : ""))
            label
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    if case .active(let p) = phase {
                        hovered = ev.id; plus = nil
                        let onEdge = (!continued && p.x <= edgeWidth) || (endsHere && p.x >= width - edgeWidth)
                        (onEdge ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
                    } else { if hovered == ev.id { hovered = nil }; NSCursor.arrow.set() }
                }
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($drag) { v, state, _ in
                        let first = state == nil
                        state = track(ev, v, from: state, continued: continued, endsHere: endsHere, width: width, origin: origin)
                        if first, let d = state {
                            // Press: select and sound at once (no double-click wait).
                            DispatchQueue.main.async { selected = ev.id; if d.kind == .move { play(ev) } }
                        }
                    }
                    .onEnded { v in pointerEnded(ev, track(ev, v, from: nil, continued: continued, endsHere: endsHere, width: width, origin: origin), anchor: anchor) })
                .contextMenu {
                    Button("改名…") { selected = ev.id; startRename(ev, at: anchor) }
                    Button("删除", role: .destructive) {
                        let id = ev.id; selected = nil
                        edit? { st, g, _ in try HarmonyEdit.delete(&st, id: id, grid: g) }
                    }.disabled(harmony.events.count < 2)
                }
        }
    }

    /// A chord on the read-only sheet: just its name, like a lead sheet. A passing chord is
    /// smaller and quieter; the sounding one turns amber with a line under its length.
    private func sheetChip(_ ev: ChordEvent, strong: Bool, continued: Bool, pushed: Bool, isPlaying: Bool, info: AutoChordInfo?) -> some View {
        let color = isPlaying ? Theme.accent : (continued ? Theme.textMuted : (strong ? Theme.textPrimary : Theme.textSecondary))
        return Button { play(ev) } label: {
            HStack(spacing: 3) {
                Text(continued ? "↳" : (ev.symbol ?? "?").withSharps)
                    .font(.system(size: strong && !continued ? 20 : 15, weight: strong && !continued ? .medium : .regular))
                    .lineLimit(1).minimumScaleFactor(0.6)
                if pushed && !continued {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.textMuted)
                }
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                if isPlaying { Capsule().fill(Theme.accent).frame(height: 2).padding(.trailing, 6) }
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: isPlaying)
        }
        .buttonStyle(.plain)
        .help("\(ev.symbol ?? "?")（\(info?.roleDisplay ?? "")）：\(info?.reason ?? "")" + (pushed ? "\n提前一个八分音符按下（按它进入的拍子显示）" : ""))
        .onDrag { provider(chordPayload(ev)) }   // into 灵感进行
    }

    /// The drag as of this gesture value. Movement past 3 pt starts it: from an edge it resizes,
    /// from the body it moves; the ghost is snapped to eighths. Pure, so the end recomputes it.
    private func track(_ ev: ChordEvent, _ v: DragGesture.Value, from prev: DragState?, continued: Bool, endsHere: Bool,
                       width: CGFloat, origin: CGPoint) -> DragState {
        func shared(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x, y: origin.y + p.y) }
        let x = v.startLocation.x
        let kind: DragState.Kind = prev?.kind ?? ((!continued && x <= edgeWidth) ? .left : (endsHere && x >= width - edgeWidth) ? .right : .move)
        var grab: Int64 = prev?.grabOffset ?? 0
        if prev == nil, kind == .move, let t = time(at: shared(v.startLocation)) { grab = t - ev.startUs }
        var d = DragState(id: ev.id, kind: kind, grabOffset: grab, ghost: (ev.startUs, ev.endUs))
        d.moved = (prev?.moved ?? false) || hypot(v.translation.width, v.translation.height) > 3
        if d.moved, let t = time(at: shared(v.location)) {
            switch kind {
            case .move:
                let st = snap(t - grab)
                d.ghost = (st, st + (ev.endUs - ev.startUs))
            case .left, .right:
                // A dry run of the resize, so the ghost stops where the neighbour keeps its eighth.
                var trial = HarmonyEdit.State(harmony: harmony, notes: [])
                if (try? HarmonyEdit.resize(&trial, id: ev.id, leftEdge: kind == .left, to: t, grid: grid)) != nil,
                   let r = trial.harmony.events.first(where: { $0.id == ev.id }) { d.ghost = (r.startUs, r.endUs) }
            }
        }
        return d
    }

    private func pointerEnded(_ ev: ChordEvent, _ d: DragState, anchor: (bar: Int, x: CGFloat)) {
        if d.moved {
            let id = ev.id, ghost = d.ghost
            // Compare with where it shows: an anticipation shown on the beat may be dragged to
            // exactly its stored time, which pins it there.
            let shown = reading.first { $0.ev.id == id }.map { ($0.s, $0.e) } ?? (ev.startUs, ev.endUs)
            guard ghost.start != shown.0 || ghost.end != shown.1 || ghost.start != ev.startUs || ghost.end != ev.endUs else { return }
            switch d.kind {
            case .move: edit? { st, g, _ in try HarmonyEdit.move(&st, id: id, toStart: ghost.start, grid: g) }
            case .left: edit? { st, g, _ in try HarmonyEdit.resize(&st, id: id, leftEdge: true, to: ghost.start, grid: g) }
            case .right: edit? { st, g, _ in try HarmonyEdit.resize(&st, id: id, leftEdge: false, to: ghost.end, grid: g) }
            }
            return
        }
        // A click: two on the same chord within 0.35 s rename it.
        if let c = lastClick, c.id == ev.id, Date().timeIntervalSince(c.at) < 0.35 {
            lastClick = nil
            startRename(ev, at: anchor)
        } else {
            lastClick = (ev.id, Date())
        }
    }

    // MARK: Naming

    private func startRename(_ ev: ChordEvent, at anchor: (bar: Int, x: CGFloat)? = nil) {
        nameText = ev.symbol ?? ""; pendingAdd = nil; renaming = ev.id
        if let anchor { popoverAt = anchor; return }
        // From the toolbar: the bar where the chord starts.
        let bar = max(1, barOf(ev.startUs)), s = BarEvidence.barStartUs(bar, grid: grid)
        popoverAt = (bar, CGFloat(min(1, max(0, Double(ev.startUs - s) / perBarUs + 0.1))))
    }

    private var namePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pendingAdd.map { "添加和弦（\(harmony.position(of: $0.start, grid: grid))）" } ?? "改和弦名")
                .font(.system(size: 13, weight: .semibold))
            TextField("如 am7、g7/b、fmaj9（不分大小写）", text: $nameText).textFieldStyle(.roundedBorder).frame(width: 240)
                .onSubmit(commitName)
            let normalized = ChordSymbol.normalizeInput(nameText)
            if !nameText.isEmpty && normalized == nil {
                Text("看不懂这个和弦名").font(.caption12).foregroundStyle(Theme.warning)
            } else if let n = normalized, let p = StandardVoicing.pitches(symbol: n) {
                Text((n != nameText.trimmingCharacters(in: .whitespaces) ? "写成 \(n) · " : "") + "按标准按法写入：" + p.map { Pitch.noteName($0) }.joined(separator: " "))
                    .font(.caption12).foregroundStyle(Theme.textSecondary)
            }
            HStack {
                Spacer()
                Button("取消") { renaming = nil; pendingAdd = nil; popoverAt = nil }
                Button("确定") { commitName() }.buttonStyle(PrimaryButtonStyle()).disabled(ChordSymbol.normalizeInput(nameText) == nil)
            }
        }
        .padding(14)
    }

    private func commitName() {
        guard let name = ChordSymbol.normalizeInput(nameText) else { return }
        // A renamed or added chord sounds as its standard voicing (the MIDI follows the name).
        let voicing = true
        if let r = pendingAdd {
            edit? { st, g, key in
                let id = try HarmonyEdit.add(&st, start: r.start, end: r.end, symbol: name, key: key, grid: g, writeVoicing: voicing)
                Task { @MainActor in selected = id }
            }
        } else if let id = renaming {
            edit? { st, _, key in try HarmonyEdit.rename(&st, id: id, symbol: name, key: key, writeVoicing: voicing) }
        }
        renaming = nil; pendingAdd = nil; popoverAt = nil
    }

    /// Lets a narrow chip wrap a long name before its extension or bass ("Fm" / "(add9)", "A♭maj7" / "/B♭").
    static func breakable(_ symbol: String) -> String {
        symbol.replacingOccurrences(of: "(", with: "\u{200B}(").replacingOccurrences(of: "/", with: "\u{200B}/")
    }

    /// The notes a click sounds: the chord tones as struck, else the standard voicing. A drag
    /// into 灵感进行 carries exactly these.
    private func heard(_ ev: ChordEvent) -> [Int]? {
        HeardVoicing.pitches(ev, notes: notes ?? model.confirmedMidi(item)?.notes ?? [], beatUs: grid.beatUs)
    }

    /// Sounds the chord and lights it on the keyboard until another one is pressed.
    private func play(_ ev: ChordEvent) {
        guard let p = heard(ev) else { return }
        model.light(item.id, eventId: ev.id, pitches: p)
        AudioEngine.shared.playChord(p, duration: min(2.5, max(0.8, Double(ev.endUs - ev.startUs) / 1e6)))
    }

    private func sourceLabel(_ bar: Int) -> String {
        "\(model.song(item.songId)?.title ?? item.title) 第 \(bar) 小节"
    }

    /// One chord as heard, with its length as read in the bar.
    private func chordPayload(_ ev: ChordEvent) -> ChordDragPayload? {
        guard let pitches = heard(ev), let r = reading.first(where: { $0.ev.id == ev.id }) else { return nil }
        let len = max(0.5, (Double(r.e - r.s) / grid.beatUs * 2).rounded() / 2)
        return ChordDragPayload(chords: [InspirationChord(symbol: ev.symbol ?? "?", startQ: 0, lengthQ: len, pitches: pitches,
                                                          sourceLabel: sourceLabel(max(1, barOf(r.s))), sourceAnalysisId: item.id)],
                                wholeBar: false, bpm: grid.bpm)
    }

    /// A whole bar: its chords as heard, at their places in the bar.
    private func barPayload(_ bar: Int) -> ChordDragPayload? {
        let s = BarEvidence.barStartUs(bar, grid: grid), e = BarEvidence.barStartUs(bar + 1, grid: grid)
        let chords: [InspirationChord] = reading.filter { $0.s < e && $0.e > s }.compactMap { r in
            guard let pitches = heard(r.ev) else { return nil }
            let a = max(s, r.s), b = min(e, r.e)
            let start = (Double(a - s) / grid.beatUs * 2).rounded() / 2, len = max(0.5, (Double(b - a) / grid.beatUs * 2).rounded() / 2)
            return InspirationChord(symbol: r.ev.symbol ?? "?", startQ: start, lengthQ: len, pitches: pitches,
                                    sourceLabel: sourceLabel(bar), sourceAnalysisId: item.id)
        }
        return chords.isEmpty ? nil : ChordDragPayload(chords: chords, wholeBar: true, bpm: grid.bpm)
    }

    private func provider(_ p: ChordDragPayload?) -> NSItemProvider {
        guard let p else { return NSItemProvider() }
        model.beginChordDrag(p)
        return NSItemProvider(object: p.encoded as NSString)
    }
}

/// A bar line on the chord sheet.
private struct BarLine: View {
    var width: CGFloat = 1
    var body: some View { Rectangle().fill(Theme.textPrimary.opacity(0.2)).frame(width: width) }
}
