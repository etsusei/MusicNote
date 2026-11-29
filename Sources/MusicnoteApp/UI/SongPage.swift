import MusicnoteCore
import SwiftUI
import UniformTypeIdentifiers

struct SongPage: View {
    @Environment(AppModel.self) private var model
    @ViewState var song: Song
    @ViewState private var newTag = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 24) {
                    CoverView(song: song, size: 96)
                        .onTapGesture { pickCover() }
                        .help("点击从图片导入封面")
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("歌名", text: $song.title).font(.system(size: 28, weight: .medium)).textFieldStyle(.plain)
                        HStack(spacing: 8) {
                            TextField(text: $song.artist, prompt: Text("歌手").foregroundStyle(Theme.textMuted)) { Text("歌手") }
                                .textFieldStyle(.plain).fixedSize()
                            Text("·").foregroundStyle(Theme.textMuted)
                            TextField(text: $song.album, prompt: Text("专辑").foregroundStyle(Theme.textMuted)) { Text("专辑") }
                                .textFieldStyle(.plain).fixedSize()
                        }
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        TagEditor(tags: $song.tags, placeholder: "+ 标签")
                    }
                }
                .onChange(of: song) { _, s in model.save(s) }

                let items = model.items(of: song.id)
                HStack(alignment: .center) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("片段").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.textPrimary)
                        if !items.isEmpty { Text("\(items.count)").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.textMuted) }
                    }
                    Spacer()
                    let reusable = model.reusableClips(of: song)
                    if reusable.isEmpty {
                        Button("新增分析…") { model.addAnalysis(to: song) }.buttonStyle(PrimaryButtonStyle())
                            .help("选一段本地音频，圈出想学的片段")
                    } else {
                        Menu {
                            NewClipMenuItems(song: song, clips: reusable)
                        } label: {
                            Text("新增分析")
                        }
                        .menuStyle(.button).buttonStyle(PrimaryButtonStyle()).fixedSize()
                        .help("沿用已截取的音频，或选择其他音频文件")
                    }
                }
                .padding(.top, 40)

                VStack(alignment: .leading, spacing: 12) {
                    if items.isEmpty {
                        Card { Text("还没有片段。点「新增分析」选一段本地音频，圈出想学的部分").foregroundStyle(Theme.textSecondary) }
                    }
                    // A file name only tells clips apart when they come from different files.
                    let showFile = Set(items.map(\.source.fileName)).count > 1
                    ForEach(items) { item in
                        ClipCard(item: item, showFile: showFile)
                    }
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 32)
        }
        .mediaFileDrop("松开以给这首歌新增片段") { model.addDroppedAnalysis(to: song, $0) }
    }

    private func pickCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let name = song.id.uuidString + "-" + UUID().uuidString.prefix(6) + "." + url.pathExtension
        try? data.write(to: model.paths.covers.appendingPathComponent(name))
        if let old = song.coverFile { model.paths.removeOwned(model.paths.covers.appendingPathComponent(old)) }
        song.coverFile = name
    }
}

/// Tags are typed and saved by the user only; display keeps the original text.
struct TagEditor: View {
    @Binding var tags: [String]
    var placeholder: String
    @ViewState private var text = ""

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { t in
                HStack(spacing: 3) {
                    Text(t).font(.caption12)
                    Button { tags.removeAll { $0 == t } } label: { Image(systemName: "xmark").font(.system(size: 9)) }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.selectionFill))
            }
            TextField(text: $text, prompt: Text(placeholder).foregroundStyle(Theme.textMuted)) { Text(placeholder) }
                .textFieldStyle(.plain).font(.caption12).frame(width: 140)
                .onSubmit {
                    let t = text.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty, !tags.contains(where: { TagText.normalize($0) == TagText.normalize(t) }) { tags.append(t) }
                    text = ""
                }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width, x > 0 { x = 0; y += lineH + spacing; lineH = 0 }
            x += s.width + spacing; lineH = max(lineH, s.height)
        }
        return CGSize(width: width, height: y + lineH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += lineH + spacing; lineH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; lineH = max(lineH, s.height)
        }
    }
}

/// 新增分析 choices: start from one of the song's clips (same audio, same selection), or pick a file.
struct NewClipMenuItems: View {
    @Environment(AppModel.self) private var model
    var song: Song
    var clips: [AnalysisItem]

    var body: some View {
        Section("沿用已截取的音频和范围") {
            ForEach(clips) { c in
                Button("\(c.title)：\(formatTime(us: c.trimStartUs))–\(formatTime(us: c.trimEndUs)) · \(c.source.fileName)") {
                    model.addAnalysis(to: song, like: c)
                }
            }
        }
        Divider()
        Button("选择其他音频文件…") { model.addAnalysis(to: song) }
    }
}

/// One clip on the song page: its name and range, a line of quiet facts, and its chords set
/// out bar by bar like a lead sheet. The chords are what the page is for, so they carry the
/// weight; everything else stays secondary.
struct ClipCard: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var showFile: Bool
    @ViewState private var hovering = false

    var body: some View {
        Button { model.route = .analysis(item.id) } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 10) {
                    Group {
                        if model.jobs[item.id] != nil { ProgressView().controlSize(.mini) } else { StatusDot(state: item.state) }
                    }
                    .frame(width: 8)
                    Text(item.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text("\(formatTime(us: item.trimStartUs, millis: false))–\(formatTime(us: item.trimEndUs, millis: false))")
                        .font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.textMuted)
                    if item.state != .ready {
                        Text(item.state.display).font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                    }
                    Spacer(minLength: 16)
                    Text(facts).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                if let h = model.latestHarmony(item.id), h.events.contains(where: { $0.symbol != nil }) {
                    ChordStrip(item: item, harmony: h)
                }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.textPrimary.opacity(hovering ? 0.03 : 0)))
                .shadow(color: Theme.shadow.opacity(Theme.shadowOpacity), radius: 8, y: 2))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    /// Key and tempo, the transcribed stems, skeleton tags, and the file when clips differ in it.
    private var facts: String {
        var parts: [String] = []
        if let t = item.timing { parts.append("\(t.key.display.replacingOccurrences(of: "#", with: "♯")) · \(Self.bpm(t.bpm)) BPM") }
        if item.selectedStem != nil { parts.append(item.stemLabel) }
        parts += item.skeletonTags
        if showFile { parts.append(item.source.fileName) }
        return parts.joined(separator: " · ")
    }

    /// "140" for a whole tempo, "92.5" otherwise.
    static func bpm(_ b: Double) -> String {
        abs(b - b.rounded()) < 0.05 ? String(Int(b.rounded())) : String(format: "%.1f", b)
    }
}

/// A clip's opening bars as a lead-sheet line: bar lines between bars, each bar holding the
/// chords that start in it. A bar a chord rings through stays empty, as on paper. Without a
/// beat grid the chords simply follow one another, one to a cell.
struct ChordStrip: View {
    var item: AnalysisItem
    var harmony: HarmonyRevision
    static let maxBars = 8

    var body: some View {
        let line = Theme.textPrimary.opacity(0.16)
        let all = Self.bars(item, harmony)
        GeometryReader { geo in
            // As many bars as the width holds at a readable size; busy bars need more room,
            // so a clip with four chords to a bar shows fewer bars rather than squeezing names.
            let layout = Self.layout(all, width: geo.size.width)
            HStack(spacing: 0) {
                ForEach(Array(all.prefix(layout.bars).enumerated()), id: \.offset) { _, chords in
                    HStack(spacing: layout.gap) {
                        ForEach(Array(chords.enumerated()), id: \.offset) { _, s in ChordName(symbol: s, size: layout.size) }
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { Rectangle().fill(line).frame(width: 1) }
                    .clipped()
                }
            }
            .overlay(alignment: .trailing) { Rectangle().fill(line).frame(width: 1) }
        }
        .frame(height: 44)
    }

    /// Bars shown, type size and gap for a width: the largest size at which the busiest bar
    /// still fits, keeping at least four bars (or all there are) whenever a size allows it.
    static func layout(_ bars: [[String]], width: CGFloat) -> (bars: Int, size: CGFloat, gap: CGFloat) {
        guard !bars.isEmpty, width > 0 else { return (bars.count, 17, 12) }
        func need(_ chords: [String], size: CGFloat, gap: CGFloat) -> CGFloat {
            // Rough advance of a medium-weight chord symbol: ~0.62 em per character.
            28 + chords.reduce(0) { $0 + CGFloat($1.count) * size * 0.62 } + gap * CGFloat(max(0, chords.count - 1))
        }
        for (size, gap) in [(17.0, 12.0), (15, 10), (13, 8)] as [(CGFloat, CGFloat)] {
            for n in stride(from: min(bars.count, maxBars), through: min(bars.count, 4), by: -1) {
                let busiest = bars.prefix(n).map { need($0, size: size, gap: gap) }.max() ?? 0
                if busiest <= width / CGFloat(n) { return (n, size, gap) }
            }
        }
        return (min(bars.count, 4), 13, 8)
    }

    static func bars(_ item: AnalysisItem, _ harmony: HarmonyRevision) -> [[String]] {
        let events = harmony.events.filter { $0.symbol != nil }.sorted { $0.startUs < $1.startUs }
        guard let first = events.first else { return [] }
        guard let g = HarmonySection.grid(item, harmony), g.bpm > 0 else {
            return events.prefix(6).map { [$0.symbol ?? ""] }
        }
        // Chords pushed an eighth ahead of the beat belong to the bar they lead into.
        func barOf(_ us: Int64) -> Int {
            Int(floor((g.q(atUs: us) + 0.5 - g.barAnchorQ) / g.meter.quarterBeatsPerBar))
        }
        let start = barOf(first.startUs)
        var out: [[String]] = []
        for e in events {
            let b = barOf(e.startUs) - start
            guard b < maxBars else { break }
            while out.count <= b { out.append([]) }
            out[b].append(e.symbol ?? "")
        }
        return out
    }
}

/// A chord symbol with its bass note a step quieter: "Em9" then "/G".
struct ChordName: View {
    var symbol: String
    var size: CGFloat = 17
    var body: some View {
        let shown = symbol.replacingOccurrences(of: "#", with: "♯")
        // The bass is after the last slash, and only when a note name follows ("A6/9" has none).
        let cut = shown.lastIndex(of: "/").flatMap { i -> String.Index? in
            let next = shown.index(after: i)
            return next < shown.endIndex && "ABCDEFG".contains(shown[next]) ? i : nil
        }
        let head = Text(cut.map { String(shown[..<$0]) } ?? shown).foregroundStyle(Theme.textPrimary)
        let text = cut.map { head + Text(String(shown[$0...])).foregroundStyle(Theme.textSecondary) } ?? head
        text.font(.system(size: size, weight: .medium)).lineLimit(1).fixedSize()
    }
}
