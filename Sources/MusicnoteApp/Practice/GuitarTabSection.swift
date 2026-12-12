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
        let blocker = GuitarTabJob.blocker(item, paths: model.paths)
        // Nothing to say before the first run: the button to make one is in the card above.
        if running != nil || usable != nil || missed != nil || stale != nil || blocker != nil {
        VStack(alignment: .leading, spacing: 12) {
            Text("吉他谱").font(.sectionHeading)
            HStack(spacing: 8) {
                if let running {
                    progress(running)
                } else if let usable {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line(usable)).font(.control13).foregroundStyle(Theme.textSecondary)
                        if let missed { Text("重新生成没完成：\(reason(missed))").font(.caption12).foregroundStyle(Theme.textMuted) }
                    }
                    Spacer(minLength: 16)
                    Button("在 MuseScore 打开") { model.openGuitarTab(usable) }.buttonStyle(SecondaryButtonStyle(compact: true))

                    Button("看报告") { reportOpen = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                    generate("重新生成", tab: usable)
                } else if let blocker {
                    Text(blocker).font(.control13).foregroundStyle(Theme.textSecondary)
                    Spacer()
                } else {
                    Text(missed.map { "没生成出来：\(reason($0))" } ?? "片段裁剪过，要重新生成")
                        .font(.control13).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Spacer(minLength: 16)
                    generate("重新生成", tab: nil)
                }
            }
            .padding(.top, 12).frame(minHeight: 40)
            .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
        }
        .sheet(isPresented: $reportOpen) {
            if let usable { GuitarTabReportSheet(title: "吉他谱报告", text: model.guitarTabReport(usable, item: item)) }
        }
        }
    }

    private func generate(_ title: String, tab: GuitarTab?) -> some View {
        Button(title) { model.requestGuitarTab(item.id) }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .disabled(GuitarTabJob.blocker(item, paths: model.paths) != nil)
    }

    private func progress(_ run: GuitarTab) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(run.lastMessage ?? "准备中").font(.control13).foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 16)
                Text("第 \(run.steps) 步 · \(Self.elapsed(ctx.date.timeIntervalSince(run.startedAt)))")
                    .font(.caption12.monospacedDigit()).foregroundStyle(Theme.textMuted).fixedSize()
                Button("取消") { model.cancelGuitarTab(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
    }

    private func line(_ tab: GuitarTab) -> String {
        var parts = ["\(Self.when(tab.startedAt)) 生成", "推理强度 \(EffortLabel.text(tab.effort))"]
        if let s = tab.seconds { parts.append("用了 \(Self.elapsed(s))") }
        return parts.joined(separator: " · ")
    }

    private func reason(_ tab: GuitarTab) -> String {
        if tab.status == .running { return "app 中途退出了" }
        if tab.status == .cancelled { return "取消了" }
        let e = tab.error ?? "原因不明"
        if e.contains("QUOTA") || e.contains("额度") || e.contains("usage limit") { return "Codex 额度用完了" }
        return String(e.prefix(80))
    }

    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "今天 " + d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.month().day().hour().minute())
    }

    static func elapsed(_ s: TimeInterval) -> String {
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
