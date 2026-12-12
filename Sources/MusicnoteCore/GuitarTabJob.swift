import Foundation

/// One guitar-tab run on a clip, from finding the guitar stem to a saved `GuitarTab`. Used by
/// the app and by `MusicnoteChecks guitartab`.
public enum GuitarTabJob {
    public static let defaultModel = "gpt-6.3-astra"
    public static let defaultEffort = "medium"
    public static let efforts = ["low", "medium", "high", "xhigh"]

    /// The guitar stem to transcribe: the separated guitar track if it is still on disk.
    public static func stem(_ item: AnalysisItem, paths: AppPaths) -> URL? {
        guard let sep = item.separation, !sep.isUnseparated, let asset = sep.stem(.guitar) else { return nil }
        let url = paths.url(relative: asset.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Why a clip can't get a tab yet, or nil when it can.
    public static func blocker(_ item: AnalysisItem, paths: AppPaths) -> String? {
        if !item.hasValidTiming || item.timing == nil { return "先确认速度和小节线" }
        if item.separation?.isUnseparated == true { return "这个片段没有拆轨，没有吉他分轨" }
        if item.separation == nil { return "还没有拆轨" }
        if stem(item, paths: paths) == nil {
            return item.separation?.stem(.guitar) == nil ? "拆轨结果里没有吉他分轨" : "吉他分轨已经删了"
        }
        return nil
    }

    /// The tab practice uses: the clip's run that succeeded on the current trim.
    public static func usable(_ tabs: [GuitarTab], item: AnalysisItem) -> GuitarTab? {
        tabs.filter { $0.status == .succeeded && $0.trimRevision == item.trimRevision }.max { $0.startedAt < $1.startedAt }
    }

    /// Starts a record for a run (saved as running) and its folder. Earlier runs that didn't
    /// succeed go; the tab that did stays until this run replaces it.
    public static func begin(_ item: AnalysisItem, paths: AppPaths, store: Store, model: String, effort: String) throws -> GuitarTab {
        for old in store.all(GuitarTab.self, owner: item.id) where old.status != .succeeded { remove(old, paths: paths, store: store) }
        let id = UUID()
        let dir = paths.analysisAssets(item.id).appendingPathComponent("guitar-tab/\(id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var tab = GuitarTab(analysisId: item.id, trimRevision: item.trimRevision, model: model, effort: effort, directory: paths.relative(dir))
        tab.id = id
        try store.save(tab)
        return tab
    }

    /// Runs the model and reads its tab. The record is saved when the run ends, however it ends;
    /// `onUpdate` sees it change along the way.
    public static func run(_ start: GuitarTab, item: AnalysisItem, song: Song?, paths: AppPaths, store: Store, pipeline: Pipeline,
                           tools: ToolSettings, onUpdate: @escaping @Sendable (GuitarTab) -> Void) async -> GuitarTab {
        let box = Box(start)
        let dir = paths.url(relative: start.directory)
        let before = await quota(codex: tools.guitarCodex)
        do {
            guard let timing = item.timing, let stem = stem(item, paths: paths) else {
                throw WorkerError(code: "STEM_MISSING", message: blocker(item, paths: paths) ?? "没有吉他分轨", retryable: false)
            }
            let config = GuitarTabRunner.Config(codex: tools.guitarCodex, model: start.model, effort: start.effort,
                                                toolsBin: tools.guitarToolsBin, promptTemplate: URL(fileURLWithPath: tools.workers + "/guitartab/PROMPT.md"),
                                                soundFont: tools.soundFont)
            let original = try? await encodeOriginal(item, dir: dir, pipeline: pipeline, ffmpeg: tools.ffmpeg)
            let meta = GuitarTabRunner.Meta(title: song?.title ?? item.title, artist: song?.artist ?? "", timing: timing, durationUs: item.durationUs)
            try GuitarTabRunner.prepare(dir: dir, stem: stem, original: original, meta: meta, config: config)
            box.update { $0.lastMessage = "开始听吉他分轨" }; onUpdate(box.value)
            let final = try await GuitarTabRunner.run(dir: dir, config: config) { p in
                box.update { $0.steps = p.steps; if let m = p.message { $0.lastMessage = m } }
                onUpdate(box.value)
            }
            try Task.checkCancellation()
            let json = dir.appendingPathComponent("out/tab.json")
            guard let data = try? Data(contentsOf: json) else {
                throw WorkerError(code: "TAB_MISSING", message: "模型结束了，但没有写出 tab.json：\(final.prefix(300))", retryable: true)
            }
            let parsed = try GuitarTabFile.parse(data, durationUs: item.durationUs)
            await linkTablature(dir: dir)
            tidy(dir)
            box.update {
                $0.status = .succeeded; $0.tracks = parsed.tracks; $0.capoNote = parsed.capoNote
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
        if box.value.status == .cancelled {
            remove(box.value, paths: paths, store: store)
            onUpdate(box.value)
            return box.value
        }
        if let before, let after = await quota(codex: tools.guitarCodex), before.resetsAt == after.resetsAt {
            box.update { $0.quotaUsed = max(0, after.usedPercent - before.usedPercent) }
        }
        try? store.save(box.value)
        if box.value.status == .succeeded {
            for old in store.all(GuitarTab.self, owner: item.id) where old.id != box.value.id { remove(old, paths: paths, store: store) }
        }
        onUpdate(box.value)
        return box.value
    }

    /// Deletes a run's record and folder.
    public static func remove(_ tab: GuitarTab, paths: AppPaths, store: Store) {
        try? store.delete(GuitarTab.self, id: tab.id)
        try? FileManager.default.removeItem(at: paths.url(relative: tab.directory))
    }

    /// The guitar audio for practice: the copy kept with the tab, else the stem.
    public static func guitarAudio(_ tab: GuitarTab, item: AnalysisItem, paths: AppPaths) -> URL? {
        let kept = paths.url(relative: tab.directory).appendingPathComponent("guitar.mp3")
        return FileManager.default.fileExists(atPath: kept.path) ? kept : stem(item, paths: paths)
    }

    /// The files a finished run leaves for the user.
    public static func file(_ tab: GuitarTab, _ name: String, paths: AppPaths) -> URL? {
        let url = paths.url(relative: tab.directory).appendingPathComponent("out/\(name)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Codex allowance

    public struct Quota: Sendable, Equatable {
        /// Percent of the 5-hour window used.
        public var usedPercent: Int
        public var resetsAt: Date?
        public var remaining: Int { max(0, 100 - usedPercent) }
    }

    /// Asks Codex how much of the 5-hour allowance is used; nil when it can't say (not logged in,
    /// no codex, no answer within 15 s).
    public static func quota(codex: String) async -> Quota? {
        guard FileManager.default.isExecutableFile(atPath: codex) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: codex)
        p.arguments = ["app-server"]
        let inp = Pipe(), out = Pipe()
        p.standardInput = inp; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        let once = Once<Quota?>()
        return await withCheckedContinuation { (c: CheckedContinuation<Quota?, Never>) in
            once.set { q in
                out.fileHandleForReading.readabilityHandler = nil
                if p.isRunning { p.terminate() }
                c.resume(returning: q)
            }
            var pending = Data()
            out.fileHandleForReading.readabilityHandler = { h in
                let chunk = h.availableData
                if chunk.isEmpty { once.fire(nil); return }
                pending.append(chunk)
                while let nl = pending.firstIndex(of: 0x0A) {
                    let line = pending[pending.startIndex..<nl]
                    pending.removeSubrange(pending.startIndex...nl)
                    guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], (m["id"] as? Int) == 2 else { continue }
                    let primary = ((m["result"] as? [String: Any])?["rateLimits"] as? [String: Any])?["primary"] as? [String: Any]
                    guard let used = primary?["usedPercent"] as? Int else { once.fire(nil); return }
                    once.fire(Quota(usedPercent: used, resetsAt: (primary?["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) }))
                }
            }
            do { try p.run() } catch { once.fire(nil); return }
            let lines = [#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"musicnote","version":"1"}}}"#,
                         #"{"method":"initialized"}"#, #"{"id":2,"method":"account/rateLimits/read","params":{}}"#]
            inp.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { once.fire(nil) }
        }
    }

    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var action: ((T) -> Void)?
        func set(_ f: @escaping (T) -> Void) { lock.lock(); action = f; lock.unlock() }
        func fire(_ v: T) {
            lock.lock(); let f = action; action = nil; lock.unlock()
            f?(v)
        }
    }

    /// The clip from the original mix as MP3, for the model to compare against.
    private static func encodeOriginal(_ item: AnalysisItem, dir: URL, pipeline: Pipeline, ffmpeg: String) async throws -> URL {
        let wav = dir.appendingPathComponent("work/original.wav")
        let mp3 = dir.appendingPathComponent("work/original.mp3")
        try FileManager.default.createDirectory(at: wav.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await pipeline.extractClip(item, to: wav)
        defer { try? FileManager.default.removeItem(at: wav) }
        let r = try await WorkerProcess(ffmpeg, ["-v", "error", "-nostdin", "-y", "-i", wav.path, "-c:a", "libmp3lame", "-b:a", "192k", mp3.path]).run()
        guard r.status == 0 else { throw WorkerError(code: "ENCODE_FAILED", message: "原曲片段编码失败") }
        return mp3
    }

    /// MuseScore shows a Guitar Pro file as standard notation only; `--gp-linked` adds the tab
    /// staff. Done here, outside the model's sandbox, where MuseScore can't start.
    private static func linkTablature(dir: URL) async {
        let gp5 = dir.appendingPathComponent("out/tab.gp5"), mscz = dir.appendingPathComponent("out/tab.mscz")
        let fm = FileManager.default
        guard fm.fileExists(atPath: gp5.path) else { return }
        try? fm.removeItem(at: mscz)
        for mscore in ["/opt/homebrew/bin/mscore", "/Applications/MuseScore 4.app/Contents/MacOS/mscore"] where fm.isExecutableFile(atPath: mscore) {
            _ = try? await WorkerProcess(mscore, ["--gp-linked", "-o", mscz.path, gp5.path]).run()
            return
        }
    }

    /// Keeps the tab, the files to open, the report and the guitar stem it was written from
    /// (practice plays it, and the stems may be deleted later); drops the rest.
    private static func tidy(_ dir: URL) {
        let fm = FileManager.default
        try? fm.moveItem(at: dir.appendingPathComponent("input/guitar.mp3"), to: dir.appendingPathComponent("guitar.mp3"))
        for sub in ["input", "work"] { try? fm.removeItem(at: dir.appendingPathComponent(sub)) }
        let out = dir.appendingPathComponent("out")
        for f in (try? fm.contentsOfDirectory(atPath: out.path)) ?? [] where [".wav", ".mp3", ".flac"].contains(where: f.lowercased().hasSuffix) {
            try? fm.removeItem(at: out.appendingPathComponent(f))
        }
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var tab: GuitarTab
        init(_ t: GuitarTab) { tab = t }
        var value: GuitarTab { lock.lock(); defer { lock.unlock() }; return tab }
        func update(_ f: (inout GuitarTab) -> Void) { lock.lock(); f(&tab); lock.unlock() }
    }
}

extension ToolSettings {
    /// Codex inside ChatGPT.app follows the app's updates and can pass audio to the model; the
    /// Homebrew one is a fallback.
    public var guitarCodex: String {
        if let p = guitarCodexPath { return p }
        let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        return FileManager.default.isExecutableFile(atPath: bundled) ? bundled : codexBinary
    }
    public var guitarToolsBin: String { workers + "/guitartab/.venv/bin" }
}
