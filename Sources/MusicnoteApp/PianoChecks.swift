import Foundation
import MusicnoteCore
import MusicnotePractice

// MARK: - Piano check

/// The model listens to the stem and corrects the MIDI practice uses; the result is the clip's
/// newest take, so going back is "不用这一版".
extension AppModel {
    /// The run going on, else the clip's latest record.
    func pianoCheck(_ itemId: UUID) -> PianoCheck? {
        let _ = dataVersion
        return pianoRuns[itemId] ?? PianoCheckJob.latest(store.all(PianoCheck.self, owner: itemId))
    }

    func pianoCheckBlocker(_ item: AnalysisItem) -> String? { PianoCheckJob.blocker(item, paths: paths, store: store) }

    /// Starts a run, first asking when less than a tenth of the 5-hour allowance is left.
    func requestPianoCheck(_ itemId: UUID) {
        guard pianoTasks[itemId] == nil else { return }
        let codex = settings.tools.guitarCodex
        let last = pianoCheck(itemId)?.quotaUsed
        Task {
            if let q = await GuitarTabJob.quota(codex: codex), q.remaining < 10 {
                guitarQuotaPrompt = GuitarQuotaPrompt(itemId: itemId, quota: q, lastUsed: last, piano: true)
            } else {
                startPianoCheck(itemId)
            }
        }
    }

    func startPianoCheck(_ itemId: UUID) {
        guard pianoTasks[itemId] == nil, let item = item(itemId) else { return }
        if let why = pianoCheckBlocker(item) { alert = AppAlert(title: "还不能核对", message: why); return }
        let start: PianoCheck
        do { start = try PianoCheckJob.begin(item, paths: paths, store: store, model: guitarTabModel, effort: guitarTabEffort) } catch { report(error); return }
        pianoRuns[itemId] = start
        let (paths, store, pipeline, tools, song) = (paths, store, pipeline, settings.tools, song(item.songId))
        pianoTasks[itemId] = Task { [weak self] in
            let done = await PianoCheckJob.run(start, item: item, song: song, paths: paths, store: store, pipeline: pipeline, tools: tools) { c in
                Task { @MainActor in if self?.pianoTasks[itemId] != nil { self?.pianoRuns[itemId] = c } }
            }
            guard let self else { return }
            _ = done
            self.pianoRuns[itemId] = nil
            self.pianoTasks[itemId] = nil
            self.dataVersion += 1
        }
    }

    func cancelPianoCheck(_ itemId: UUID) { pianoTasks[itemId]?.cancel() }

    /// The model's report, with its summary, what changed and the places it was unsure of first.
    func pianoCheckReport(_ check: PianoCheck) -> String {
        var parts: [String] = []
        if let s = check.summary, !s.isEmpty { parts.append("## 总结\n\n" + s) }
        if let c = check.changes {
            parts.append("## 改动\n\n- 加了 \(c.added) 个音\n- 删了 \(c.removed) 个音\n- 改了 \(c.changed) 个音的位置或长短\n- \(c.kept) 个没动")
        }
        if !check.questions.isEmpty {
            parts.append("## 拿不准的地方\n\n" + check.questions.map { "- \(formatTime(us: $0.timeUs, millis: false)) · \($0.text)" }.joined(separator: "\n"))
        }
        if !check.warnings.isEmpty { parts.append("## 导入时改动\n\n" + check.warnings.map { "- " + $0 }.joined(separator: "\n")) }
        if let text = PianoCheckJob.report(check, paths: paths) { parts.append(text) }
        return parts.joined(separator: "\n\n")
    }
}
