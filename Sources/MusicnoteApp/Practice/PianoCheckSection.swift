import MusicnoteCore
import MusicnotePractice
import SwiftUI

/// 练琴标签的「核对」一节: the model's pass over the MIDI, while it runs and after. Shown
/// only when there is something to show; the button to start one is in the card above.
struct PianoCheckSection: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem

    @ViewState private var reportOpen = false

    var body: some View {
        let check = model.pianoCheck(item.id)
        let running = check.flatMap { $0.status == .running && model.pianoTasks[item.id] != nil ? $0 : nil }
        // The take it made, while that is still in the list.
        let done = check.flatMap { c in c.status == .succeeded && model.practiceTakes(item.id).contains { $0.id == c.takeId } ? c : nil }
        let missed = check.flatMap { $0.status != .succeeded && running == nil ? $0 : nil }
        if running != nil || done != nil || missed != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text("核对").font(.sectionHeading)
                HStack(spacing: 8) {
                    if let running {
                        progress(running)
                    } else if let done {
                        Text(line(done)).font(.control13).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        Spacer(minLength: 16)
                        Button("看报告") { reportOpen = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                    } else if let missed {
                        Text("没核对完：\(reason(missed))").font(.control13).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        Spacer(minLength: 16)
                    }
                }
                .padding(.top, 12).frame(minHeight: 40)
                .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
            }
            .sheet(isPresented: $reportOpen) {
                if let done { GuitarTabReportSheet(title: "核对报告", text: model.pianoCheckReport(done)) }
            }
        }
    }

    private func progress(_ run: PianoCheck) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(run.lastMessage ?? "准备中").font(.control13).foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 16)
                Text("第 \(run.steps) 步 · \(GuitarTabSection.elapsed(ctx.date.timeIntervalSince(run.startedAt)))")
                    .font(.caption12.monospacedDigit()).foregroundStyle(Theme.textMuted).fixedSize()
                Button("取消") { model.cancelPianoCheck(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
    }

    private func line(_ c: PianoCheck) -> String {
        var parts = ["\(GuitarTabSection.when(c.startedAt)) 核对"]
        if let ch = c.changes {
            parts.append(ch.total == 0 ? "没有改动" : [ch.added > 0 ? "加 \(ch.added)" : nil, ch.removed > 0 ? "删 \(ch.removed)" : nil,
                                                    ch.changed > 0 ? "改 \(ch.changed)" : nil].compactMap { $0 }.joined(separator: " · "))
        }
        if !c.questions.isEmpty { parts.append("\(c.questions.count) 处拿不准") }
        if let s = c.seconds { parts.append("用了 \(GuitarTabSection.elapsed(s))") }
        return parts.joined(separator: " · ")
    }

    private func reason(_ c: PianoCheck) -> String {
        if c.status == .running { return "app 中途退出了" }
        let e = c.error ?? "原因不明"
        if e.contains("QUOTA") || e.contains("额度") || e.contains("usage limit") { return "Codex 额度用完了" }
        return String(e.prefix(80))
    }
}
