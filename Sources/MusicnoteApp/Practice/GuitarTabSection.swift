import MusicnoteCore
import MusicnotePractice
import SwiftUI

/// 练琴标签的「吉他谱」一节: one line about the clip's tab and what can be done with it.
/// The tracks, summary and doubtful places live in the report.
struct GuitarTabSection: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem

    @ViewState private var reportOpen = false

    var body: some View {
        let tabs = model.guitarTabs(item.id)
        let usable = GuitarTabJob.usable(tabs, item: item)
        let running = tabs.last { $0.status == .running && model.guitarTasks[item.id] != nil }
        // A run newer than the tab that didn't make it (or was cut off when the app quit).
        let missed = tabs.last { $0.status != .succeeded && $0.id != running?.id && $0.startedAt > (usable?.startedAt ?? .distantPast) }
        let stale = tabs.last { $0.status == .succeeded && $0.trimRevision != item.trimRevision }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("吉他谱").font(.sectionHeading)
                Text("GPT‑6.3 Astra 听吉他分轨写谱 · 推理强度在设置里改").font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            HStack(spacing: 8) {
                if let running {
                    progress(running)
                } else if let usable {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line(usable)).font(.control13).foregroundStyle(Theme.textSecondary)
                        if let missed { Text("\(when(missed.startedAt)) 重新生成没完成：\(reason(missed))，还在用原来这版").font(.caption12).foregroundStyle(Theme.textMuted) }
                    }
                    Spacer(minLength: 16)
                    Button("在 MuseScore 打开") { model.openGuitarTab(usable) }.buttonStyle(SecondaryButtonStyle(compact: true))
                        .help("带六线谱的 MuseScore 文件；闷音在 MuseScore 里放不出闷音的声音，练琴页的示范音可以")
                    Button("看报告") { reportOpen = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                    generate("重新生成", tab: usable)
                } else if let why = GuitarTabJob.blocker(item, paths: model.paths) {
                    Text(why).font(.control13).foregroundStyle(Theme.textSecondary)
                    Spacer()
                } else {
                    Group {
                        if let missed { Text("没有生成出来：\(reason(missed))") }
                        else if stale != nil { Text("片段裁剪过，原来的吉他谱对不上了") }
                        else { Text("Astra 先完整听一遍，再自己分声道、转录、合成回听改错。中等推理，十几秒的片段大约 6 分钟") }
                    }
                    .font(.control13).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    Spacer(minLength: 16)
                    generate(missed == nil && stale == nil ? "生成吉他谱" : "重新生成", tab: nil)
                }
            }
            .padding(.top, 12).frame(minHeight: 40)
            .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
        }
        .sheet(isPresented: $reportOpen) {
            if let usable { GuitarTabReportSheet(title: "吉他谱报告", text: model.guitarTabReport(usable, item: item)) }
        }
        .alert(item: Binding(get: { model.guitarQuotaPrompt?.itemId == item.id ? model.guitarQuotaPrompt : nil },
                             set: { model.guitarQuotaPrompt = $0 })) { p in
            Alert(title: Text("Codex 5 小时额度只剩 \(p.quota.remaining)%"),
                  message: Text((p.lastUsed.map { "上一段吉他谱用了 \($0)%。" } ?? "") + "额度用完时会中途停下，这次的结果就没了。"
                                + (p.quota.resetsAt.map { "\($0.formatted(date: .omitted, time: .shortened)) 恢复" } ?? "")),
                  primaryButton: .default(Text("仍然生成")) { model.startGuitarTab(p.itemId) },
                  secondaryButton: .cancel(Text("先不生成")))
        }
    }

    private func generate(_ title: String, tab: GuitarTab?) -> some View {
        Button(title) { model.requestGuitarTab(item.id) }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .disabled(GuitarTabJob.blocker(item, paths: model.paths) != nil)
            .help(tab == nil ? "推理强度 \(EffortLabel.text(model.guitarTabEffort))" : "成功后替换现在这版，没成功就还用这版")
    }

    private func progress(_ run: GuitarTab) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(run.lastMessage ?? "准备中").font(.control13).foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 16)
                Text("第 \(run.steps) 步 · \(elapsed(ctx.date.timeIntervalSince(run.startedAt)))")
                    .font(.caption12.monospacedDigit()).foregroundStyle(Theme.textMuted).fixedSize()
                Button("取消") { model.cancelGuitarTab(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
    }

    private func line(_ tab: GuitarTab) -> String {
        var parts = ["\(when(tab.startedAt)) 生成", "推理强度 \(EffortLabel.text(tab.effort))"]
        if let s = tab.seconds { parts.append("用了 \(elapsed(s))") }
        return parts.joined(separator: " · ")
    }

    private func reason(_ tab: GuitarTab) -> String {
        if tab.status == .running { return "app 中途退出了" }
        if tab.status == .cancelled { return "取消了" }
        let e = tab.error ?? "原因不明"
        if e.contains("QUOTA") || e.contains("额度") || e.contains("usage limit") { return "Codex 额度用完了" }
        return String(e.prefix(80))
    }

    private func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "今天 " + d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month().day().hour().minute())
    }

    private func elapsed(_ s: TimeInterval) -> String {
        let m = Int(s) / 60, sec = Int(s) % 60
        return m == 0 ? "\(sec) 秒" : sec == 0 || m >= 10 ? "\(m) 分钟" : "\(m) 分 \(sec) 秒"
    }
}

/// The report as headings, bullets and paragraphs.
struct GuitarTabReportSheet: View {
    var title: String
    var text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 15, weight: .medium))
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SecondaryButtonStyle(compact: true))
            }
            .padding(20)
            Rectangle().fill(Theme.borderSubtle).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in block(b) }
                }
                .textSelection(.enabled)
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 680, height: 640)
    }

    private enum Block { case heading(String), bullet(String), paragraph(String) }

    private var blocks: [Block] {
        text.components(separatedBy: "\n").compactMap { raw in
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { return nil }
            if l.hasPrefix("#") { return .heading(l.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { return .bullet(String(l.dropFirst(2))) }
            return .paragraph(l)
        }
    }

    @ViewBuilder private func block(_ b: Block) -> some View {
        switch b {
        case .heading(let t): Text(inline(t)).font(.system(size: 14, weight: .medium)).padding(.top, 12)
        case .bullet(let t):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("·").foregroundStyle(Theme.textMuted)
                Text(inline(t)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.control13).foregroundStyle(Theme.textSecondary)
        case .paragraph(let t): Text(inline(t)).font(.control13).foregroundStyle(Theme.textSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
