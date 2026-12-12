import MusicnoteCore
import MusicnotePractice
import SwiftUI
import UniformTypeIdentifiers

/// 练琴: what a clip needs before practising — its files out to Logic for calibrating the
/// MIDI by hand, the calibrated MIDI back in, and the backing without the selected stem.
struct PracticeSetupStage: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem

    @ViewState private var exporting = false
    @ViewState private var exported: URL?
    @ViewState private var pending: PracticeImportPreview?
    @ViewState private var lastImport: String?
    @ViewState private var dropTargeted = false

    var body: some View {
        let takes = model.practiceTakes(item.id)
        let guitar = model.practiceGuitar.contains(item.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                begin(takes, guitar: guitar)
                // The guitar has no Logic round trip: its tab is the model's.
                if guitar { GuitarTabSection(item: item); guitarBacking } else { calibrate(takes); backing }
            }
            .padding(.horizontal, 32).padding(.vertical, 24)
        }
    }

    // MARK: Begin

    /// The one thing this tab is for: which notes practice will use, and the way in.
    private func begin(_ takes: [PracticeMidi], guitar: Bool) -> some View {
        let tab = model.usableGuitarTab(item)
        return HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("练琴").font(.system(size: 20, weight: .medium))
                Text(guitar ? "跟着向左流过的六线谱弹，指板上亮的是正在响的音" : "音符从上面落下来，落到键盘时弹")
                    .font(.control13).foregroundStyle(Theme.textSecondary)
                HStack(spacing: 12) {
                    Text("音符").foregroundStyle(Theme.textMuted)
                    if guitar {
                        if let tab {
                            let capos = Set(tab.tracks.map(\.capo))
                            Text("吉他谱，\(tab.tracks.count) 把吉他" + (capos.count == 1 ? (capos.first! > 0 ? "，夹第 \(capos.first!) 品" : "") : "") + "，\(tab.noteCount) 个音")
                        } else {
                            Text("还没有吉他谱").foregroundColor(Theme.textMuted)
                        }
                    } else if let take = takes.last {
                        Text("校准版「\(take.fileName)」，\(take.notes.count) 个")
                    } else {
                        Text("转录结果\(model.practiceNotes(item).map { "，\($0.count) 个" } ?? "")")
                            + Text(" · 还没在 Logic 里校准").foregroundColor(Theme.textMuted)
                    }
                }
                .font(.control13).lineLimit(1).padding(.top, 12)
            }
            Spacer(minLength: 16)
            Picker("乐器", selection: Binding(get: { guitar }, set: { model.setPracticeGuitar(item.id, $0) })) {
                Text("钢琴").tag(false)
                Text("吉他").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 120)
            Button { model.practicing = item.id } label: { Label("开始练琴", systemImage: guitar ? "guitars" : "pianokeys") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(item.timing == nil || (guitar ? tab == nil : model.practiceNotes(item) == nil))
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
    }

    // MARK: Logic round trip

    private func calibrate(_ takes: [PracticeMidi]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("在 Logic 里校准").font(.sectionHeading)
                Text("导出半速的原曲、\(item.stemLabel.isEmpty ? "" : item.stemLabel)分轨和 MIDI，改好后把 .mid 放回来，会自动换回原速")
                    .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            HStack(alignment: .top, spacing: 32) {
                column("导出") { toLogic }
                column("放回") { fromLogic(takes) }
            }
        }
    }

    private func column<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption12).foregroundStyle(Theme.textMuted)
            content()
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
    }

    private var toLogic: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    exporting = true
                    Task { exported = await model.exportLogicBundle(item.id); exporting = false }
                } label: { Label("导出到 Logic…", systemImage: "square.and.arrow.up") }
                    .buttonStyle(SecondaryButtonStyle()).disabled(exporting || model.practiceNotes(item) == nil || item.timing == nil)
                if exporting {
                    ProgressView().controlSize(.small)
                    Text("正在放慢音频，长片段要等一会儿").font(.caption12).foregroundStyle(Theme.textSecondary)
                } else if let exported {
                    Label("已导出到「\(exported.lastPathComponent)」", systemImage: "checkmark").font(.caption12).foregroundStyle(Theme.success).lineLimit(1)
                } else if let t = item.timing {
                    let pad = Double(-LogicRoundTrip.startUs(t)) / 1e6
                    Text("Logic 里是 \(ClipCard.bpm(t.bpm * LogicRoundTrip.speed)) BPM" + (pad > 0.0005 ? " · 开头垫了静音，让小节线对上音乐" : " · 片段开头就是小节线"))
                        .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
                }
            }
            .frame(minHeight: 64)
            if model.practiceMidi(item.id) != nil {
                Text("导出的是校准版，不是最初的转录").font(.caption12).foregroundStyle(Theme.textMuted)
            }
        }
    }

    // MARK: From Logic

    private func fromLogic(_ takes: [PracticeMidi]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "doc.badge.plus").font(.system(size: 14)).foregroundStyle(Theme.textMuted)
                Text("把 Logic 导出的 .mid 拖到这里，或").font(.control13).foregroundStyle(Theme.textSecondary)
                Button("选择文件…") { choose() }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary).underline(true, color: Theme.textPrimary.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(dropTargeted ? Theme.selectionFill : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dropTargeted ? Theme.textSecondary : Theme.textPrimary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { ["mid", "midi"].contains($0.pathExtension.lowercased()) }) else { return false }
                read(url); return true
            } isTargeted: { dropTargeted = $0 }

            if let p = pending { review(p) }
            if let lastImport { Label(lastImport, systemImage: "checkmark").font(.caption12).foregroundStyle(Theme.success) }

            if let current = takes.last {
                VStack(alignment: .leading, spacing: 4) {
                    Text("正在使用").font(.caption12).foregroundStyle(Theme.textMuted)
                    takeRow(current, current: true)
                    if takes.count > 1 {
                        Text("以前的版本").font(.caption12).foregroundStyle(Theme.textMuted).padding(.top, 8)
                        ForEach(takes.dropLast().reversed()) { takeRow($0, current: false) }
                    }
                }
            }
        }
    }

    private func takeRow(_ take: PracticeMidi, current: Bool) -> some View {
        HStack(spacing: 10) {
            Text(take.fileName).font(.control13).foregroundStyle(current ? Theme.textPrimary : Theme.textSecondary).lineLimit(1)
            Text("\(take.notes.count) 个音符" + (take.pedals.isEmpty ? "" : " · \(take.pedals.count) 次踏板") + " · "
                 + take.importedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            Spacer()
            Button(current ? "不用这一版" : "删除") { model.deletePracticeTake(take); lastImport = nil }
                .buttonStyle(.plain).font(.caption12).foregroundStyle(Theme.textSecondary)
                .help(current ? "删掉这一版，回到上一版；没有上一版时用转录结果" : "删掉这个旧版本")
        }
        .frame(height: 28)
    }

    /// A take that did not land on the transcription: say how far off, and let the user choose.
    private func review(_ p: PracticeImportPreview) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 6) {
                if let us = p.shiftUs {
                    Text("「\(p.fileName)」整体\(us > 0 ? "晚" : "早")了 \(shiftText(us))").font(.system(size: 13, weight: .medium))
                    Text("\(p.report.matched) / \(p.report.total) 个音符在转录结果里都有同样错开的对应音。多半是导出时 MIDI 片段不在第 1 小节开头，或者音频在 Logic 里被移动过。")
                        .font(.caption12).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("移回去再导入") { accept(p, undoShift: true) }.buttonStyle(PrimaryButtonStyle())
                        Button("按原样导入") { accept(p, undoShift: false) }.buttonStyle(SecondaryButtonStyle())
                        Button("取消") { pending = nil }.buttonStyle(.borderless)
                    }
                } else {
                    Text("没法确认「\(p.fileName)」的位置").font(.system(size: 13, weight: .medium))
                    Text("它和转录结果只有 \(p.report.matched) / \(p.report.total) 个音符对得上，可能不是这个片段的 MIDI，或者改动很大。")
                        .font(.caption12).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("照样导入") { accept(p, undoShift: false) }.buttonStyle(SecondaryButtonStyle())
                        Button("取消") { pending = nil }.buttonStyle(.borderless)
                    }
                }
            }
            Spacer()
        }
        .noticeBox()
    }

    private func shiftText(_ us: Int64) -> String {
        let sec = String(format: "%.2f 秒", abs(Double(us)) / 1e6)
        guard let t = item.timing else { return sec }
        let bars = abs(Double(us)) / (t.grid.beatUs * t.grid.meter.quarterBeatsPerBar)
        return abs(bars - bars.rounded()) < 0.05 && bars.rounded() >= 1 ? "\(Int(bars.rounded())) 小节（\(sec)）" : sec
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .data, UTType(filenameExtension: "midi") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        read(url)
    }

    private func read(_ url: URL) {
        lastImport = nil
        guard let p = model.readPracticeMidi(item.id, url: url) else { pending = nil; return }
        if p.report.verdict == .aligned { accept(p, undoShift: false) } else { pending = p }
    }

    private func accept(_ p: PracticeImportPreview, undoShift: Bool) {
        pending = nil
        guard let take = model.savePracticeMidi(item.id, p, undoShift: undoShift) else { return }
        let dropped = p.take.notes.count - take.notes.count
        lastImport = "已导入 \(take.notes.count) 个音符" + (p.report.verdict == .aligned ? "，位置和转录一致" : undoShift ? "，已移回原位" : "")
            + (p.speed == 1 ? "（这个文件是原速的，按原速读入）" : "")
            + (dropped > 0 ? "（\(dropped) 个在片段之外，没有导入）" : "")
    }

    // MARK: Backing

    /// For the guitar: the clip, the guitar stem, and without it only when the clip was
    /// transcribed from the guitar stem (the saved backing is everything but that stem).
    private var guitarBacking: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("伴奏").font(.sectionHeading)
                Text("练琴时可以配原曲或吉他分轨").font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            HStack(spacing: 12) {
                if item.selectedStem == .guitar, model.backingURL(item) != nil {
                    Label("去掉吉他的伴奏已经存好", systemImage: "checkmark").font(.control13).foregroundStyle(Theme.textSecondary)
                } else if item.selectedStem == .guitar {
                    if model.jobs[item.id]?.type == .backing {
                        ProgressView().controlSize(.small)
                        Text("正在重新拆轨并合成伴奏，进度在页面顶部").font(.control13).foregroundStyle(Theme.textSecondary)
                    } else {
                        Text("去掉吉他的伴奏还没生成：其他分轨已经删了，要重新拆一次轨").font(.control13).foregroundStyle(Theme.textSecondary)
                        Button("重新拆轨生成") { model.rebuildBacking(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
                            .disabled(model.jobs[item.id] != nil || !item.hasValidTiming)
                            .help("已有的分轨、MIDI、和声和吉他谱都不会动")
                    }
                } else {
                    Text("没有去掉吉他的伴奏：这个片段是按\(item.stemLabel.isEmpty ? "别的分轨" : item.stemLabel)转录的，存的伴奏去掉的是它")
                        .font(.control13).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            .padding(.top, 12).frame(minHeight: 40)
            .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
        }
    }

    private var backing: some View {
        let stem = item.stemLabel.isEmpty ? "所选分轨" : item.stemLabel
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("伴奏").font(.sectionHeading)
                Text("练琴时可以配原曲、\(item.stemLabel.isEmpty ? "所选" : item.stemLabel)分轨，或者去掉\(stem)的伴奏")
                    .font(.caption12).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            HStack(spacing: 12) {
                if item.separation?.isUnseparated == true {
                    Text("纯钢琴录音，没有拆轨，也就没有去掉钢琴的伴奏：练琴时配原曲，或者关掉伴奏").font(.control13).foregroundStyle(Theme.textSecondary)
                } else if model.backingURL(item) != nil {
                    Label("去掉\(stem)的伴奏已经存好", systemImage: "checkmark").font(.control13).foregroundStyle(Theme.textSecondary)
                } else if model.jobs[item.id]?.type == .backing {
                    ProgressView().controlSize(.small)
                    Text("正在重新拆轨并合成伴奏，进度在页面顶部").font(.control13).foregroundStyle(Theme.textSecondary)
                } else if item.separation?.candidatesDeleted == false {
                    Text("确认 MIDI 后会自动存一份去掉\(stem)的伴奏").font(.control13).foregroundStyle(Theme.textSecondary)
                } else {
                    Text("去掉\(stem)的伴奏还没生成：其他分轨已经删了，要重新拆一次轨").font(.control13).foregroundStyle(Theme.textSecondary)
                    Button("重新拆轨生成") { model.rebuildBacking(item.id) }.buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(model.jobs[item.id] != nil || !item.hasValidTiming)
                        .help("已有的分轨、MIDI 和和声都不会动")
                }
                Spacer()
            }
            .padding(.top, 12).frame(minHeight: 40)
            .overlay(alignment: .top) { Rectangle().fill(Theme.borderSubtle).frame(height: 1) }
        }
    }
}
