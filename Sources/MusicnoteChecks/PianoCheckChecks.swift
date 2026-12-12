import Foundation
import MusicnoteCore
import MusicnotePractice

/// Reading the model's notes.json, and counting what it changed.
func runPianoCheckChecks() {
    let json = """
    {"notes":[
      {"start":1.0,"end":1.5,"pitch":60,"velocity":70},
      {"start":0.5,"end":0.9,"pitch":64},
      {"start":2.0,"end":2.4,"pitch":130},
      {"start":9.5,"end":10.0,"pitch":62},
      {"start":3.9,"end":4.6,"pitch":67}
    ],
    "summary":"改了几处八度","uncertain":[{"time":1.2,"question":"E 还是 F？"}]}
    """
    let fallback = [PedalSpan(startUs: 0, endUs: 1_000_000)]
    guard let p = try? PianoCheckFile.parse(Data(json.utf8), durationUs: 4_000_000, fallbackPedals: fallback) else {
        check(false, "notes.json parses"); return
    }
    eq(p.notes.map(\.pitch), [64, 60, 67], "notes sorted; off-keyboard and outside-clip notes dropped")
    eq(p.notes.last?.endUs, 4_000_000, "a note past the end is cut to the clip")
    eq(p.notes.first?.velocity, 80, "missing velocity gets a default")
    eq(p.pedals, fallback, "no pedals in the file keeps the ones it started from")
    eq(p.warnings.count, 1, "dropped notes are reported")
    eq(p.questions.first?.timeUs, 1_200_000, "uncertain place in clip time")
    let empty = try? PianoCheckFile.parse(Data(#"{"notes":[],"pedals":[]}"#.utf8), durationUs: 4_000_000)
    check(empty == nil, "no notes is an error")
    let noPedal = try? PianoCheckFile.parse(Data(#"{"notes":[{"start":0,"end":1,"pitch":60}],"pedals":[]}"#.utf8), durationUs: 4_000_000, fallbackPedals: fallback)
    eq(noPedal?.pedals.count, 0, "an empty pedal list clears the pedals")

    func n(_ pitch: Int, _ s: Int64, _ e: Int64) -> MidiNote { MidiNote(pitch: pitch, startUs: s, endUs: e) }
    let before = [n(60, 0, 500_000), n(64, 0, 500_000), n(67, 1_000_000, 1_500_000), n(72, 2_000_000, 2_200_000)]
    let after = [n(60, 5_000, 510_000), n(64, 0, 900_000), n(55, 1_000_000, 1_500_000), n(72, 2_040_000, 2_200_000), n(76, 3_000_000, 3_100_000)]
    let c = PianoCheckChanges.between(before, after)
    eq(c.kept, 1, "a note within 15 ms is the same")
    eq(c.changed, 2, "held longer, or struck 40 ms later, is changed")
    eq(c.added, 2, "a new pitch is added")
    eq(c.removed, 1, "the pitch it replaced is removed")

    // A failed run keeps its text and loses its audio and scratch files.
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("musicnote-discard-\(UUID().uuidString)", isDirectory: true)
    for sub in ["input", "work", "out"] { try? fm.createDirectory(at: dir.appendingPathComponent(sub), withIntermediateDirectories: true) }
    for f in ["input/guitar.mp3", "work/x.py", "guitar.mp3", "backing.mp3", "out/compare.wav", "out/report.md", "meta.json"] {
        fm.createFile(atPath: dir.appendingPathComponent(f).path, contents: Data("x".utf8))
    }
    GuitarTabJob.discard(dir)
    let left = ((fm.enumerator(atPath: dir.path)?.allObjects as? [String]) ?? []).sorted()
    eq(left, ["meta.json", "out", "out/report.md"], "a failed run keeps only text")
    try? fm.removeItem(at: dir)
}

/// `pianocheck DATA_ROOT ANALYSIS_ID [--effort low|medium|high|xhigh] [--model ID] [--prepare-only]`:
/// runs the piano-check agent on a clip for real and saves the take (spends Codex quota).
func runPianoCheck(_ args: [String]) async -> Int32 {
    guard args.count >= 3, let id = UUID(uuidString: args[2]) else {
        print("usage: pianocheck DATA_ROOT ANALYSIS_ID [--effort low|medium|high|xhigh] [--model ID]"); return 2
    }
    func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let paths = AppPaths(root: URL(fileURLWithPath: args[1]))
    do {
        let store = try Store(url: paths.database)
        guard let item = store.fetch(AnalysisItem.self, id: id) else { print("FAIL clip missing"); return 1 }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let settings = AppSettings.load(paths, defaults: .defaults(projectRoot: root, separatorBinary: root + "/.build/release/StemSeparator"))
        if let why = PianoCheckJob.blocker(item, paths: paths, store: store) { print("FAIL \(why)"); return 1 }
        let base = PianoCheckJob.current(item, store: store)
        print("clip \(item.title) · \(Double(item.durationUs) / 1e6) s · \(base?.notes.count ?? 0) notes from \(base?.take == nil ? "transcription" : "take") · audio \(PianoCheckJob.audio(item, paths: paths)?.path ?? "-")")
        if args.contains("--prepare-only") { return 0 }
        let model = option("--model") ?? settings.guitarTabModel ?? GuitarTabJob.defaultModel
        let effort = option("--effort") ?? settings.guitarTabEffort ?? GuitarTabJob.defaultEffort
        let start = try PianoCheckJob.begin(item, paths: paths, store: store, model: model, effort: effort)
        print("run \(start.id) · \(model) · \(effort) · \(paths.url(relative: start.directory).path)")
        let t0 = Date()
        let done = await PianoCheckJob.run(start, item: item, song: store.fetch(Song.self, id: item.songId), paths: paths, store: store,
                                           pipeline: Pipeline(store: store, paths: paths, tools: settings.tools), tools: settings.tools) { c in
            print(String(format: "[%4.0fs] %3d 步 · %@", Date().timeIntervalSince(t0), c.steps, String((c.lastMessage ?? "").prefix(120)).replacingOccurrences(of: "\n", with: " ")))
        }
        print("status \(done.status.rawValue)" + (done.error.map { " · \($0)" } ?? "") + (done.quotaUsed.map { " · 额度 \($0)%" } ?? ""))
        if let c = done.changes { print("  加 \(c.added) · 删 \(c.removed) · 改 \(c.changed) · 没动 \(c.kept)") }
        done.questions.forEach { print("  ? \(Double($0.timeUs) / 1e6) s · \($0.text)") }
        done.warnings.forEach { print("  ! \($0)") }
        return done.status == .succeeded ? 0 : 1
    } catch {
        print("FAIL \(error)"); return 1
    }
}
