import AppKit
import Foundation
import MusicnoteCore
import MusicnotePractice

/// Asked before a run when the Codex 5-hour allowance is nearly used up.
struct GuitarQuotaPrompt: Identifiable {
    let id = UUID()
    var itemId: UUID
    var quota: GuitarTabJob.Quota
    /// Points the last run on this clip used, when known.
    var lastUsed: Int?
    /// A piano check rather than a guitar tab.
    var piano = false
}

// MARK: - Guitar tabs

extension AppModel {
    var guitarTabModel: String { settings.guitarTabModel ?? GuitarTabJob.defaultModel }
    var guitarTabEffort: String { settings.guitarTabEffort ?? GuitarTabJob.defaultEffort }

    /// The run going on, else the clip's records (the tab and, newer than it, a run that didn't make it).
    func guitarTabs(_ itemId: UUID) -> [GuitarTab] {
        var tabs = store.all(GuitarTab.self, owner: itemId)
        if let live = guitarRuns[itemId] { tabs.removeAll { $0.id == live.id }; tabs.append(live) }
        return tabs.sorted { $0.startedAt < $1.startedAt }
    }

    /// The tab practice uses.
    func usableGuitarTab(_ item: AnalysisItem) -> GuitarTab? { GuitarTabJob.usable(guitarTabs(item.id), item: item) }

    /// Whether a clip is practised on the guitar: chosen so, and it has a tab.
    func practicesGuitar(_ item: AnalysisItem) -> Bool { practiceGuitar.contains(item.id) && usableGuitarTab(item) != nil }

    /// The tab track practised on a clip.
    func guitarTrack(_ itemId: UUID) -> Int { UserDefaults.standard.integer(forKey: "guitarTrack.\(itemId.uuidString)") }
    func setGuitarTrack(_ itemId: UUID, _ track: Int) { UserDefaults.standard.set(track, forKey: "guitarTrack.\(itemId.uuidString)") }

    func setPracticeGuitar(_ itemId: UUID, _ on: Bool) {
        if on { practiceGuitar.insert(itemId) } else { practiceGuitar.remove(itemId) }
        UserDefaults.standard.set(practiceGuitar.map(\.uuidString), forKey: "practiceGuitar")
    }

    /// Starts a run, first asking when less than a tenth of the 5-hour allowance is left.
    func requestGuitarTab(_ itemId: UUID) {
        guard guitarTasks[itemId] == nil else { return }
        let codex = settings.tools.guitarCodex
        let last = guitarTabs(itemId).last { $0.quotaUsed != nil }?.quotaUsed
        Task {
            if let q = await GuitarTabJob.quota(codex: codex), q.remaining < 10 {
                guitarQuotaPrompt = GuitarQuotaPrompt(itemId: itemId, quota: q, lastUsed: last)
            } else {
                startGuitarTab(itemId)
            }
        }
    }

    func startGuitarTab(_ itemId: UUID) {
        guard guitarTasks[itemId] == nil, let item = item(itemId) else { return }
        if let why = GuitarTabJob.blocker(item, paths: paths) {
            alert = AppAlert(title: "还不能生成吉他谱", message: why); return
        }
        let start: GuitarTab
        do { start = try GuitarTabJob.begin(item, paths: paths, store: store, model: guitarTabModel, effort: guitarTabEffort) } catch { report(error); return }
        guitarRuns[itemId] = start
        let (paths, store, pipeline, tools, song) = (paths, store, pipeline, settings.tools, song(item.songId))
        guitarTasks[itemId] = Task { [weak self] in
            let done = await GuitarTabJob.run(start, item: item, song: song, paths: paths, store: store, pipeline: pipeline, tools: tools) { t in
                Task { @MainActor in if self?.guitarTasks[itemId] != nil { self?.guitarRuns[itemId] = t } }
            }
            guard let self else { return }
            self.guitarRuns[itemId] = nil
            self.guitarTasks[itemId] = nil
            self.dataVersion += 1
            if done.status == .succeeded { self.setPracticeGuitar(itemId, true) }
        }
    }

    func cancelGuitarTab(_ itemId: UUID) { guitarTasks[itemId]?.cancel() }

    func openGuitarTab(_ tab: GuitarTab) {
        guard let url = GuitarTabJob.file(tab, "tab.mscz", paths: paths) ?? GuitarTabJob.file(tab, "tab.gp5", paths: paths) else {
            alert = AppAlert(title: "找不到谱子文件", message: "这一版的 tab.mscz 和 tab.gp5 都不在了"); return
        }
        let musescore = URL(fileURLWithPath: "/Applications/MuseScore 4.app")
        if FileManager.default.fileExists(atPath: musescore.path) {
            NSWorkspace.shared.open([url], withApplicationAt: musescore, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// The model's report, with its summary and the places it was unsure of first.
    func guitarTabReport(_ tab: GuitarTab, item: AnalysisItem) -> String {
        var parts: [String] = []
        let count = tab.tracks.count
        var lines = tab.tracks.enumerated().map { i, t in
            "- \(GuitarNeck.trackName(i, t, count: count))：\(t.capo > 0 ? "夹第 \(t.capo) 品" : "不夹变调夹")，\(t.notes.count) 个音"
        }
        if let capo = tab.capoNote, !capo.isEmpty { lines.append("- 变调夹：\(capo)") }
        parts.append("## 吉他\n\n" + lines.joined(separator: "\n"))
        if let s = tab.summary, !s.isEmpty { parts.append("## 总结\n\n" + s) }
        if !tab.questions.isEmpty {
            parts.append("## 拿不准的地方\n\n" + tab.questions.map { q in
                "- \(formatTime(us: q.timeUs, millis: false)) · \(count > 1 ? GuitarNeck.trackName(q.track, tab.tracks[q.track], count: count) + " · " : "")\(q.text)"
            }.joined(separator: "\n"))
        }
        if !tab.warnings.isEmpty { parts.append("## 导入时改动\n\n" + tab.warnings.map { "- " + $0 }.joined(separator: "\n")) }
        if let url = GuitarTabJob.file(tab, "report.md", paths: paths), let text = try? String(contentsOf: url, encoding: .utf8) {
            parts.append(text)
        }
        return parts.joined(separator: "\n\n")
    }
}
