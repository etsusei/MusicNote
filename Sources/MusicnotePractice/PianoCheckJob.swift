import Foundation
import MusicnoteCore

/// One piano-check run on a clip, from the stem and the MIDI in use to a saved take. Runs the
/// same Codex sandbox as the guitar tab (`GuitarTabRunner`) with `workers/pianocheck/PROMPT.md`.
/// Used by the app and by `MusicnoteChecks pianocheck`.
public enum PianoCheckJob {
    /// The name the corrected take goes by in the take list.
    public static let takeName = "Astra 核对"

    /// What practice plays now: the newest take, else the confirmed transcription, else the
    /// draft. `take` is the take's id when it is one.
    public static func current(_ item: AnalysisItem, store: Store) -> (notes: [MidiNote], pedals: [PedalSpan], take: UUID?)? {
        if let t = store.all(PracticeMidi.self, owner: item.id).max(by: { $0.revision < $1.revision }) { return (t.notes, t.pedals, t.id) }
        let revs = store.all(MidiRevision.self, owner: item.id).sorted { $0.revision < $1.revision }
        let midi = item.confirmedMidiRevision.flatMap { r in revs.first { $0.revision == r } }
            ?? revs.last { $0.status == .draft } ?? revs.last { $0.status == .confirmed }
        return midi.map { ($0.notes, [], nil) }
    }

    /// The audio the MIDI was transcribed from: the selected stems' mix, else the stem.
    public static func audio(_ item: AnalysisItem, paths: AppPaths) -> URL? {
        guard let sep = item.separation, let asset = sep.mix ?? item.selectedStem.flatMap(sep.stem) else { return nil }
        let url = paths.url(relative: asset.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Why a clip can't be checked yet, or nil when it can.
    public static func blocker(_ item: AnalysisItem, paths: AppPaths, store: Store) -> String? {
        if !item.hasValidTiming || item.timing == nil { return "先确认速度和小节线" }
        if current(item, store: store)?.notes.isEmpty != false { return "先转录出 MIDI" }
        if audio(item, paths: paths) == nil { return "\(item.stemLabel.isEmpty ? "钢琴" : item.stemLabel)分轨不在了" }
        return nil
    }

    /// The latest run's record, with the take it made when that is still there.
    public static func latest(_ checks: [PianoCheck]) -> PianoCheck? { checks.max { $0.startedAt < $1.startedAt } }

    /// Starts a record (saved as running) and its folder. Earlier runs' records go when this
    /// one succeeds; ones that didn't succeed go now.
    public static func begin(_ item: AnalysisItem, paths: AppPaths, store: Store, model: String, effort: String) throws -> PianoCheck {
        for old in store.all(PianoCheck.self, owner: item.id) where old.status != .succeeded { remove(old, paths: paths, store: store) }
        let id = UUID()
        let dir = paths.analysisAssets(item.id).appendingPathComponent("piano-check/\(id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var check = PianoCheck(analysisId: item.id, model: model, effort: effort, directory: paths.relative(dir),
                               baseTakeId: current(item, store: store)?.take)
        check.id = id
        try store.save(check)
        return check
    }

    /// Runs the model and saves its notes as the clip's newest take. The record is saved when
    /// the run ends, however it ends; `onUpdate` sees it change along the way.
    public static func run(_ start: PianoCheck, item: AnalysisItem, song: Song?, paths: AppPaths, store: Store, pipeline: Pipeline,
                           tools: ToolSettings, onUpdate: @escaping @Sendable (PianoCheck) -> Void) async -> PianoCheck {
        let box = Box(start)
        let dir = paths.url(relative: start.directory)
        let before = await GuitarTabJob.quota(codex: tools.guitarCodex)
        do {
            if let why = blocker(item, paths: paths, store: store) { throw WorkerError(code: "NOT_READY", message: why, retryable: false) }
            guard let timing = item.timing, let base = current(item, store: store), let audio = audio(item, paths: paths) else {
                throw WorkerError(code: "NOT_READY", message: "片段还没准备好", retryable: false)
            }
            let config = GuitarTabRunner.Config(codex: tools.guitarCodex, model: start.model, effort: start.effort,
                                                toolsBin: tools.guitarToolsBin, promptTemplate: URL(fileURLWithPath: tools.workers + "/pianocheck/PROMPT.md"),
                                                soundFont: tools.soundFont)
            box.update { $0.lastMessage = "准备音频" }; onUpdate(box.value)
            try await prepare(dir: dir, item: item, song: song, timing: timing, audio: audio, base: base, pipeline: pipeline, config: config, ffmpeg: tools.ffmpeg)
            try Task.checkCancellation()
            box.update { $0.lastMessage = "开始听\(item.stemLabel.isEmpty ? "钢琴" : item.stemLabel)分轨" }; onUpdate(box.value)
            let final = try await GuitarTabRunner.run(dir: dir, config: config) { p in
                box.update { $0.steps = p.steps; if let m = p.message { $0.lastMessage = m } }
                onUpdate(box.value)
            }
            try Task.checkCancellation()
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("out/notes.json")) else {
                throw WorkerError(code: "NOTES_MISSING", message: "模型结束了，但没有写出 notes.json：\(final.prefix(300))", retryable: true)
            }
            let parsed = try PianoCheckFile.parse(data, durationUs: item.durationUs, fallbackPedals: base.pedals)
            let next = (store.all(PracticeMidi.self, owner: item.id).map(\.revision).max() ?? 0) + 1
            let take = PracticeMidi(analysisId: item.id, revision: next, notes: parsed.notes, pedals: parsed.pedals, fileName: takeName)
            try store.save(take)
            tidy(dir)
            box.update {
                $0.status = .succeeded; $0.takeId = take.id; $0.changes = PianoCheckChanges.between(base.notes, parsed.notes)
                $0.summary = parsed.summary ?? (final.isEmpty ? nil : final); $0.questions = parsed.questions; $0.warnings = parsed.warnings
            }
        } catch is CancellationError {
            box.update { $0.status = .cancelled }
        } catch {
            if Task.isCancelled { box.update { $0.status = .cancelled } } else {
                box.update { $0.status = .failed; $0.error = error.localizedDescription }
            }
        }
        box.update { $0.finishedAt = Date() }
        if box.value.status == .failed { tidy(dir) }
        if box.value.status == .cancelled {
            remove(box.value, paths: paths, store: store)
            onUpdate(box.value)
            return box.value
        }
        if let before, let after = await GuitarTabJob.quota(codex: tools.guitarCodex), before.resetsAt == after.resetsAt {
            box.update { $0.quotaUsed = max(0, after.usedPercent - before.usedPercent) }
        }
        try? store.save(box.value)
        if box.value.status == .succeeded {
            for old in store.all(PianoCheck.self, owner: item.id) where old.id != box.value.id { remove(old, paths: paths, store: store) }
        }
        onUpdate(box.value)
        return box.value
    }

    /// A run the app quit in the middle of: marked failed and its audio and scratch files deleted.
    public static func recoverOnLaunch(store: Store, paths: AppPaths) {
        for var check in store.all(PianoCheck.self) where check.status == .running {
            check.status = .failed; check.error = "app 中途退出了"; check.finishedAt = check.finishedAt ?? Date()
            try? store.save(check)
            tidy(paths.url(relative: check.directory))
        }
    }

    /// Deletes a run's record and folder (the take it made stays).
    public static func remove(_ check: PianoCheck, paths: AppPaths, store: Store) {
        try? store.delete(PianoCheck.self, id: check.id)
        try? FileManager.default.removeItem(at: paths.url(relative: check.directory))
    }

    public static func report(_ check: PianoCheck, paths: AppPaths) -> String? {
        try? String(contentsOf: paths.url(relative: check.directory).appendingPathComponent("out/report.md"), encoding: .utf8)
    }

    /// `input/piano.mp3`, `input/original.mp3`, `input/notes.json` (the notes in use, in clip
    /// seconds), `meta.json`, `PROMPT.md`, empty `out/` and `work/`.
    private static func prepare(dir: URL, item: AnalysisItem, song: Song?, timing: TimingConfirmation, audio: URL,
                                base: (notes: [MidiNote], pedals: [PedalSpan], take: UUID?), pipeline: Pipeline,
                                config: GuitarTabRunner.Config, ffmpeg: String) async throws {
        let fm = FileManager.default
        for sub in ["input", "out", "work"] {
            try fm.createDirectory(at: dir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        try await mp3(audio, to: dir.appendingPathComponent("input/piano.mp3"), ffmpeg: ffmpeg)
        if item.separation?.isUnseparated != true {
            let wav = dir.appendingPathComponent("work/original.wav")
            if (try? await pipeline.extractClip(item, to: wav)) != nil {
                try? await mp3(wav, to: dir.appendingPathComponent("input/original.mp3"), ffmpeg: ffmpeg)
                try? fm.removeItem(at: wav)
            }
        }
        func s(_ us: Int64) -> Double { (Double(us) / 1000).rounded() / 1000 }
        let notes: [[String: Any]] = base.notes.sorted { ($0.startUs, $0.pitch) < ($1.startUs, $1.pitch) }.map {
            ["start": s($0.startUs), "end": s($0.endUs), "pitch": $0.pitch, "velocity": $0.velocity]
        }
        let pedals: [[String: Any]] = base.pedals.map { ["start": s($0.startUs), "end": s($0.endUs)] }
        try JSONSerialization.data(withJSONObject: ["notes": notes, "pedals": pedals], options: [.prettyPrinted, .sortedKeys])
            .write(to: dir.appendingPathComponent("input/notes.json"))
        var meta = GuitarTabRunner.Meta(title: song?.title ?? item.title, artist: song?.artist ?? "", timing: timing, durationUs: item.durationUs)
        meta.tuning = nil
        meta.part = item.stemLabel.isEmpty ? "钢琴" : item.stemLabel
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(meta).write(to: dir.appendingPathComponent("meta.json"))
        let prompt = try String(contentsOf: config.promptTemplate, encoding: .utf8)
            .replacingOccurrences(of: "{{SOUNDFONT}}", with: config.soundFont)
        try prompt.write(to: dir.appendingPathComponent("PROMPT.md"), atomically: true, encoding: .utf8)
    }

    private static func mp3(_ src: URL, to dest: URL, ffmpeg: String) async throws {
        let fm = FileManager.default
        try? fm.removeItem(at: dest)
        if src.pathExtension.lowercased() == "mp3" { try fm.copyItem(at: src, to: dest); return }
        let r = try await WorkerProcess(ffmpeg, ["-v", "error", "-nostdin", "-y", "-i", src.path, "-c:a", "libmp3lame", "-b:a", "192k", dest.path]).run()
        guard r.status == 0 else { throw WorkerError(code: "ENCODE_FAILED", message: "音频编码失败") }
    }

    /// Keeps the model's notes and report, after a run that worked or failed; the audio and
    /// scratch files go.
    private static func tidy(_ dir: URL) {
        for sub in ["input", "work"] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(sub)) }
        GuitarTabJob.removeAudio(in: dir.appendingPathComponent("out"))
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var check: PianoCheck
        init(_ c: PianoCheck) { check = c }
        var value: PianoCheck { lock.lock(); defer { lock.unlock() }; return check }
        func update(_ f: (inout PianoCheck) -> Void) { lock.lock(); f(&check); lock.unlock() }
    }
}
