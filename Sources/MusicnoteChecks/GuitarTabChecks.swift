import Foundation
import MusicnoteCore
import MusicnotePractice

/// Reading the model's tab.json: string/fret/pitch agree, bad notes are dropped and reported.
func runGuitarTabChecks() {
    // The neck window follows the hand and stays put while the notes fit.
    check(GuitarNeck.windowStart(frets: [3, 5, 2], capo: 0, current: 0) == 0, "open position shows the nut")
    check(GuitarNeck.windowStart(frets: [17, 22, 19], capo: 0, current: 0) == 12, "high position moves the window up to the last twelve frets")
    check(GuitarNeck.windowStart(frets: [8, 10], capo: 0, current: 5) == 5, "the window stays while the notes fit")
    check(GuitarNeck.windowStart(frets: [14, 16], capo: 0, current: 0) == 12, "past fret 12 the window moves")
    check(GuitarNeck.windowStart(frets: [9, 18], capo: 0, current: 0) == 7, "a wide reach fits, a fret of room below")
    check(GuitarNeck.windowStart(frets: [3, 5], capo: 0, current: 12) == 0, "back to the open position")
    check(GuitarNeck.windowStart(frets: [4, 6], capo: 2, current: 0) == 1, "the window doesn't hide the capo")
    check(GuitarNeck.windowStart(frets: [], capo: 0, current: 7) == 7, "no notes ahead: stay")
    check(abs(GuitarNeck.x(12, windowStart: 0) - 1) < 1e-9 && abs(GuitarNeck.x(0, windowStart: 0)) < 1e-9, "window ends at its frets")
    check(GuitarNeck.x(13, windowStart: 12) > 1.0 / 12, "low frets of a window are wider than average")
    let strum = (0..<3).map { GuitarTabNote(startUs: 1_000_000 + Int64($0) * 4_000, endUs: 1_400_000, string: 3 - $0, fret: 2, pitch: 60, velocity: 90) }
    let line = strum + [GuitarTabNote(startUs: 1_500_000, endUs: 1_600_000, string: 1, fret: 3, pitch: 67, velocity: 90),
                        GuitarTabNote(startUs: 1_700_000, endUs: 1_800_000, string: 1, fret: 5, pitch: 69, velocity: 90)]
    let before = GuitarNeck.moment(line, atUs: 900_000)
    check(before.sounding.isEmpty && before.next == [0, 1, 2] && before.afterNext == [3], "a strum counts as one onset")
    let during = GuitarNeck.moment(line, atUs: 1_200_000)
    check(during.sounding == [0, 1, 2] && during.next == [3] && during.afterNext == [4], "sounding notes and the next two onsets")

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
    if args.count >= 2, args[1] == "quota" {
        let codex = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        guard let q = await GuitarTabJob.quota(codex: codex) else { print("FAIL no quota answer"); return 1 }
        print("5 小时额度已用 \(q.usedPercent)%，剩 \(q.remaining)%，\(q.resetsAt.map { "\($0)" } ?? "?") 恢复")
        return 0
    }
    guard args.count >= 3, let id = UUID(uuidString: args[2]) else {
        print("usage: guitartab quota | guitartab DATA_ROOT ANALYSIS_ID [--effort low|medium|high|xhigh] [--model ID]"); return 2
    }
    func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let paths = AppPaths(root: URL(fileURLWithPath: args[1]))
    do {
        let store = try Store(url: paths.database)
        guard let item = store.fetch(AnalysisItem.self, id: id) else { print("FAIL clip missing"); return 1 }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let settings = AppSettings.load(paths, defaults: .defaults(projectRoot: root, separatorBinary: root + "/.build/release/StemSeparator"))
        if let why = GuitarTabJob.blocker(item, paths: paths) { print("FAIL \(why)"); return 1 }
        if args.contains("--audio-only") {
            // Only the guitar stem and the backing without it, into a scratch folder.
            let pipeline = Pipeline(store: store, paths: paths, tools: settings.tools)
            let dir = paths.analysisAssets(item.id).appendingPathComponent("guitar-tab/audio-check", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let t0 = Date()
            let guitar = try await GuitarTabJob.guitarAndBacking(item, dir: dir, paths: paths, pipeline: pipeline) { print("  · \($0)") }
            let backing = dir.appendingPathComponent("backing.mp3")
            print("guitar \(guitar.path)\nbacking \(FileManager.default.fileExists(atPath: backing.path) ? backing.path : "MISSING") in \(Int(Date().timeIntervalSince(t0))) s")
            return FileManager.default.fileExists(atPath: guitar.path) && FileManager.default.fileExists(atPath: backing.path) ? 0 : 1
        }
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
