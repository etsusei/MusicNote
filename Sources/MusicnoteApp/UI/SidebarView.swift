import MusicnoteCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var expanded: Set<UUID> = []
    @ViewState private var showTags = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    TextField("搜索", text: $model.search).textFieldStyle(.plain).font(.control13)
                        .help("按歌名、歌手、笔记、标签搜索")
                    if !model.search.isEmpty {
                        Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textMuted) }
                            .buttonStyle(.plain).help("清空搜索")
                    }
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface))
                HStack(spacing: 4) {
                    Button { showTags.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "tag").font(.system(size: 12))
                            Text(model.tagFilter.isEmpty ? "标签" : "标签 \(model.tagFilter.count)").font(.caption12)
                        }
                        .padding(.horizontal, 4).frame(height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.textSecondary).help("按手动标签筛选")
                    .popover(isPresented: $showTags) { TagFilterPopover().environment(model) }
                    Spacer()
                    Menu {
                        Picker("排序", selection: $model.sortMode) { ForEach(SortMode.allCases, id: \.self) { Text($0.rawValue) } }
                    } label: { SidebarToolIcon(name: "arrow.up.arrow.down") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("排序")
                    Button { model.linkImportOpen = true } label: { SidebarToolIcon(name: "link") }
                        .buttonStyle(.plain).help("从 Instagram 或 YouTube 链接新增歌曲")
                    Button { model.addSong() } label: { SidebarToolIcon(name: "plus") }
                        .buttonStyle(.plain).help("新增歌曲")
                }
                if !model.tagFilter.isEmpty {
                    HStack {
                        Text("筛选：" + model.tagFilter.sorted().joined(separator: " 或 ")).font(.caption12).foregroundStyle(Theme.textSecondary).lineLimit(2)
                        Spacer()
                        Button("清除") { model.tagFilter = [] }.buttonStyle(.borderless).font(.caption12)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 4)

            List {
                Section("歌曲") {
                    ForEach(model.visibleSongs) { song in
                        SongRow(song: song, expanded: expanded.contains(song.id)) {
                            if expanded.contains(song.id) { expanded.remove(song.id) } else { expanded.insert(song.id) }
                        }
                        .routeRow(.song(song.id))
                        .contextMenu {
                            let reusable = model.reusableClips(of: song)
                            if reusable.isEmpty {
                                Button("新增分析…") { model.addAnalysis(to: song) }
                            } else {
                                Menu("新增分析") { NewClipMenuItems(song: song, clips: reusable) }
                            }
                            Button("删除歌曲", role: .destructive) { model.deleteSong(song) }
                        }
                        if expanded.contains(song.id) || model.isSelected(in: song) {
                            ForEach(model.items(of: song.id)) { item in
                                ItemRow(item: item).routeRow(.analysis(item.id))
                                    .contextMenu { Button("删除分析", role: .destructive) { model.deleteAnalysis(item) } }
                            }
                        }
                    }
                    .onMove { from, to in model.moveSongs(from: from, to: to) }
                }
                Section("Playground") {
                    ForEach(model.playgrounds) { p in
                        Label(p.title, systemImage: "square.grid.3x2").routeRow(.playground(p.id))
                            .contextMenu { Button("删除作品", role: .destructive) { model.deletePlayground(p) } }
                    }
                    Button { model.newPlayground() } label: { Label("新建作品", systemImage: "plus") }.buttonStyle(.borderless)
                }
                Section("节奏") {
                    ForEach(model.drumPatterns) { p in
                        Label(p.title, systemImage: "square.grid.4x3.fill").routeRow(.drums(p.id))
                            .contextMenu {
                                Button("复制一份") { model.duplicateDrumPattern(p) }
                                Button("删除节奏", role: .destructive) { model.deleteDrumPattern(p) }
                            }
                    }
                    Button { model.newDrumPattern() } label: { Label("新建节奏", systemImage: "plus") }.buttonStyle(.borderless)
                }
                Section("灵感集合") {
                    Label("灵感集合（\(model.inspirationList.count)）", systemImage: "lightbulb").routeRow(.inspirations)
                }
                Section {
                    Label("收藏与高亮", systemImage: "bookmark").routeRow(.bookmarks)
                    Label("设置与存储", systemImage: "gearshape").routeRow(.settings)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .mediaFileDrop("松开以导入为新歌曲", cornerRadius: 10) { model.importDropped($0) }
        }
        .background(Theme.sidebar)
    }
}

extension AppModel {
    /// The song or one of its clips is open, so its clips are listed.
    func isSelected(in song: Song) -> Bool {
        if case .analysis(let id) = route { return items(of: song.id).contains { $0.id == id } }
        if case .song(let id) = route { return id == song.id }
        return false
    }

    func moveSongs(from: IndexSet, to: Int) {
        guard sortMode == .manual, search.isEmpty, tagFilter.isEmpty else { return }
        var list = visibleSongs
        list.move(fromOffsets: from, toOffset: to)
        for (i, var s) in list.enumerated() { s.sortIndex = Double(i); try? store.save(s) }
        reload()
    }
}

/// The sidebar's small tool buttons: one size, one weight, one box.
struct SidebarToolIcon: View {
    var name: String
    var body: some View {
        Image(systemName: name).font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 24, height: 24).contentShape(Rectangle())
    }
}

/// Width of the cover column; a clip's status dot is centred in the same width so it sits
/// under the cover and its title starts where the song titles start.
let sidebarCoverSize: CGFloat = 28

struct SongRow: View {
    @Environment(AppModel.self) private var model
    var song: Song
    var expanded: Bool
    var toggle: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        // Clips show when the row is expanded or the song is open; the chevron says which.
        let open = expanded || model.isSelected(in: song)
        HStack(spacing: 10) {
            CoverView(song: song, size: sidebarCoverSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(song.artist.isEmpty ? "\(model.items(of: song.id).count) 个片段" : song.artist).font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: toggle) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textMuted).frame(width: 16, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(hovering || open ? 1 : 0)
            .help(open ? "收起片段" : "展开片段")
        }
        .padding(.vertical, 6)
        .onHover { hovering = $0 }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    var item: AnalysisItem
    var body: some View {
        HStack(spacing: 10) {
            Group {
                if model.jobs[item.id] != nil { ProgressView().controlSize(.mini) } else { StatusDot(state: item.state) }
            }
            .frame(width: sidebarCoverSize)
            Text(item.title).font(.control13).lineLimit(1)
            Spacer(minLength: 4)
            Text(item.state == .ready ? "\(formatTime(us: item.trimStartUs, millis: false))–\(formatTime(us: item.trimEndUs, millis: false))" : item.state.display)
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.textMuted).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// A clip's state as a dot: green once done, a quiet grey before.
struct StatusDot: View {
    var state: AnalysisState
    var body: some View {
        Circle().fill(state == .ready ? Theme.success : Theme.textMuted.opacity(0.6)).frame(width: 6, height: 6)
    }
}

struct CoverView: View {
    @Environment(AppModel.self) private var model
    var song: Song
    var size: CGFloat
    var body: some View {
        Group {
            if let f = song.coverFile, let img = NSImage(contentsOf: model.paths.covers.appendingPathComponent(f)) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                GeneratedCover(seed: song.title, size: size)
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: min(size * 0.22, 16), style: .continuous))
    }
}

/// The tile for a song without artwork: the title's initial on a neutral block. No colour of
/// its own, so a list of songs reads as a list and not as a row of badges.
struct GeneratedCover: View {
    var seed: String
    var size: CGFloat
    var body: some View {
        let initial = seed.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "♪"
        ZStack {
            Theme.tile
            Text(initial).font(.system(size: size * 0.4, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

struct TagFilterPopover: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            Text("按手动标签筛选（任一匹配）").font(.caption12).foregroundStyle(Theme.textSecondary)
            if model.allTags.isEmpty { Text("还没有标签").font(.control13) }
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(model.allTags, id: \.self) { tag in
                        Toggle(tag, isOn: Binding(get: { model.tagFilter.contains(tag) },
                                                  set: { on in if on { model.tagFilter.insert(tag) } else { model.tagFilter.remove(tag) } }))
                    }
                }
            }.frame(maxHeight: 260)
        }
        .padding(12).frame(width: 240)
    }
}

/// Sidebar rows draw their own selection so text stays readable in both themes.
private struct RouteRow: ViewModifier {
    @Environment(AppModel.self) private var model
    var route: Route
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { model.route = route }
            .listRowBackground(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(model.route == route ? Theme.selectionFill : Color.clear).padding(.horizontal, 8))
    }
}

extension View {
    func routeRow(_ route: Route) -> some View { modifier(RouteRow(route: route)) }
}
