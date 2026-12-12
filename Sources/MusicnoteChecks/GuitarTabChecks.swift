import Foundation
import MusicnoteCore

/// Reading the model's tab.json: string/fret/pitch agree, bad notes are dropped and reported.
func runGuitarTabChecks() {
    let json = """
    {"capoNote":"不夹","tracks":[
      {"name":"吉他 1（左）","side":"left","capo":0,"notes":[
        {"start":1.0,"end":1.5,"string":3,"fret":7,"pitch":62,"velocity":90,"tech":["hammer"]},
        {"start":0.5,"end":0.9,"string":6,"fret":0,"pitch":40,"tech":["palm_mute","nonsense"]},
        {"start":2.0,"end":2.4,"string":2,"fret":5,"pitch":70,"tech":["bend"],"bend":1},
        {"start":3.0,"end":3.2,"string":7,"fret":1,"pitch":41},
        {"start":99.0,"end":99.5,"string":1,"fret":0,"pitch":64}
      ]},
      {"name":"吉他 2（右）","side":"right","capo":2,"notes":[
        {"start":1.0,"end":2.0,"string":1,"fret":3,"pitch":69}
      ]},
      {"name":"空","side":"center","capo":0,"notes":[]}
    ],"summary":"还行","uncertain":[{"track":1,"time":1.0,"question":"推弦还是滑音？"},{"track":9,"time":2,"question":"越界的轨"}]}
    """
    do {
        let p = try GuitarTabFile.parse(Data(json.utf8), durationUs: 10_000_000)
        eq(p.tracks.count, 2, "the empty track is dropped")
        let a = p.tracks[0]
        eq(a.notes.count, 3, "bad string and outside-the-clip notes dropped")
        eq(a.notes.first?.startUs, 500_000, "notes sorted by time")
        eq(a.notes.first?.techniques, [.palmMute], "unknown technique ignored")
        eq(a.notes[2].pitch, 64, "pitch follows string and fret (B string, fret 5)")
        eq(a.notes[2].bend, 1, "bend amount kept")
        eq(p.tracks[1].notes.first?.pitch, 69, "capo 2 on the high E, fret 3 is A4")
        eq(p.tracks[1].side, .right, "side read")
        check(p.warnings.contains { $0.contains("2 个音") } && p.warnings.contains { $0.contains("按弦和品算") }, "drops and fixes reported: \(p.warnings)")
        eq(p.questions.count, 2, "questions kept")
        eq(p.questions[1].track, 1, "an out-of-range track index is clamped")
    } catch { check(false, "parse failed: \(error)") }
    check((try? GuitarTabFile.parse(Data("{\"tracks\":[]}".utf8), durationUs: 1_000_000)) == nil, "no notes is an error")
    check((try? GuitarTabFile.parse(Data("not json".utf8), durationUs: 1_000_000)) == nil, "bad JSON is an error")

    // The bar lines handed to the model are practice's: bar 1 at the anchor, a pickup before it.
    let t = TimingConfirmation(trimRevision: 1, bpm: 120, beatOriginUs: 250_000, meter: .fourFour, meterConfirmed: true,
                               barAnchorUs: 2_250_000, key: KeySignature(tonic: 4, tonicName: "E", mode: .minor))
    let meta = GuitarTabRunner.Meta(title: "t", artist: "", timing: t, durationUs: 7_000_000)
    eq(meta.firstBarSeconds, 2.25, "first bar")
    eq(meta.barLines.map(\.bar), [0, 1, 2, 3], "pickup bar 0 then bars 1–3")
    eq(meta.barLines.first?.seconds, 0.25, "pickup bar starts on the beat origin")
}

/// `guitartab DATA_ROOT ANALYSIS_ID [--effort low|medium|high|xhigh] [--model ID]`: runs the
/// guitar-tab agent on a clip for real and saves the tab (spends Codex quota).
func runGuitarTab(_ args: [String]) async -> Int32 {
    guard args.count >= 3, let id = UUID(uuidString: args[2]) else {
        print("usage: guitartab DATA_ROOT ANALYSIS_ID [--effort low|medium|high|xhigh] [--model ID]"); return 2
    }
    func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let paths = AppPaths(root: URL(fileURLWithPath: args[1]))
    do {
        let store = try Store(url: paths.database)
        guard let item = store.fetch(AnalysisItem.self, id: id) else { print("FAIL clip missing"); return 1 }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let settings = AppSettings.load(paths, defaults: .defaults(projectRoot: root, separatorBinary: root + "/.build/release/StemSeparator"))
        if let why = GuitarTabJob.blocker(item, paths: paths) { print("FAIL \(why)"); return 1 }
        let model = option("--model") ?? settings.guitarTabModel ?? GuitarTabJob.defaultModel
        let effort = option("--effort") ?? settings.guitarTabEffort ?? GuitarTabJob.defaultEffort
        let start = try GuitarTabJob.begin(item, paths: paths, store: store, model: model, effort: effort)
        print("run \(start.id) · \(model) · \(effort) · \(paths.url(relative: start.directory).path)")
        let t0 = Date()
        let done = await GuitarTabJob.run(start, item: item, song: store.fetch(Song.self, id: item.songId), paths: paths, store: store,
                                          pipeline: Pipeline(store: store, paths: paths, tools: settings.tools), tools: settings.tools) { tab in
            print(String(format: "[%4.0fs] %3d 步 · %@", Date().timeIntervalSince(t0), tab.steps, String((tab.lastMessage ?? "").prefix(120)).replacingOccurrences(of: "\n", with: " ")))
        }
        print("status \(done.status.rawValue)" + (done.error.map { " · \($0)" } ?? ""))
        for t in done.tracks { print("  \(t.name) · \(t.side.display) · 变调夹 \(t.capo) · \(t.notes.count) 个音") }
        done.warnings.forEach { print("  ! \($0)") }
        return done.status == .succeeded ? 0 : 1
    } catch {
        print("FAIL \(error)"); return 1
    }
}
