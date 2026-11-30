import MusicnoteCore
import SwiftUI
import UniformTypeIdentifiers

struct ReadyStage: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var transport: TransportModel
    @AppStorage("readyTab") private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PillTabs(titles: [item.isHarmonic ? "笔记与和弦" : "笔记", "MIDI 校对", "速度网格", "练琴"], selection: $tab)
                Spacer()
            }
            .padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 12)
            Divider().opacity(0.6)
            switch tab {
            case 1: MidiStage(item: item, transport: transport, embedded: true)
            case 2: TimingEditor(item: item)
            case 3: PracticeSetupStage(item: item)
            default: NotesStage(item: item)
            }
        }
        .onAppear { if tab != 1 { AudioEngine.shared.stopAll() } }
        .onChange(of: tab) { _, t in if t != 1 { AudioEngine.shared.stopAll() } }
    }
}

// MARK: - Notes & chords

struct NotesStage: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    @ViewState private var playgroundSend: PlaygroundSendRequest?
    @ViewState private var confirmRegroup = false
    @ViewState private var pickingBarOne = false

    /// Re-grouping replaces an adopted model result as the current harmony, so ask first.
    private func regroup() {
        if model.latestHarmony(item.id)?.params["algorithm"] == "agent" { confirmRegroup = true } else { model.runHarmony(item.id) }
    }

    var body: some View {
        let _ = model.dataVersion
        // Capture the current value before building ScrollView's content. A database
        // change alone doesn't change the captured model reference in that closure.
        let harmony = model.latestHarmony(item.id)
        let draft = model.harmonyDraft(item.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                summary
                if let sep = item.separation, sep.leadInUs == nil, item.trimStartUs > 0, let t = item.timing {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "waveform.badge.plus").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("旧版拆轨：开头可能缺一个和弦").font(.system(size: 13, weight: .semibold))
                            Text("这个片段拆轨时没有往前多带余量。如果第 1 小节的和弦是提前按下的，它的起音在选区之前，转录就抓不到，开头会是空的。重新拆轨会往前多带一小节一起拆，转录时把延续进来的音从 0 开始保留。笔记、标签和旧版本都保留，会生成新的 MIDI 和和声版本。")
                                .font(.caption12).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("重新拆轨") { model.confirmAndSeparate(item.id, timing: t) }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    .noticeBox()
                }
                if item.trimStartUs == 0, let stem = item.selectedStem, let midi = model.confirmedMidi(item),
                   midi.transcriber["startContext"] == nil, midi.transcriber["tool"] == "MuScriptor" {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "waveform.badge.plus").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("从歌曲开头截的：第一个和弦可能没转到").font(.system(size: 13, weight: .semibold))
                            Text("转录模型看不到文件最开头的起音，开头的和弦会被漏掉。现在转录前会在前面垫一秒静音，重新转录就能补上。会生成新的 MIDI 和和声版本，笔记、标签和旧版本都保留。")
                                .font(.caption12).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("重新转录") { model.transcribe(item.id, stem: stem) }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    .noticeBox()
                }
                if item.isHarmonic { AutoAnalysisSection(item: item) }
                let stale = draft == nil ? model.harmonyStale(item) : []
                if !stale.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(stale, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption12).foregroundStyle(Theme.warning) }
                            HStack {
                                if item.isHarmonic {
                                    Button("重新分析和声") { regroup() }.buttonStyle(SecondaryButtonStyle(compact: true))
                                    Button("只重算级数") { model.recomputeDegrees(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
                                }
                                Text("重算只替换派生结果，不会改你的笔记和手动标签。").font(.caption12).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
                if item.isHarmonic {
                    if draft != nil || (harmony.map { !$0.events.isEmpty } ?? false) {
                        // 核对中: only the checking panel. 已确定: the progression, then learning material.
                        VStack(alignment: .leading, spacing: 12) {
                            HarmonySection(item: item, harmony: harmony, draft: draft)
                            if let d = draft {
                                // Checking: the same keyboard edits the selected chord's notes.
                                ChordKeyboardSection(item: item, harmony: d.harmony, draftNotes: model.draftNotes(d), editing: true,
                                                     send: { playgroundSend = $0 })
                            }
                            if draft == nil, let h = harmony {
                                // Event IDs (chord-01, ...) are reused across revisions; reset card state per revision.
                                ChordKeyboardSection(item: item, harmony: h, send: { playgroundSend = $0 }).id(h.id)
                            }
                        }
                        .padding(.top, 16)
                        if draft == nil, let h = harmony {
                            SkeletonSection(item: item, harmony: h, send: { playgroundSend = $0 }).padding(.top, 16)
                        }
                    } else if model.jobs[item.id] == nil {
                        Card {
                            HStack {
                                Text("还没有和弦分析结果。").foregroundStyle(Theme.textSecondary)
                                Button("分析和声") { model.runHarmony(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
                            }
                        }
                    }
                } else {
                    Card { Text("\(item.selectedStem?.displayName ?? "")轨不做和弦、级数和骨架分析；可以写笔记、打标签并在聊天里引用。").foregroundStyle(Theme.textSecondary) }
                }
                DrumExtractSection(item: item).padding(.top, 16)
                tags.padding(.top, 16)
                NotesEditor(item: item).padding(.top, 16)
                actions.padding(.top, 16)
            }
            .padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 40)
        }
        .defaultScrollAnchor(.top)
        .sheet(item: $playgroundSend) { req in PlaygroundSendSheet(request: req).environment(model) }
        .confirmationDialog("当前和弦用的是模型分析的结果", isPresented: $confirmRegroup) {
            Button("用程序重新分组") { model.runHarmony(item.id) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("程序会重新分组并替换下面的完整进行。模型的结果不会丢，在上面的“模型自主分析”里随时可以再采用。")
        }
    }

    /// Key the chords themselves point to, when it differs clearly from the one set.
    private var chordKeyHint: (KeySignature, [String])? {
        guard let h = model.latestHarmony(item.id), let cur = item.timing?.key else { return nil }
        let cands = KeyEstimator.candidates(events: h.events, limit: 24)
        guard let top = cands.first, top.key.tonic != cur.tonic || top.key.mode != cur.mode else { return nil }
        let curScore = cands.first { $0.key.tonic == cur.tonic && $0.key.mode == cur.mode }?.score ?? 0
        guard top.score - curScore > 0.5 else { return nil }
        // A skeleton that already ran with this key and agreed overrides the heuristic.
        if let sk = model.latestSkeleton(item.id), sk.keyUsed == cur.display, sk.keySuggestion?.agreesWithCurrent ?? true { return nil }
        return (top.key, top.reasons)
    }

    /// The key check, when there is one. The clip's facts (key, tempo, meter, stem) are in the header.
    @ViewBuilder private var summary: some View {
        // The model's check (made with the current key) comes first; otherwise the chord-based estimate.
        if let sk = model.latestSkeleton(item.id), let ks = sk.keySuggestion, !ks.agreesWithCurrent, let k = ks.key,
           sk.keyUsed == item.timing?.key.display, k != item.timing?.key {
            KeyCorrectionCard(title: "调性可能设错了：更像 \((ks.modeName.isEmpty ? k.display : ks.modeName).withSharps)", reason: ks.reason.withSharps,
                              apply: { model.applyKey(item.id, k) }, applyTitle: "改为 \(k.display.withSharps)并重新分析",
                              dismiss: { var x = sk; x.keySuggestion = nil; try? model.store.save(x); model.dataVersion += 1 })
        } else if let (k, reasons) = chordKeyHint {
            KeyCorrectionCard(title: "从和弦看更像 \(k.display.withSharps)", reason: reasons.joined(separator: "；").withSharps,
                              apply: { model.applyKey(item.id, k) }, applyTitle: "改为 \(k.display.withSharps)并重新分析", dismiss: nil)
        }
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("手动标签").font(.sectionHeading).help("只由你填写，跨歌检索以这里为准")
            HStack(alignment: .top) {
                Text("片段").font(.caption12).foregroundStyle(Theme.textMuted).frame(width: 40, alignment: .leading)
                TagEditor(tags: Binding(get: { item.tags }, set: { var i = item; i.tags = $0; model.save(i) }), placeholder: "如 Neo-Soul、律动")
            }
            if item.isHarmonic {
                HStack(alignment: .top) {
                    Text("骨架").font(.caption12).foregroundStyle(Theme.textMuted).frame(width: 40, alignment: .leading)
                    TagEditor(tags: Binding(get: { item.skeletonTags }, set: { var i = item; i.skeletonTags = $0; model.save(i) }), placeholder: "如 4-5-3-6")
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("导出校正 MIDI…") { exportMidi() }.buttonStyle(SecondaryButtonStyle())
            if item.isHarmonic, model.latestHarmony(item.id) != nil {
                Button("完整进行送入 Playground…") { playgroundSend = PlaygroundSendRequest(itemId: item.id, kind: .progression) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
            if item.timing != nil, model.confirmedMidi(item) != nil {
                Button("重新选择第 1 小节…") { pickingBarOne = true }.buttonStyle(.plain).font(.caption12).foregroundStyle(Theme.textSecondary)
                    .help("对着 MIDI 指认第 1 小节从哪个音开始")
            }
        }
        .padding(.top, 20)
        .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
        .sheet(isPresented: $pickingBarOne) {
            BarOneView(item: item, confirmTitle: "就从这里开始",
                       onConfirm: { us in model.changeBarOne(item.id, atUs: us); pickingBarOne = false },
                       onKeep: { pickingBarOne = false })
                .padding(20).frame(width: 760).environment(model)
        }
    }

    private func exportMidi() {
        guard let midi = model.confirmedMidi(item), let timing = item.timing else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .data]
        panel.nameFieldStringValue = "\(model.song(item.songId)?.title ?? "Musicnote") - \(item.title).mid"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? ClipMidiExport.data(notes: midi.notes, timing: timing).write(to: url)
    }
}

// MARK: - Keyboard

/// 键盘: one keyboard for the whole progression. A chord clicked in the bars, or sounding while
/// the original plays with the chords, lights its keys (as heard) until the next one; the
/// chord before stays as faint rings, so the voices' movement shows. The range covers every
/// chord of the clip and never moves.
struct ChordKeyboardSection: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var harmony: HarmonyRevision
    /// Notes the chords are heard from (the draft's while checking).
    var draftNotes: [MidiNote]? = nil
    /// While checking: keys add or remove notes of the selected chord, which is renamed from them.
    var editing = false
    var send: (PlaygroundSendRequest) -> Void

    private var notes: [MidiNote] { draftNotes ?? model.confirmedMidi(item)?.notes ?? [] }
    private var grid: BeatGrid? { HarmonySection.grid(item, harmony) }
    private var flats: Bool { Pitch.prefersFlats(item.timing?.key) }
    private var lit: LitChord? {
        guard let l = model.litChord, l.itemId == item.id, harmony.events.contains(where: { $0.id == l.eventId }) else { return nil }
        return l
    }
    private var current: ChordEvent? { lit.flatMap { l in harmony.events.first { $0.id == l.eventId } } }

    /// Every chord's keys fit; at least three octaves, whole octaves from C.
    private func range(_ heard: [[Int]]) -> ClosedRange<Int> {
        let all = heard.flatMap { $0 }
        guard let lo = all.min(), let hi = all.max() else { return 48...83 }
        var start = (lo / 12) * 12, end = ((hi / 12) + 1) * 12 - 1
        while end - start + 1 < 36 { if start >= 36 { start -= 12 } else { end += 12 } }
        // Editing: an octave of room on each side to add notes outside what is there.
        if editing { start = max(24, start - 12); end = min(107, end + 12) }
        return start...end
    }

    var body: some View {
        let beatUs = item.timing?.grid.beatUs ?? 500_000
        let heard = harmony.events.compactMap { HeardVoicing.pitches($0, notes: notes, beatUs: beatUs) }
        // The chord's keys as it sounds now (after keyboard edits too).
        let shown = current.flatMap { HeardVoicing.pitches($0, notes: notes, beatUs: beatUs) } ?? lit?.pitches ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("键盘").font(.sectionHeading)
                if let ev = current, lit != nil {
                    // The chord sounding now: amber like its name on the sheet above.
                    Text((ev.symbol ?? "未确定").withSharps).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.accent)
                    if let d = ev.degree?.display { Text(d).font(.control13).foregroundStyle(Theme.textSecondary) }
                    if let g = grid {
                        let at = BarEvidence.readingStart(ev, grid: g).us
                        Text(harmony.position(of: at, grid: g)).font(.caption12).foregroundStyle(Theme.textMuted)
                    }
                    Text(shown.map { Pitch.noteName($0, flats: flats).withSharps }.joined(separator: " "))
                        .font(.mono13).foregroundStyle(Theme.textMuted).lineLimit(1)
                } else {
                    Text(editing ? "点上面的和弦选中它，再在键盘上点琴键加音或去音" : "点和弦或播放时，按下的键亮在这里")
                        .font(.caption12).foregroundStyle(Theme.textMuted)
                }
                Spacer()
                if let ev = current, !editing {
                    Menu {
                        Button("加入学习收藏") { collect(ev) }
                        Button("送入 Playground…") { send(PlaygroundSendRequest(itemId: item.id, kind: .chord(ev.id))) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
                }
            }
            if editing, let ev = current {
                let names = ChordNaming.names(pitches: shown, key: item.timing?.key)
                HStack(spacing: 6) {
                    Image(systemName: "pianokeys").foregroundStyle(Theme.accent)
                    Text("点琴键加音或去音，和弦名会跟着这组音变").font(.caption12).foregroundStyle(Theme.textSecondary)
                    if names.isEmpty, shown.count >= 2 {
                        Text("· 这组音认不出和弦名，名字没改").font(.caption12).foregroundStyle(Theme.warning)
                    }
                    let others = names.filter { $0 != ev.symbol }
                    if !others.isEmpty {
                        Text("· 也可以叫").font(.caption12).foregroundStyle(Theme.textSecondary)
                        ForEach(others, id: \.self) { n in
                            Button(n) { model.renameDraftChord(item.id, eventId: ev.id, symbol: n) }
                                .buttonStyle(SecondaryButtonStyle(compact: true)).help("同一组音换个叫法，音不变")
                        }
                    }
                    Spacer()
                }
            }
            // The range also covers what is being added, so keys never fall off the edge.
            KeyboardView(pitches: shown, height: 128, flats: flats, fixedRange: range(heard + [shown]), ghost: lit?.previous ?? [],
                         onKeyTap: { p in
                             // Checking: the key edits the selected chord. Otherwise it just sounds.
                             if editing, let ev = current { model.toggleDraftKey(item.id, eventId: ev.id, pitch: p) } else { AudioEngine.shared.tapKey(p) }
                         })
                .animation(.easeOut(duration: 0.08), value: shown)
                .onDrag {   // into 灵感进行: the lit chord, as heard
                    guard let ev = current, let l = lit else { return NSItemProvider() }
                    let beats = (item.timing?.grid.beatUs).map { Double(ev.durationUs) / $0 } ?? 4
                    let p = ChordDragPayload(chords: [InspirationChord(symbol: ev.symbol ?? "?", startQ: 0, lengthQ: max(0.5, (beats * 2).rounded() / 2),
                                                                       pitches: l.pitches, sourceLabel: "\(model.song(item.songId)?.title ?? item.title) \(grid.map { harmony.position(of: ev.startUs, grid: $0) } ?? "")",
                                                                       sourceAnalysisId: item.id)],
                                             wholeBar: false, bpm: item.timing?.bpm)
                    model.beginChordDrag(p)
                    return NSItemProvider(object: p.encoded as NSString)
                }
                .help(editing ? "点琴键给选中的和弦加音或去音；圆圈是上一个和弦的键" : "点琴键听这个音；亮着的和弦可以拖进灵感进行；圆圈是上一个和弦的键")
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 20)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        .accessibilityElement(children: .combine)
    }

    private func collect(_ event: ChordEvent) {
        guard let g = item.timing?.grid else { return }
        let members = notes.filter { event.noteIds.contains($0.id) }
        let q0 = g.q(atUs: event.startUs)
        let bn = members.map { BlockNote(pitch: $0.pitch, velocity: $0.velocity, startQ: g.q(atUs: max($0.startUs, event.startUs)) - q0,
                                         durationQ: Double(min($0.endUs, event.endUs) - max($0.startUs, event.startUs)) / g.beatUs, sourceNoteId: $0.id) }
        model.addToCollection(CollectionItem(analysisId: item.id, eventId: event.id, harmonyRevision: harmony.revision,
                                             symbol: event.symbol ?? "?", notes: bn), title: "我的收藏")
    }
}

// MARK: - Skeleton

struct SkeletonSection: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var harmony: HarmonyRevision
    var send: (PlaygroundSendRequest) -> Void
    @ViewState private var provider = ""

    var body: some View {
        let sk = model.latestSkeleton(item.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("骨架与解释").font(.sectionHeading).help("模型给的是建议与解释，不会自动成为你的标签，也不会改 MIDI")
                Spacer()
                Menu {
                    Picker("", selection: $provider) {
                        ForEach(Array(model.providers.keys.sorted()), id: \.self) { id in
                            Text("\(model.providers[id]!.displayName)（\(model.providerStatus[id]?.state.display ?? "…")）").tag(id)
                        }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: { QuietMenuLabel(text: providerLabel) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("用哪个模型生成")
                if model.skeletonRunning.contains(item.id) {
                    ProgressView().controlSize(.small); Text("生成中").font(.caption12)
                } else {
                    Button(sk == nil ? "生成骨架解释" : "重新生成") { model.generateSkeleton(item.id, providerId: provider.isEmpty ? nil : provider) }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            if let sk {
                if sk.status == .failed {
                    Card { Label(sk.error ?? "生成失败", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                } else if sk.status == .succeeded {
                    VStack(alignment: .leading, spacing: 24) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text(([model.providers[sk.provider]?.displayName ?? sk.provider, sk.model] + (sk.keyUsed.map { ["按 \($0.withSharps) 分析"] } ?? [])).joined(separator: " · "))
                                        .foregroundStyle(Theme.textMuted)
                                    if sk.harmonyRevision != harmony.revision { Text("基于旧版和声").foregroundStyle(Theme.warning) }
                                    if sk.unstructured { Text("未结构化回答").foregroundStyle(Theme.warning) }
                                    Spacer()
                                    if !sk.backboneEventIds.isEmpty {
                                        Button("骨架送入 Playground…") { send(PlaygroundSendRequest(itemId: item.id, kind: .skeleton)) }
                                            .buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                .font(.caption12)
                                if let np = sk.numberPattern, !np.isEmpty {
                                    Text(np).font(.system(size: 28, weight: .medium)).tracking(0.5).monospacedDigit()
                                }
                                if let summary = sk.summary, !summary.isEmpty {
                                    Text(summary.withSharps).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if !sk.backboneEventIds.isEmpty {
                                let byId = Dictionary(uniqueKeysWithValues: harmony.events.map { ($0.id, $0) })
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text("骨架").font(.caption12).foregroundStyle(Theme.textMuted).frame(width: 40, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(sk.backboneEventIds.map { id in (byId[id]?.symbol ?? "?").withSharps }.joined(separator: " → "))
                                            .font(.system(size: 15, weight: .medium))
                                        Text(sk.backboneEventIds.map { id in byId[id]?.degree?.display ?? "?" }.joined(separator: " → "))
                                            .font(.control13).foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                if !sk.relations.isEmpty {
                                    DisclosureGroup("逐个装饰和弦（\(sk.relations.count)）") {
                                        VStack(alignment: .leading, spacing: 3) {
                                            ForEach(sk.relations, id: \.eventId) { r in
                                                let ev = byId[r.eventId]
                                                let pos = ev.flatMap { e in item.timing.map { harmony.position(of: e.startUs, grid: $0.grid) } } ?? ""
                                                Text("· \(pos.replacingOccurrences(of: " ", with: "")) \(ev?.symbol ?? "?")\(r.targetEventId.flatMap { byId[$0]?.symbol }.map { " → \($0)" } ?? "")（\(relationName(r.kind))）：\(r.reason)")
                                                    .font(.caption12).foregroundStyle(Theme.textSecondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .font(.caption12).foregroundStyle(Theme.textSecondary)
                                }
                                if let vs = sk.voicings, !vs.isEmpty {
                                    VoicingList(item: item, harmony: harmony, voicings: vs)
                                }
                                if let a = sk.alternatives.first {
                                    Text("另一种看法：" + a.backboneEventIds.map { (byId[$0]?.symbol ?? "?").withSharps }.joined(separator: " → ") + "。\(a.reason.withSharps)")
                                        .font(.control13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            RichTextView(text: sk.explanation, linkedEvents: linked)
                                .padding(.top, 20)
                                .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
                            if let tags = sk.error, tags.hasPrefix("建议标签：") {
                                HStack(spacing: 8) {
                                    Text("建议标签").font(.caption12).foregroundStyle(Theme.textMuted)
                                        .help("模型的建议，点了才会加入骨架标签")
                                    ForEach(tags.dropFirst(5).split(separator: "、").map(String.init), id: \.self) { t in
                                        Button { var i = item; if !i.skeletonTags.contains(t) { i.skeletonTags.append(t); model.save(i) } } label: {
                                            Label(t, systemImage: "plus").labelStyle(.titleAndIcon)
                                        }
                                        .buttonStyle(SecondaryButtonStyle(compact: true))
                                    }
                                }
                            }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 24)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
                }
            } else if !model.skeletonRunning.contains(item.id) {
                Text("还没生成。连接 Codex 或 Claude Code 后可以生成，不连接也不影响笔记和标签").font(.caption12).foregroundStyle(Theme.textMuted)
            }
        }
        .onAppear { if provider.isEmpty { provider = model.settings.defaultProvider } }
    }

    /// The chosen provider's name; its state only when it can't be used right now.
    private var providerLabel: String {
        guard let p = model.providers[provider] else { return "选择模型" }
        let state = model.providerStatus[provider]?.state
        return p.displayName + (state == .connected ? "" : "（\(state?.display ?? "…")）")
    }

    private var linked: [String: String] {
        var d: [String: String] = [:]
        for e in harmony.events { if let s = e.symbol, d[s] == nil { d[s] = "\(item.id.uuidString)|\(e.id)" } }
        return d
    }

    private func relationName(_ k: String) -> String {
        switch k { case "passing": "经过"; case "connecting": "连接"; case "substitute": "替代"; default: "色彩变化" }
    }
}

// MARK: - Free notes

struct NotesEditor: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    @ViewState private var text = ""
    @ViewState private var editing = false
    @ViewState private var saveTask: Task<Void, Never>?
    @ViewState private var loaded = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("自由笔记").font(.sectionHeading)
                    .help("和声、旋律听感、voicing、配器、编曲、混音和练习想法。和弦名会自动变成可试听的卡片")
                Spacer()
                // Preview by default; editing is an explicit step.
                if editing {
                    Button("完成") { saveNow(); editing = false }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button { editing = true; focused = true } label: { Label("编辑", systemImage: "square.and.pencil") }
                        .buttonStyle(.plain).font(.caption12).foregroundStyle(Theme.textSecondary)
                }
            }
            if editing {
                TextEditor(text: $text).font(.body14).frame(minHeight: 180)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.controlBorder.opacity(0.5)))
                Text("⌘↩ 完成").font(.caption12).foregroundStyle(Theme.textSecondary)
            } else if text.isEmpty {
                Button { editing = true; focused = true } label: {
                    Text("还没有笔记，点这里开始写").font(.control13).foregroundStyle(Theme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Card { RichTextView(text: text).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .onAppear { if !loaded { text = model.noteDocument(item.id).text; loaded = true } }
        .onChange(of: text) { _, t in
            saveTask?.cancel()
            saveTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                if Task.isCancelled { return }
                var d = model.noteDocument(item.id); d.text = t; model.saveNote(d)
            }
        }
        .onDisappear { saveNow() }
    }

    private func saveNow() {
        saveTask?.cancel()
        var d = model.noteDocument(item.id)
        if d.text != text { d.text = text; model.saveNote(d) }
    }
}

// MARK: - Timing after confirmation

/// 速度网格: BPM, first beat, meter and key, with the bar lines drawn over the clip's notes as
/// they are typed, so a wrong tempo shows before it is saved. Bar 1 itself is picked on the roll
/// (the same sheet as 笔记页「重新选择第 1 小节」). Saving confirms the meter too.
struct TimingEditor: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    @ViewState private var bpmText = ""
    @ViewState private var originText = ""
    @ViewState private var numerator = 4
    @ViewState private var denominator = 4
    @ViewState private var tonic = 0
    @ViewState private var flats = false
    @ViewState private var mode: Mode = .major
    @ViewState private var pickingBarOne = false

    private var saved: TimingConfirmation? { item.timing }
    private var bpm: Double? { Tempo.parseUserBpm(bpmText).flatMap { $0 >= 20 && $0 <= 400 ? $0 : nil } }
    private var originUs: Int64? {
        Double(originText.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 0 ? Int64(($0 * 1000).rounded()) : nil }
    }
    private var key: KeySignature { KeySignature(tonic: tonic, tonicName: Pitch.name(pc: tonic, flats: flats), mode: mode) }

    /// The timing as typed; nil while a number doesn't parse.
    private var draft: TimingConfirmation? {
        guard var t = saved, let bpm, let originUs else { return nil }
        t.bpm = bpm; t.beatOriginUs = originUs; t.meter = Meter(numerator, denominator); t.key = key
        return t
    }

    private var issue: String? {
        if bpm == nil { return "BPM 要填 20 到 400 之间的数" }
        if originUs == nil { return "第一拍要填毫秒数" }
        return nil
    }

    /// What differs from the saved timing, as "BPM 140 → 70".
    private var changes: [String] {
        guard let s = saved, let d = draft else { return [] }
        var out: [String] = []
        if abs(d.bpm - s.bpm) > 0.001 { out.append("BPM \(ClipCard.bpm(s.bpm)) → \(ClipCard.bpm(d.bpm))") }
        if d.beatOriginUs != s.beatOriginUs { out.append("第一拍 \(Self.ms(s.beatOriginUs)) → \(Self.ms(d.beatOriginUs)) ms") }
        if d.meter != s.meter { out.append("拍号 \(s.meter.display) → \(d.meter.display)") }
        if d.key.tonic != s.key.tonic || d.key.mode != s.key.mode || d.key.tonicName != s.key.tonicName {
            out.append("调性 \(s.key.display.withSharps) → \(d.key.display.withSharps)")
        }
        return out
    }

    private var dirty: Bool { issue != nil || !changes.isEmpty }
    private var canSave: Bool { issue == nil && (!changes.isEmpty || saved?.meterConfirmed == false) }

    /// Bar 1 as saved; before one is set, where the harmony put it, else the first beat.
    private var anchorUs: Int64? { saved?.barAnchorUs ?? model.latestHarmony(item.id)?.barAnchorUs }

    private var previewGrid: BeatGrid? {
        guard let d = draft ?? saved else { return nil }
        var g = d.grid
        if g.barAnchorUs == nil { g.barAnchorUs = anchorUs ?? g.beatOriginUs }
        return g.anchoredOnBeat
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("网格预览").font(.sectionHeading)
                        Text("按下面的设置把小节线画在音符上，改了马上跟着动；只改网格和级数，不动音频和 MIDI")
                            .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
                    }
                    if let g = previewGrid {
                        GridPreview(notes: model.confirmedMidi(item)?.notes ?? [], grid: g, durationUs: item.durationUs)
                            .frame(height: 196)
                    }
                }
                HStack(alignment: .top, spacing: 32) {
                    group("速度") {
                        row("BPM", help: "每分钟多少个四分音符") {
                            TextField("", text: $bpmText).fieldBox(width: 88, changed: saved.map { bpm != nil && abs(bpm! - $0.bpm) > 0.001 } ?? false)
                        }
                        row("第一拍", help: "网格的第一拍落在片段里的哪个时间") {
                            TextField("", text: $originText).fieldBox(width: 88, changed: saved.map { originUs != nil && originUs != $0.beatOriginUs } ?? false)
                            Text("ms").font(.caption12).foregroundStyle(Theme.textMuted)
                        }
                    }
                    group("小节") {
                        row("拍号") {
                            Menu {
                                Picker("", selection: $numerator) { ForEach(1...15, id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.inline).labelsHidden()
                            } label: { FieldMenuLabel(text: "\(numerator)", changed: numerator != saved?.meter.numerator) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            Text("/").font(.control13).foregroundStyle(Theme.textMuted)
                            Menu {
                                Picker("", selection: $denominator) { ForEach([2, 4, 8, 16], id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.inline).labelsHidden()
                            } label: { FieldMenuLabel(text: "\(denominator)", changed: denominator != saved?.meter.denominator) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            if saved?.meterConfirmed == false {
                                Text("未确认，保存即确认").font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
                            }
                        }
                        row("第 1 小节") {
                            if let a = anchorUs {
                                Text(Self.ms(a)).font(.mono13)
                                Text("ms").font(.caption12).foregroundStyle(Theme.textMuted)
                            } else {
                                Text("还没定").font(.control13).foregroundStyle(Theme.textMuted)
                            }
                            Button("在卷帘上重选…") { pickingBarOne = true }
                                .buttonStyle(SecondaryButtonStyle(compact: true)).padding(.leading, 4)
                                .disabled(model.confirmedMidi(item) == nil)
                                .help("对着 MIDI 点出第 1 小节从哪个音开始，可以带节拍器播放核对")
                        }
                    }
                    group("调性") {
                        row("主音") {
                            Menu {
                                Picker("", selection: $tonic) { ForEach(0..<12, id: \.self) { Text(Pitch.name(pc: $0, flats: flats).withSharps).tag($0) } }
                                    .pickerStyle(.inline).labelsHidden()
                            } label: { FieldMenuLabel(text: Pitch.name(pc: tonic, flats: flats).withSharps, changed: tonic != saved?.key.tonic) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            MiniSegments(options: [(false, "♯"), (true, "♭")], selection: $flats, keyWidth: 28)
                                .help("主音和和弦名用升号还是降号写")
                        }
                        row("大小调") {
                            MiniSegments(options: [(Mode.major, "大调"), (Mode.minor, "小调")], selection: $mode)
                        }
                    }
                }
                .padding(.top, 32)
                footer.padding(.top, 24)
            }
            .padding(.horizontal, 32).padding(.vertical, 24)
        }
        .onAppear(perform: load)
        .onChange(of: item.timing) { _, _ in if !dirty { load() } }
        .sheet(isPresented: $pickingBarOne) {
            BarOneView(item: item, confirmTitle: "就从这里开始",
                       onConfirm: { us in model.changeBarOne(item.id, atUs: us); pickingBarOne = false },
                       onKeep: { pickingBarOne = false })
                .padding(20).frame(width: 760).environment(model)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let issue {
                Text(issue).font(.control13).foregroundStyle(Theme.warning)
            } else if !changes.isEmpty {
                Text(changes.joined(separator: "；")).font(.control13).foregroundStyle(Theme.textPrimary).lineLimit(1)
            }
            Text(changes.isEmpty && saved?.meterConfirmed == false ? "拍号还没确认，预览对得上就直接保存" : "保存后和弦分组要重新核对，可以在笔记页重新分析")
                .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            Spacer(minLength: 16)
            if dirty {
                Button("还原") { load() }.buttonStyle(.plain).font(.control13).foregroundStyle(Theme.textSecondary)
            }
            Button("保存") { save() }.buttonStyle(PrimaryButtonStyle()).disabled(!canSave)
        }
        .frame(height: 56)
        .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption12).foregroundStyle(Theme.textMuted).padding(.bottom, 4)
            content()
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
    }

    private func row<C: View>(_ label: String, help: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.control13).foregroundStyle(Theme.textSecondary).frame(width: 72, alignment: .leading)
                .help(help ?? "")
            content()
        }
        .frame(height: 36)
    }

    /// Milliseconds without trailing zeros: 745.715, 500.
    static func ms(_ us: Int64) -> String {
        var s = String(format: "%.3f", Double(us) / 1000)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private func load() {
        guard let t = item.timing else { return }
        bpmText = String(format: "%.1f", t.bpm); originText = Self.ms(t.beatOriginUs)
        numerator = t.meter.numerator; denominator = t.meter.denominator
        tonic = t.key.tonic; mode = t.key.mode; flats = t.key.tonicName.contains("♭") || t.key.tonicName.contains("b")
        // MUSICNOTE_BPM: snapshot the page with an unsaved tempo.
        if let b = ProcessInfo.processInfo.environment["MUSICNOTE_BPM"] { bpmText = b }
    }

    private func save() {
        guard var t = draft else { return }
        t.meterConfirmed = true
        t.confirmedAt = Date()
        model.updateTiming(item.id, timing: t)
    }
}

/// The clip's notes with the bar and beat lines of a grid over them, read-only: bar 1 a little
/// stronger, the pickup before it shaded. Drawn across the whole clip.
struct GridPreview: View {
    var notes: [MidiNote]
    var grid: BeatGrid
    var durationUs: Int64

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let total = Double(max(1, durationUs))
            let x = { (us: Int64) -> CGFloat in w * CGFloat(Double(us) / total) }
            let anchor = grid.barAnchorUs ?? grid.beatOriginUs
            let pitched = notes.filter { $0.instrument != "drums" && $0.instrument != "voice" }
            let lo = (pitched.map(\.pitch).min() ?? 48) - 1, hi = (pitched.map(\.pitch).max() ?? 72) + 1
            let rollTop: CGFloat = 32
            let row = (h - rollTop - 8) / CGFloat(max(1, hi - lo + 1))

            if x(anchor) > 0 {
                ctx.fill(Path(CGRect(x: 0, y: 0, width: x(anchor), height: h)), with: .color(Theme.textPrimary.opacity(0.04)))
                if x(anchor) > 32 {
                    ctx.draw(Text("弱起").font(.system(size: 10)).foregroundColor(Theme.textMuted), at: CGPoint(x: 6, y: 6), anchor: .topLeading)
                }
            }
            ctx.fill(Path(CGRect(x: 0, y: 24, width: w, height: 1)), with: .color(Theme.textPrimary.opacity(0.08)))

            // Bars and beats counted from bar 1; a beat is the meter's note value (an eighth in 6/8).
            let barUs = grid.beatUs * grid.meter.quarterBeatsPerBar
            let unitUs = grid.beatUs * 4 / Double(max(1, grid.meter.denominator))
            let barPx = Double(w) * barUs / total
            if barUs > 0 {
                var b = Int(floor(Double(-anchor) / barUs))
                while true {
                    let start = Double(anchor) + Double(b) * barUs
                    if start > total { break }
                    if Double(w) * unitUs / total >= 6 {
                        for j in 1..<max(1, grid.meter.numerator) {
                            let t = start + Double(j) * unitUs
                            if t > 0, t < total {
                                ctx.fill(Path(CGRect(x: x(Int64(t)), y: 25, width: 1, height: h - 25)), with: .color(Theme.textPrimary.opacity(0.05)))
                            }
                        }
                    }
                    if start >= 0 {
                        ctx.fill(Path(CGRect(x: x(Int64(start)), y: 0, width: 1, height: h)),
                                 with: .color(Theme.textPrimary.opacity(b == 0 ? 0.45 : 0.2)))
                        if b >= 0, barPx >= 22 || b % 4 == 0 {
                            ctx.draw(Text("\(b + 1)").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundColor(Theme.textSecondary),
                                     at: CGPoint(x: x(Int64(start)) + 4, y: 5), anchor: .topLeading)
                        }
                    }
                    b += 1
                }
            }

            for n in pitched {
                let r = CGRect(x: x(n.startUs) + 0.5, y: rollTop + CGFloat(hi - n.pitch) * row + 0.5,
                               width: max(2, x(n.endUs) - x(n.startUs) - 1), height: max(2, row - 1))
                ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(Theme.noteFill))
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("网格预览：音符和按当前设置画的小节线")
    }
}

// MARK: - Harmony edits

extension AppModel {
    /// Edits one event in the latest harmony revision; `rename` re-runs naming (e.g. after exclusions).
    func updateEvent(_ itemId: UUID, eventId: String, rename: Bool = false, _ f: @escaping (inout ChordEvent, KeySignature) -> Void) {
        guard var h = latestHarmony(itemId), let idx = h.events.firstIndex(where: { $0.id == eventId }), let item = item(itemId) else { return }
        let key = item.timing?.key ?? h.key
        f(&h.events[idx], key)
        saveHarmony(h)
        if rename, let midi = confirmedMidi(item) {
            let ev = h.events[idx]
            Task {
                let renamed = await pipeline.renameEvent(ev, notes: midi.notes, key: key)
                guard var cur = latestHarmony(itemId), let j = cur.events.firstIndex(where: { $0.id == eventId }) else { return }
                cur.events[j] = renamed
                saveHarmony(cur)
            }
        }
    }

    func mergeEvent(_ itemId: UUID, eventId: String) {
        guard var h = latestHarmony(itemId), let i = h.events.firstIndex(where: { $0.id == eventId }), i + 1 < h.events.count,
              let item = item(itemId), let midi = confirmedMidi(item) else { return }
        var a = h.events[i]
        let b = h.events[i + 1]
        a.endUs = b.endUs
        a.noteIds = Array(Set(a.noteIds + b.noteIds))
        for (k, v) in b.noteRoles where a.noteRoles[k] == nil { a.noteRoles[k] = v }
        a.manualOverride = false
        h.events.remove(at: i + 1)
        h.events[i] = a
        for k in h.events.indices { h.events[k].order = k }
        saveHarmony(h)
        let key = item.timing?.key ?? h.key
        Task {
            let renamed = await pipeline.renameEvent(a, notes: midi.notes, key: key)
            guard var cur = latestHarmony(itemId), let j = cur.events.firstIndex(where: { $0.id == a.id }) else { return }
            cur.events[j] = renamed
            saveHarmony(cur)
        }
    }

    /// Moves the boundary between two adjacent chords; both are re-named from the notes they now hold.
    func moveEventBoundary(_ itemId: UUID, left: String, right: String, to t: Int64) {
        guard var h = latestHarmony(itemId), let item = item(itemId), let midi = confirmedMidi(item),
              let i = h.events.firstIndex(where: { $0.id == left }), let j = h.events.firstIndex(where: { $0.id == right }), j == i + 1,
              t > h.events[i].startUs, t < h.events[j].endUs else { return }
        h.events[i].endUs = t
        h.events[j].startUs = t
        let beatUs = item.timing?.grid.beatUs ?? 500_000
        let pitched = midi.notes.filter { $0.instrument != "drums" && $0.instrument != "voice" }
        for k in [i, j] {
            let e = h.events[k]
            h.events[k].noteIds = ChordGrouper.members(pitched, start: e.startUs, end: e.endUs, beatUs: beatUs).map(\.id)
            h.events[k].excludedNoteIds = e.excludedNoteIds.filter { h.events[k].noteIds.contains($0) }
        }
        saveHarmony(h)
        let key = item.timing?.key ?? h.key
        let touched = [h.events[i], h.events[j]]
        Task {
            for e in touched {
                let renamed = await pipeline.renameEvent(e, notes: midi.notes, key: key)
                guard var cur = latestHarmony(itemId), let k = cur.events.firstIndex(where: { $0.id == e.id }) else { continue }
                cur.events[k] = renamed
                saveHarmony(cur)
            }
        }
    }

    func splitEvent(_ itemId: UUID, eventId: String, at position: Int64? = nil) {
        guard var h = latestHarmony(itemId), let i = h.events.firstIndex(where: { $0.id == eventId }),
              let item = item(itemId), let midi = confirmedMidi(item) else { return }
        let ev = h.events[i]
        var mid = (ev.startUs + ev.endUs) / 2
        if let p = position, p > ev.startUs, p < ev.endUs { mid = p }
        else if let g = item.timing?.grid { let s = g.snap(us: mid, division: 1); if s > ev.startUs && s < ev.endUs { mid = s } }
        let inEvent = midi.notes.filter { ev.noteIds.contains($0.id) }
        let beatUs = item.timing?.grid.beatUs ?? 500_000
        var a = ev, b = ev
        a.endUs = mid; b.startUs = mid
        a.noteIds = ChordGrouper.members(inEvent, start: a.startUs, end: mid, beatUs: beatUs).map(\.id)
        b.noteIds = ChordGrouper.members(inEvent, start: mid, end: b.endUs, beatUs: beatUs).map(\.id)
        b.id = ev.id + "b"
        while h.events.contains(where: { $0.id == b.id }) { b.id += "b" }
        a.manualOverride = false; b.manualOverride = false
        h.events[i] = a
        h.events.insert(b, at: i + 1)
        for k in h.events.indices { h.events[k].order = k }
        saveHarmony(h)
        let key = item.timing?.key ?? h.key
        Task {
            for e in [a, b] {
                let renamed = await pipeline.renameEvent(e, notes: midi.notes, key: key)
                guard var cur = latestHarmony(itemId), let j = cur.events.firstIndex(where: { $0.id == e.id }) else { continue }
                cur.events[j] = renamed
                saveHarmony(cur)
            }
        }
    }

    /// Writes the estimated bar line into the confirmed timing (grouping already used it).
    func adoptBarAnchor(_ itemId: UUID, _ anchorUs: Int64) {
        guard var item = item(itemId), var t = item.timing else { return }
        t.barAnchorUs = anchorUs
        item.timing = t
        save(item)
        if var h = latestHarmony(itemId) { h.params["barAnchorEstimated"] = "0"; h.timingRevision = item.timingRevision; saveHarmony(h) }
    }

    /// Key change only re-derives degrees and spellings; groups, notes and overrides stay.
    func recomputeDegrees(_ itemId: UUID) {
        guard let item = item(itemId), let key = item.timing?.key, var h = latestHarmony(itemId) else { return }
        h.key = key
        for i in h.events.indices { h.events[i].degree = h.events[i].symbol.flatMap { Degrees.label(symbol: $0, key: key) } }
        h.needsReview.removeAll { $0.contains("调性") }
        saveHarmony(h)
    }
}

struct KeyCorrectionCard: View {
    var title: String
    var reason: String
    var apply: () -> Void
    var applyTitle: String
    var dismiss: (() -> Void)?
    /// The block it rests on: the page's surface, or a raised step inside a panel.
    var fill: Color = Theme.surface
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(Theme.warning).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if !reason.isEmpty { Text(reason).font(.control13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 16)
            HStack(spacing: 12) {
                Button(applyTitle, action: apply).buttonStyle(SecondaryButtonStyle(compact: true))
                if let dismiss { Button("保持当前调", action: dismiss).buttonStyle(.plain).font(.caption12).foregroundStyle(Theme.textSecondary) }
            }
            .fixedSize()
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
    }
}

/// Voicings worth learning: chord, where it is, the actual notes low → high, and why it sounds good.
struct VoicingList: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var harmony: HarmonyRevision
    var voicings: [SkeletonVoicing]

    var body: some View {
        let byId = Dictionary(uniqueKeysWithValues: harmony.events.map { ($0.id, $0) })
        let notes = model.confirmedMidi(item)?.notes ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("值得学的 voicing").font(.system(size: 13, weight: .medium))
            ForEach(voicings, id: \.eventId) { v in
                if let e = byId[v.eventId] {
                    let members = notes.filter { e.noteIds.contains($0.id) }
                    let pitches = Array(Set(members.map(\.pitch))).sorted()
                    HStack(alignment: .top, spacing: 10) {
                        Button { AudioEngine.shared.playChord(pitches) } label: {
                            Image(systemName: "play.circle").font(.system(size: 15)).foregroundStyle(Theme.textSecondary).contentShape(Rectangle())
                        }
                            .buttonStyle(.plain).help("按实际按法发声")
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text((e.symbol ?? "?").withSharps).font(.system(size: 14, weight: .medium))
                                Text(item.timing.map { harmony.position(of: e.startUs, grid: $0.grid) } ?? "").font(.caption12).foregroundStyle(Theme.textMuted)
                                Text(pitches.map { Pitch.noteName($0, flats: Pitch.prefersFlats(item.timing?.key)).withSharps }.joined(separator: " "))
                                    .font(.mono13).foregroundStyle(Theme.textSecondary)
                            }
                            Text(v.description.withSharps).font(.control13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .contentShape(Rectangle())
                    .onDrag {   // into 灵感进行: the same notes ▶ plays
                        let beats = (item.timing?.grid.beatUs).map { Double(e.durationUs) / $0 } ?? 4
                        let p = ChordDragPayload(chords: [InspirationChord(symbol: e.symbol ?? "?", startQ: 0, lengthQ: max(0.5, (beats * 2).rounded() / 2),
                                                                           pitches: pitches, sourceLabel: "\(model.song(item.songId)?.title ?? item.title) \(item.timing.map { harmony.position(of: e.startUs, grid: $0.grid) } ?? "")",
                                                                           sourceAnalysisId: item.id)],
                                                 wholeBar: false, bpm: item.timing?.bpm)
                        model.beginChordDrag(p)
                        return NSItemProvider(object: p.encoded as NSString)
                    }
                    .help("拖进灵感进行")
                }
            }
        }
    }
}

/// Shown when the chords keep changing away from beat 1: the bar lines (not the chords) are
/// probably off. One click moves them; note times never change.
struct BarLineHint: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    @AppStorage("barHintDismissed") private var dismissed = "" // "itemId:timingRevision" entries

    private var key: String { "\(item.id.uuidString):\(item.timingRevision)" }

    var body: some View {
        if !dismissed.contains(key), let (r, _) = model.barLineCheck(item), let shift = r.suggestion {
            BarShiftCard(text: String(format: "换和弦点和低音换音大多落在现在的%@（%.0f%%），第 1 拍上只有 %.0f%%。和弦的时间没错，是小节线放偏了：和弦会显示成从小节中间开始、跨小节延续。",
                                      r.best.shiftBeats == r.best.shiftBeats.rounded() ? "第 \(Int(r.best.shiftBeats) + 1) 拍" : "第 \(Int(r.best.shiftBeats) + 1) 拍后半",
                                      r.best.share * 100, r.currentShare * 100),
                         shift: shift, apply: { model.shiftBarLine(item.id, beats: shift) },
                         dismiss: { dismissed += " " + key })
        }
    }
}

struct BarShiftCard: View {
    var text: String
    var shift: Double
    var apply: () -> Void
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "metronome").foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 4) {
                Text("小节线可能放错了").font(.system(size: 13, weight: .semibold))
                Text(text).font(.caption12).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("小节线\(shift > 0 ? "后移" : "前移") \(BarEvidence.beatText(abs(shift))) 拍") { apply() }.buttonStyle(PrimaryButtonStyle())
            if let dismiss { Button("保持现状") { dismiss() }.buttonStyle(SecondaryButtonStyle(compact: true)) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.warning.opacity(0.1)))
    }
}
