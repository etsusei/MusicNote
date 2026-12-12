import AppKit
import CoreMIDI
import Foundation
import MusicnoteCore
import MusicnotePractice
import SwiftUI

/// Development aid, inert unless MUSICNOTE_SNAPSHOT_DIR is set: visits the routes in
/// MUSICNOTE_ROUTES ("empty,settings,song:<uuid>,analysis:<uuid>[@tab],playground:<uuid>,drums:<uuid>,practice:<uuid>"),
/// renders the window to PNG for each, then quits. Lets the UI be checked without
/// screen-recording permission.
@MainActor
enum DebugSnapshot {
    static func runIfRequested(_ model: AppModel) {
        let env = ProcessInfo.processInfo.environment
        if DebugFlow.runIfRequested(model) { return }
        guard let dir = env["MUSICNOTE_SNAPSHOT_DIR"] else { return }
        let routes = (env["MUSICNOTE_ROUTES"] ?? "empty").split(separator: ",").map(String.init)
        let theme = env["MUSICNOTE_THEME"]
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let theme { model.settings.theme = theme; model.applyTheme() }
            if env["MUSICNOTE_SNAPSHOT_WINDOW"] == "灵感进行" { InspirationWindow.shared.show(model) }
            if env["MUSICNOTE_HIDE_CHAT"] != nil { model.showRight = false }
            for (i, r) in routes.enumerated() {
                apply(r, model)
                // MUSICNOTE_EDIT=1: open the clip's harmony for checking (修改), to see the editable bars.
                if env["MUSICNOTE_EDIT"] != nil, case .analysis(let id)? = model.route { model.beginEditing(id) }
                if model.practicing != nil, env["MUSICNOTE_PRACTICE_DRIVE"] != nil { await DebugPractice.drive(dir: dir) }
                // MUSICNOTE_LIGHT=<n>: light chord n of the clip's harmony (chord n-1 as the shadow).
                if let n = env["MUSICNOTE_LIGHT"].flatMap(Int.init), case .analysis(let id)? = model.route,
                   let item = model.item(id), let h = model.latestHarmony(id), n >= 1, n < h.events.count {
                    let notes = model.confirmedMidi(item)?.notes ?? [], beat = item.timing?.grid.beatUs ?? 500_000
                    for k in [n - 1, n] {
                        if let p = HeardVoicing.pitches(h.events[k], notes: notes, beatUs: beat) { model.light(id, eventId: h.events[k].id, pitches: p) }
                    }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                snapshot(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%02d-%@.png", i, r.replacingOccurrences(of: ":", with: "_").prefix(40) as CVarArg)))
            }
            NSApp.terminate(nil)
        }
    }

    static func apply(_ r: String, _ model: AppModel) {
        let parts = r.split(separator: "@")
        let route = String(parts[0])
        if parts.count > 1 { UserDefaults.standard.set(Int(parts[1]) ?? 0, forKey: "readyTab") }
        let kv = route.split(separator: ":", maxSplits: 1).map(String.init)
        model.practicing = nil
        switch kv[0] {
        case "practice":
            // MUSICNOTE_GUITAR=1: practise on the guitar (not remembered).
            if ProcessInfo.processInfo.environment["MUSICNOTE_GUITAR"] != nil, let id = UUID(uuidString: kv[1]) { model.practiceGuitar.insert(id) }
            model.practicing = UUID(uuidString: kv[1])
        case "settings": model.route = .settings
        case "bookmarks": model.route = .bookmarks
        case "inspirations": model.route = .inspirations
        case "song": model.route = UUID(uuidString: kv[1]).map { .song($0) }
        case "analysis":
            if ProcessInfo.processInfo.environment["MUSICNOTE_GUITAR"] != nil, let id = UUID(uuidString: kv[1]) { model.practiceGuitar.insert(id) }
            model.route = UUID(uuidString: kv[1]).map { .analysis($0) }
        case "playground": model.route = UUID(uuidString: kv[1]).map { .playground($0) }
        case "firstsong": model.route = model.songs.first.map { .song($0.id) }
        case "firstitem": model.route = model.songs.first.flatMap { model.items(of: $0.id).first }.map { .analysis($0.id) }
        case "firstplayground": model.route = model.playgrounds.first.map { .playground($0.id) }
        case "drums": model.route = UUID(uuidString: kv[1]).map { .drums($0) }
        case "firstdrums": model.route = model.drumPatterns.first.map { .drums($0.id) }
        default: model.route = nil
        }
    }

    static func snapshot(to url: URL) {
        // MUSICNOTE_SNAPSHOT_WINDOW=<title> captures that window (e.g. 灵感进行) instead of the main one.
        let title = ProcessInfo.processInfo.environment["MUSICNOTE_SNAPSHOT_WINDOW"]
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && (title == nil || $0.title == title) }),
              let view = window.contentView else { return }
        if let y = ProcessInfo.processInfo.environment["MUSICNOTE_SCROLLY"].flatMap(Double.init) {
            // The page's own scroll view: the widest long one, so the sidebar's list is skipped.
            func longScrolls(_ v: NSView) -> [NSScrollView] {
                let mine = (v as? NSScrollView).flatMap { ($0.documentView?.bounds.height ?? 0) > 1500 ? [$0] : nil } ?? []
                return v.subviews.flatMap(longScrolls) + mine
            }
            if let sv = longScrolls(view).max(by: { $0.frame.width < $1.frame.width }), let doc = sv.documentView {
                doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? y : max(0, doc.bounds.height - sv.contentSize.height - y)))
                view.layoutSubtreeIfNeeded()
            }
        } else if ProcessInfo.processInfo.environment["MUSICNOTE_SCROLLTOP"] != nil {
            func visit(_ v: NSView) {
                if let sv = v as? NSScrollView, let doc = sv.documentView {
                    doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? 0 : max(0, doc.bounds.height - sv.contentSize.height)))
                }
                v.subviews.forEach(visit)
            }
            visit(view)
            view.layoutSubtreeIfNeeded()
        }
        let fr = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        try? fr.write(to: url.deletingPathExtension().appendingPathExtension("responder.txt"), atomically: true, encoding: .utf8)
        // MUSICNOTE_SNAPSHOT_FRAME: the whole window frame, title bar and its buttons included.
        let target = ProcessInfo.processInfo.environment["MUSICNOTE_SNAPSHOT_FRAME"] != nil ? (view.superview ?? view) : view
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
        // Resolve dynamic colors under the window's appearance, not the process default.
        window.effectiveAppearance.performAsCurrentDrawingAppearance { target.cacheDisplay(in: target.bounds, to: rep) }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// MUSICNOTE_FLOW_LINK=<pasted text> (with MUSICNOTE_SNAPSHOT_DIR) imports an Instagram or YouTube link through
/// the real AppModel, adds a second clip, runs detection (no separation or transcription) and writes
/// flow.txt. MUSICNOTE_FLOW_AUDIO=<file> instead drives every stage on a 20 s selection
/// (MUSICNOTE_FLOW_START / MUSICNOTE_FLOW_LENGTH; MUSICNOTE_FLOW_UNSEPARATED=1 skips separation;
/// MUSICNOTE_FLOW_TITLE, MUSICNOTE_FLOW_BPM, MUSICNOTE_FLOW_BAR1 set the song name and timing;
/// MUSICNOTE_FLOW_STOP=harmony ends after harmony).
@MainActor
enum DebugFlow {
    private static func runLink(_ text: String, _ model: AppModel, dir: String) {
        Task { @MainActor in
            var log: [String] = []
            @MainActor func note(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: dir + "/flow.txt", atomically: true, encoding: .utf8) }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                DebugSnapshot.snapshot(to: URL(fileURLWithPath: dir + "/link-\(name).png"))
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await shot("0-empty")
            model.linkImportOpen = true
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let sheet = NSApp.windows.compactMap(\.attachedSheet).first, let view = sheet.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                sheet.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/link-1-sheet.png"))
                note("sheet shown")
            } else { note("FAIL sheet not shown") }
            model.linkImportOpen = false
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let link = Pipeline.mediaLink(in: text) else { note("FAIL not recognised: \(text)"); NSApp.terminate(nil); return }
            note("link \(link.site.display) \(link.url.absoluteString)")
            await model.createSong(fromLink: link)
            if let a = model.alert { note("alert \(a.title): \(a.message)"); model.alert = nil }
            guard let song = model.songs.last, let first = model.items(of: song.id).first else { note("FAIL create"); NSApp.terminate(nil); return }
            note("song \(song.title) / \(song.artist) cover=\(song.coverFile != nil)")
            note("source \(first.source.fileName) \(first.source.durationSec) s @ \(first.source.sampleRate) link=\(first.source.link ?? "nil") path=\(first.source.pathHint)")
            await shot("2-selection")
            model.addAnalysis(to: song, like: first)
            let clips = model.items(of: song.id)
            note("clips \(clips.map(\.title)) sameSource=\(Set(clips.map(\.source.fingerprint)).count == 1)")
            model.analyze(first.id)
            let t0 = Date()
            while model.item(first.id)?.state == .detecting, Date().timeIntervalSince(t0) < 180 { try? await Task.sleep(nanoseconds: 300_000_000) }
            let det = model.item(first.id)?.detection
            note("state \(model.item(first.id)?.state.display ?? "?") bpm \(det?.roundedBpm ?? -1) key \(det?.rawKey ?? "?") \(det?.rawScale ?? "?")")
            if let a = model.alert { note("alert \(a.title): \(a.message)") }
            model.route = .analysis(first.id)
            await shot("3-confirm")
            NSApp.terminate(nil)
        }
    }

    static func runIfRequested(_ model: AppModel) -> Bool {
        let env = ProcessInfo.processInfo.environment
        if let text = env["MUSICNOTE_FLOW_LINK"], let dir = env["MUSICNOTE_SNAPSHOT_DIR"] { runLink(text, model, dir: dir); return true }
        guard let audio = env["MUSICNOTE_FLOW_AUDIO"], let dir = env["MUSICNOTE_SNAPSHOT_DIR"] else { return false }
        let start = Double(env["MUSICNOTE_FLOW_START"] ?? "75") ?? 75
        let length = Double(env["MUSICNOTE_FLOW_LENGTH"] ?? "20") ?? 20
        // MUSICNOTE_FLOW_UNSEPARATED=1: 纯钢琴，不拆轨 instead of separating.
        let unseparated = env["MUSICNOTE_FLOW_UNSEPARATED"] != nil
        Task { @MainActor in
            var log: [String] = []
            @MainActor func note(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: dir + "/flow.txt", atomically: true, encoding: .utf8) }
            @MainActor func wait(_ what: String, timeout: Double = 300, _ cond: () -> Bool) async -> Bool {
                let t0 = Date()
                while !cond() {
                    if Date().timeIntervalSince(t0) > timeout { note("TIMEOUT waiting for \(what)"); return false }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                note(String(format: "ok  %@ (%.1fs)", what, Date().timeIntervalSince(t0)))
                return true
            }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                DebugSnapshot.snapshot(to: URL(fileURLWithPath: dir + "/flow-\(name).png"))
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await model.createSong(from: URL(fileURLWithPath: audio))
            guard var song = model.songs.last, let first = model.items(of: song.id).first else { note("FAIL create"); NSApp.terminate(nil); return }
            if let title = env["MUSICNOTE_FLOW_TITLE"] {
                song.title = title
                try? model.store.save(song)
                model.reload()
            }
            let id = first.id
            model.updateSelection(id, start: Int64(start * 1e6), end: Int64((start + length) * 1e6))
            note("song \(song.title) item \(id)")
            await shot("1-selection")
            model.analyze(id)
            guard await wait("detection", { model.item(id)?.state == .awaitingConfirmation }) else { NSApp.terminate(nil); return }
            let det = model.item(id)!.detection!
            note("bpm \(det.rawBpm ?? -1) → \(det.roundedBpm ?? -1), key \(det.rawKey ?? "?") \(det.rawScale ?? "?")")
            await shot("2-confirm")
            let pc = Pitch.parsePitchClass(det.rawKey ?? "C") ?? 0
            // MUSICNOTE_FLOW_BPM / MUSICNOTE_FLOW_BAR1 (seconds into the clip) stand in for the user's own confirmation.
            let firstBeat = env["MUSICNOTE_FLOW_BAR1"].flatMap(Double.init) ?? det.ticksSec.first ?? 0
            let timing = TimingConfirmation(trimRevision: model.item(id)!.trimRevision,
                                            bpm: env["MUSICNOTE_FLOW_BPM"].flatMap(Double.init) ?? det.roundedBpm ?? 120,
                                            beatOriginUs: Int64(firstBeat * 1e6), meter: .fourFour, meterConfirmed: true,
                                            barAnchorUs: Int64(firstBeat * 1e6),
                                            key: KeySignature(tonic: pc, tonicName: Pitch.name(pc: pc, flats: false), mode: det.rawScale == "minor" ? .minor : .major))
            if unseparated {
                model.confirmUnseparated(id, timing: timing)
            } else {
                model.confirmAndSeparate(id, timing: timing)
                guard await wait("separation", { model.item(id)?.state == .awaitingStem }) else { NSApp.terminate(nil); return }
                note("stems \(model.item(id)!.separation!.stems.map { "\($0.kind.rawValue):\($0.level.rawValue)" })")
                await shot("3-stems")
                model.transcribe(id, stem: .piano)
            }
            // One stop: bar 1 is confirmed (kept as is here), then harmony runs.
            guard await wait("transcription", { model.item(id)?.state == .editingMidi }) else { NSApp.terminate(nil); return }
            model.confirmBarOne(id, atUs: nil)
            guard await wait("harmony", { model.item(id)?.state == .ready && model.jobs[id] == nil }) else { NSApp.terminate(nil); return }
            let item = model.item(id)!
            let h = model.latestHarmony(id)
            note("confirmed midi r\(item.confirmedMidiRevision ?? -1), notes \(model.confirmedMidi(item)?.notes.count ?? -1)")
            // MUSICNOTE_FLOW_STOP=harmony: a real import, nothing past the analysis (no skeleton or chat run here).
            if env["MUSICNOTE_FLOW_STOP"] == "harmony" {
                note("item \(id) · harmony \(h?.events.map { $0.symbol ?? "?" }.joined(separator: " ") ?? "none")")
                await shot("4-harmony")
                note("DONE")
                NSApp.terminate(nil); return
            }
            note("candidates deleted \(item.separation!.candidatesDeleted), stems left \(item.separation!.stems.map(\.kind.rawValue))")
            let assetDir = model.paths.analysisAssets(id)
            let files = (FileManager.default.enumerator(atPath: assetDir.path)?.allObjects as? [String]) ?? []
            note("asset files \(files.sorted())")
            note("harmony \(h?.events.map { $0.symbol ?? "?" }.joined(separator: " ") ?? "none")")
            note("stale \(model.harmonyStale(item))")
            note("job dirs left \((try? FileManager.default.contentsOfDirectory(atPath: model.paths.jobs.path)) ?? [])")
            // Skeleton (auto-started if the default provider is connected).
            if model.latestSkeleton(id) == nil { model.generateSkeleton(id) }
            _ = await wait("skeleton", timeout: 400, { !model.skeletonRunning.contains(id) && model.latestSkeleton(id) != nil })
            if let sk = model.latestSkeleton(id) { note("skeleton \(sk.status.rawValue) backbone \(sk.backboneEventIds) unstructured \(sk.unstructured) err \(sk.error ?? "")") }
            UserDefaults.standard.set(0, forKey: "readyTab")
            model.route = .analysis(id)
            await shot("5-ready")
            // Chat with an @analysis mention.
            model.chat.newConversation()
            model.chat.addMention(MentionOption(kind: .analysis, objectId: id, title: "\(song.title) · \(item.title)", subtitle: ""))
            model.chat.draft = "用两三句话说说这段进行里最值得练的一个和弦连接，并引用事件 ID。"
            model.chat.send()
            _ = await wait("chat", timeout: 300, { !model.chat.sending && model.chat.messages.count >= 2 })
            if let a = model.chat.messages.last { note("chat \(a.status.rawValue): \(a.content.prefix(160))") }
            note("mentions \(model.chat.messages.first?.mentions.map { "\($0.kind.rawValue) \($0.revisions)" } ?? [])")
            await shot("6-chat")
            note("DONE")
            NSApp.terminate(nil)
        }
        return true
    }
}

/// MUSICNOTE_PRACTICE_DRIVE (with a `practice:<uuid>` route and MUSICNOTE_SNAPSHOT_DIR) plays the
/// practice page for real, with the output muted: it checks that the position moves at the
/// speed set, that a speed change takes, that the loop holds the position and that the keys
/// work, saves pictures along the way and writes practice.txt.
@MainActor
enum DebugPractice {
    static func drive(dir: String) async {
        var log: [String] = []
        func note(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(toFile: dir + "/practice.txt", atomically: true, encoding: .utf8) }
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        // A paused stage redraws only when asked; ask before each picture so it shows the position just set.
        func shot(_ name: String) async {
            PracticeSessionModel.current?.refreshStage()
            try? await Task.sleep(nanoseconds: 150_000_000)
            DebugSnapshot.snapshot(to: URL(fileURLWithPath: dir + "/practice-\(name).png"))
        }
        func key(_ chars: String, code: UInt16) {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                            isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
            }
        }
        let e = AudioEngine.shared
        e.outputVolume = 0
        defer { e.outputVolume = 1; UserDefaults.standard.set("amber", forKey: "practicePalette") }
        await wait(1)
        guard let s = PracticeSessionModel.current else { note("FAIL no practice session"); return }
        let t0 = Date()
        while s.loading, Date().timeIntervalSince(t0) < 30 { await wait(0.2) }
        note("clip \(Double(s.durationUs) / 1e6) s, \(s.timeline.notes.count) notes, \(s.pedals.count) pedal spans, \(s.bars.lines.count) bar lines, calibrated \(s.calibrated)")
        note("backings loaded: \(PracticeBacking.allCases.filter { s.available.contains($0) }.map(\.rawValue)) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s; chosen \(s.settings.backing.rawValue)")
        if s.loopOn { s.toggleLoop() }
        s.setRate(1)
        // MUSICNOTE_PRACTICE_DRIVE=speed: only whether the speed control works, in a few seconds.
        // MUSICNOTE_PRACTICE_DRIVE=guitar: the guitar stage at a few places, paused and playing.
        if ProcessInfo.processInfo.environment["MUSICNOTE_PRACTICE_DRIVE"] == "guitar" {
            guard let g = s.guitar else { note("FAIL not a guitar sitting"); return }
            note("guitar: \(g.name), capo \(g.capo), \(g.notes.count) notes, demo \(s.settings.midiOn)")
            for (i, frac) in [0.07, 0.35, 0.7].enumerated() {
                s.seek(toUs: Int64(Double(s.durationUs) * frac))
                await wait(0.3)
                await shot("guitar-\(i)")
            }
            s.seek(toUs: s.durationUs / 4)
            s.togglePlay()
            await wait(2)
            await shot("guitar-playing")
            note("played to \(Double(s.positionUs) / 1e6) s")
            if let w = s.waveforms[.stem], let o = s.waveforms[.original] {
                note("stem loudness \(String(format: "%.3f", w.reduce(0, +) / Float(max(1, w.count)))) vs original \(String(format: "%.3f", o.reduce(0, +) / Float(max(1, o.count))))")
            }
            s.togglePlay()
            return
        }
        if ProcessInfo.processInfo.environment["MUSICNOTE_PRACTICE_DRIVE"] == "speed" {
            func speed(_ seconds: Double) async -> Double {
                let a = s.positionUs, t = Date()
                await wait(seconds)
                return Double(s.positionUs - a) / 1e6 / Date().timeIntervalSince(t)
            }
            s.seek(toUs: s.durationUs / 8)
            s.togglePlay()
            await wait(0.5)
            let full = await speed(1.5)
            s.setRate(0.5)
            await wait(0.5)
            let half = await speed(1.5)
            let stretching = e.isStretching
            note("time stretching \(stretching ? "on" : "OFF") \(stretching ? "OK" : "FAIL")")
            note("speed 1.0: played at \(String(format: "%.2f", full)) × \(abs(full - 1) < 0.05 ? "OK" : "FAIL")")
            note("speed set to 0.5 while playing: played at \(String(format: "%.2f", half)) × \(abs(half - 0.5) < 0.05 ? "OK" : "FAIL")")
            s.togglePlay()
            s.setRate(1)
            note("done")
            return
        }
        // MUSICNOTE_PRACTICE_DRIVE=extras: the metronome follows the speed, and the chord readout
        // names what a virtual keyboard holds.
        if ProcessInfo.processInfo.environment["MUSICNOTE_PRACTICE_DRIVE"] == "extras" {
            let wasOn = s.settings.metronomeOn, wasGain = s.settings.metronomeVolume
            s.setMetronome(on: true)
            s.setMetronomeGain(0.4)
            func clicksPerSecond(_ seconds: Double) async -> Double {
                let a = e.clicksPlayed, t = Date()
                await wait(seconds)
                return Double(e.clicksPlayed - a) / Date().timeIntervalSince(t)
            }
            s.seek(toUs: s.durationUs / 8)
            s.togglePlay()
            await wait(0.5)
            let full = await clicksPerSecond(4)
            s.setRate(0.5)
            await wait(0.5)
            let half = await clicksPerSecond(4)
            let want = s.bpm / 60
            note("metronome at 1.0: \(String(format: "%.2f", full)) clicks/s, want \(String(format: "%.2f", want)) \(abs(full - want) < 0.35 ? "OK" : "FAIL")")
            note("metronome after speed 0.5 while playing: \(String(format: "%.2f", half)) clicks/s, want \(String(format: "%.2f", want / 2)) \(abs(half - want / 2) < 0.3 ? "OK" : "FAIL")")
            await shot("extras-1-metronome")
            s.setMetronome(on: false)
            let before = e.clicksPlayed
            await wait(1.5)
            note("metronome off: \(e.clicksPlayed - before) clicks in 1.5 s \(e.clicksPlayed == before ? "OK" : "FAIL")")
            s.togglePlay()
            s.setRate(1)

            var client = MIDIClientRef(), virtual = MIDIEndpointRef()
            MIDIClientCreateWithBlock("Musicnote 测试键盘" as CFString, &client, nil)
            MIDISourceCreateWithProtocol(client, "测试键盘" as CFString, ._1_0, &virtual)
            func send(_ pitch: Int, down: Bool) {
                var list = MIDIEventList()
                let first = MIDIEventListInit(&list, ._1_0)
                let word: UInt32 = (down ? 0x2090_0000 : 0x2080_0000) | UInt32(pitch) << 8 | (down ? 100 : 0)
                _ = MIDIEventListAdd(&list, 1024, first, mach_absolute_time(), 1, [word])
                MIDIReceivedEventList(virtual, &list)
            }
            await wait(0.8)
            await shot("extras-2-no-chord")
            for p in [52, 60, 67, 71] { send(p, down: true) }
            await wait(0.3)
            note("held E3 C4 G4 B4: readout \(s.chord?.name ?? "nothing") \(s.chord?.name == "Cmaj7/E" ? "OK" : "FAIL"), others \(s.chord?.others ?? [])")
            await shot("extras-3-chord")
            for p in [52, 60, 67] { send(p, down: false) }
            await wait(0.2)
            note("let go one key at a time: still \(s.chord?.name ?? "nothing") \(s.chord?.name == "Cmaj7/E" ? "OK" : "FAIL")")
            send(71, down: false)
            await wait(0.2)
            note("all let go: kept dimmed \(s.chord != nil && !s.chordHeld ? "OK" : "FAIL")")
            await shot("extras-4-released")
            send(48, down: true); send(55, down: true)
            await wait(0.2)
            note("held C3 G3: \(s.chord?.name ?? "nothing") \(s.chord?.detail ?? "") \(s.chord?.detail == "纯五度" ? "OK" : "FAIL")")
            send(48, down: false); send(55, down: false)
            MIDIEndpointDispose(virtual); MIDIClientDispose(client)
            s.setMetronomeGain(wasGain)
            s.setMetronome(on: wasOn)

            // The loop strip, with real mouse drags: an end dragged past the other end (this
            // crashed), the loop moved by its middle, a new loop drawn, a click for four bars.
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let content = w.contentView {
                let f = PracticeTimeline.debugFrame
                let y = content.bounds.height - (f.minY + PracticeTimeline.stripHeight / 2)
                func px(_ us: Int64) -> CGFloat { f.minX + CGFloat(Double(us) / Double(s.durationUs)) * f.width }
                func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
                    if let ev = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                        NSApp.postEvent(ev, atStart: false)
                    }
                }
                func drag(_ from: CGFloat, _ to: CGFloat) async {
                    mouse(.leftMouseDown, from); await wait(0.05)
                    for k in 1...12 { mouse(.leftMouseDragged, from + (to - from) * CGFloat(k) / 12); await wait(0.03) }
                    mouse(.leftMouseUp, to); await wait(0.3)
                }
                func bars(_ l: Range<Int64>?) -> String { l.map { s.bars.label($0) } ?? "-" }
                let bar = s.bars.barUs
                let a0 = s.bars.start(ofBar: 20), b0 = s.bars.start(ofBar: 24)
                s.setLoop(a0..<b0)
                await wait(0.3)
                // A dragged to two bars past B: the loop turns round to 24–26.
                await drag(px(a0), px(b0 + Int64(bar * 2)))
                let flipped = s.loop
                note("A dragged past B: loop \(bars(flipped)) \(flipped == s.bars.start(ofBar: 24)..<s.bars.start(ofBar: 26) ? "OK" : "FAIL")")
                // B (now at 26) dragged to before A: turns round again.
                if let l = s.loop {
                    await drag(px(l.upperBound), px(l.lowerBound - Int64(bar * 3)))
                    note("B dragged past A: loop \(bars(s.loop)) \(s.loop == s.bars.start(ofBar: 21)..<s.bars.start(ofBar: 24) ? "OK" : "FAIL")")
                }
                // Moved by its middle, five bars on: same length.
                if let l = s.loop {
                    let mid = (l.lowerBound + l.upperBound) / 2
                    await drag(px(mid), px(mid + Int64(bar * 5)))
                    note("loop moved by its middle: \(bars(l)) → \(bars(s.loop)) \(s.loop.map { abs($0.lowerBound - s.bars.start(ofBar: 26)) < 2_000 && abs(($0.upperBound - $0.lowerBound) - (l.upperBound - l.lowerBound)) < 2_000 } == true ? "OK" : "FAIL")")
                }
                await shot("extras-5-loop")
                // Drawn in the empty lane from bar 40 to 43.
                await drag(px(s.bars.start(ofBar: 40) + 20_000), px(s.bars.start(ofBar: 43) - 20_000))
                note("loop drawn across 40–42: \(bars(s.loop)) \(s.loop == s.bars.start(ofBar: 40)..<s.bars.start(ofBar: 43) ? "OK" : "FAIL")")
                // A click in the empty lane: four bars from that bar.
                let clickAt = s.bars.start(ofBar: 60) + Int64(bar / 3)
                mouse(.leftMouseDown, px(clickAt)); await wait(0.05); mouse(.leftMouseUp, px(clickAt)); await wait(0.3)
                note("click in the lane at bar 60: \(bars(s.loop)) \(s.loop == s.bars.start(ofBar: 60)..<s.bars.start(ofBar: 64) ? "OK" : "FAIL")")

                // Paused, the song rail dragged: the stage follows the mouse, not only the playhead.
                if s.isPlaying { s.togglePlay() }
                s.toggleLoop()
                await wait(0.3)
                let railY = content.bounds.height - (f.minY + PracticeTimeline.stripHeight + PracticeTimeline.waveHeight / 2)
                func rail(_ type: NSEvent.EventType, _ us: Int64) {
                    if let ev = NSEvent.mouseEvent(with: type, location: CGPoint(x: px(us), y: railY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                        NSApp.postEvent(ev, atStart: false)
                    }
                }
                let from = s.bars.start(ofBar: 30), to = s.bars.start(ofBar: 50)
                rail(.leftMouseDown, from); await wait(0.1)
                var behind: [Double] = []
                let drawn0 = PracticeStageView.framesDrawn
                for k in 1...20 {
                    let target = from + (to - from) * Int64(k) / 20
                    rail(.leftMouseDragged, target); await wait(0.05)
                    behind.append(Double(abs(PracticeStageView.lastDrawnUs - s.positionUs)) / 1e6)
                }
                let drawn = PracticeStageView.framesDrawn - drawn0
                await shot("extras-6-paused-drag")
                rail(.leftMouseUp, to); await wait(0.3)
                let worst = behind.max() ?? 99
                note("paused, rail dragged bar 30 → 50: stage drew \(drawn) frames over 20 moves, at most \(String(format: "%.2f", worst)) s off the playhead, playing \(s.isPlaying) \(drawn >= 15 && worst < 0.05 && !s.isPlaying ? "OK" : "FAIL")")

                // The stage with the mouse: keys sound, notes are picked while paused.
                let sf = PracticeStageView.debugFrame
                func onStage(_ type: NSEvent.EventType, _ p: CGPoint, shift: Bool = false) {
                    if let ev = NSEvent.mouseEvent(with: type, location: CGPoint(x: sf.minX + p.x, y: content.bounds.height - (sf.minY + p.y)),
                                                   modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                        NSApp.postEvent(ev, atStart: false)
                    }
                }
                func click(_ p: CGPoint) async { onStage(.leftMouseDown, p); await wait(0.05); onStage(.leftMouseUp, p); await wait(0.25) }
                note("guitar chord book: \(GuitarChordBook.available ? "loaded" : "missing") \(GuitarChordBook.available ? "OK" : "FAIL")")
                if let l = PracticeStageView.lastLayout, let c4 = l.keyCentre(60), let d4 = l.keyCentre(62), let cs4 = l.keyCentre(61) {
                    onStage(.leftMouseDown, c4); await wait(0.15)
                    let first = s.mouseKey
                    onStage(.leftMouseDragged, d4); await wait(0.15)
                    let slid = s.mouseKey
                    onStage(.leftMouseUp, d4); await wait(0.15)
                    let after = s.mouseKey
                    await click(cs4)
                    note("keyboard with the mouse: C4 \(first.map(String.init) ?? "-"), slid to \(slid.map(String.init) ?? "-"), let go \(after.map(String.init) ?? "-") \(first == 60 && slid == 62 && after == nil ? "OK" : "FAIL")")
                } else { note("FAIL stage layout not found") }

                // A box dragged over the lowest quarter of the stage picks the notes it touches.
                await wait(0.2)
                if let l = PracticeStageView.lastLayout {
                    let box = CGRect(x: 8, y: l.stageHeight * 0.75, width: l.size.width - 16, height: l.stageHeight * 0.25 - 4)
                    let expected = Set(s.timeline.visible(fromUs: l.nowUs, toUs: l.nowUs + l.windowUs).filter { i in l.noteRect(s.timeline.notes[i]).map { $0.intersects(box) } ?? false })
                    onStage(.leftMouseDown, CGPoint(x: box.minX, y: box.minY)); await wait(0.05)
                    for k in 1...10 { onStage(.leftMouseDragged, CGPoint(x: box.minX + box.width * CGFloat(k) / 10, y: box.minY + box.height * CGFloat(k) / 10)); await wait(0.03) }
                    await shot("extras-7-box")
                    onStage(.leftMouseUp, CGPoint(x: box.maxX, y: box.maxY)); await wait(0.3)
                    let picked = s.selection
                    note("box over the notes: picked \(picked.count) of \(expected.count) expected, chord \(s.selectionChord?.name ?? "-") \(!expected.isEmpty && picked == expected && s.selectionChord != nil ? "OK" : "FAIL")")
                    await shot("extras-8-picked")
                    // One clicked out, then back in.
                    if let i = picked.sorted().first, let r = l.noteRect(s.timeline.notes[i]) {
                        let centre = CGPoint(x: r.midX, y: min(r.maxY, l.stageHeight) - min(6, r.height / 2))
                        await click(centre)
                        let out = !s.selection.contains(i) && s.selection.count == picked.count - 1
                        await click(centre)
                        note("a picked note clicked out (\(out ? "gone" : "still there")) and back in (\(s.selection == picked ? "back" : "not back")) \(out && s.selection == picked ? "OK" : "FAIL")")
                    }
                    // The guitar shapes for what was picked, drawn on their own to look at.
                    if let chord = s.selectionChord {
                        let names = [chord.name] + chord.others
                        let found = names.compactMap { GuitarChordBook.lookup($0) }
                        note("guitar shapes for \(names.joined(separator: " / ")): \(found.map { "\($0.name) ×\($0.shapes.count)" }.joined(separator: ", "))")
                    }
                    for (file, names) in [("guitar-picked", [s.selectionChord?.name ?? "C"] + (s.selectionChord?.others ?? [])), ("guitar-common", ["F", "Am7", "C6/A"]), ("guitar-slash", ["Cmaj7/E"])] {
                        let r = ImageRenderer(content: GuitarChordPanel(names: names, palette: .amber).frame(width: 520))
                        r.scale = 2
                        if let img = r.nsImage, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: dir + "/\(file).png"))
                        }
                    }
                    // Playing clears what was picked.
                    s.togglePlay(); await wait(0.3)
                    let cleared = s.selection.isEmpty
                    s.togglePlay(); await wait(0.2)
                    // While playing, the stage picks nothing.
                    s.togglePlay(); await wait(0.2)
                    onStage(.leftMouseDown, CGPoint(x: box.minX, y: box.minY)); await wait(0.05)
                    onStage(.leftMouseDragged, CGPoint(x: box.maxX, y: box.maxY)); await wait(0.1)
                    onStage(.leftMouseUp, CGPoint(x: box.maxX, y: box.maxY)); await wait(0.2)
                    let pickedPlaying = s.selection.count
                    s.togglePlay(); await wait(0.2)
                    note("playing clears the picked notes (\(cleared)), and picks none while playing (\(pickedPlaying)) \(cleared && pickedPlaying == 0 ? "OK" : "FAIL")")
                }
            } else { note("FAIL no window") }
            note("done")
            return
        }
        // MUSICNOTE_PRACTICE_DRIVE=wait: wait mode with a virtual keyboard, in about twenty seconds.
        if ProcessInfo.processInfo.environment["MUSICNOTE_PRACTICE_DRIVE"] == "wait" {
            var client = MIDIClientRef(), virtual = MIDIEndpointRef()
            MIDIClientCreateWithBlock("Musicnote 测试键盘" as CFString, &client, nil)
            MIDISourceCreateWithProtocol(client, "测试键盘" as CFString, ._1_0, &virtual)
            func press(_ pitch: Int) {
                for down in [true, false] {
                    var list = MIDIEventList()
                    let first = MIDIEventListInit(&list, ._1_0)
                    let word: UInt32 = (down ? 0x2090_0000 : 0x2080_0000) | UInt32(pitch) << 8 | (down ? 100 : 0)
                    _ = MIDIEventListAdd(&list, 1024, first, mach_absolute_time(), 1, [word])
                    MIDIReceivedEventList(virtual, &list)
                }
            }
            await wait(0.8)
            note("keyboard seen: \(s.keyboard.sources) \(s.keyboard.sources.contains("测试键盘") ? "OK" : "FAIL")")
            let notes = s.timeline.notes
            let grace = Int64(WaitGate.graceSeconds * 1e6)
            func ms(_ us: Int64) -> String { String(format: "%.0f", Double(us) / 1000) }
            // Plays like someone in time for `seconds` of music: each note 20 ms before it is due.
            func playAlong(from start: Int64, to end: Int64) async -> Double {
                // Whatever is owed at the start first, then everything after it as it comes.
                for p in s.awaitedPitches(atUs: s.visualUs()) { press(p) }
                var next = notes.firstIndex { $0.startUs > start } ?? notes.count
                let began = Date(), at = s.positionUs
                while s.positionUs < end, s.positionUs >= at - 1_000_000, Date().timeIntervalSince(began) < 20 {
                    let now = s.visualUs()
                    while next < notes.count, notes[next].startUs <= now + 20_000 { press(notes[next].pitch); next += 1 }
                    await wait(0.004)
                }
                return Double(s.positionUs - at) / 1e6 / Date().timeIntervalSince(began)
            }
            // Start in a gap between two notes, 0.3 s before the second.
            guard let first = notes.indices.dropFirst().first(where: { notes[$0].startUs > 1_200_000 && notes[$0].startUs - notes[$0 - 1].startUs > 350_000 }).map({ notes[$0] })
            else { note("FAIL no gap between notes to start in"); return }
            s.seek(toUs: first.startUs - 300_000)
            if !s.waitOn { s.toggleWait() }
            note("wait on, active \(s.waitActive) \(s.waitActive ? "OK" : "FAIL")")
            s.togglePlay()
            await wait(1.2)
            let held = s.positionUs
            await wait(0.4)
            let over = held - first.startUs
            note("stopped for the first note (pitch \(first.pitch)): held \(e.isHeldAtGate), page says waiting \(s.waiting), \(ms(over)) ms past its start (grace \(ms(grace)) ms plus the output's delay), moved \(ms(s.positionUs - held)) ms in 0.4 s \(e.isHeldAtGate && s.waiting && over >= grace - 5_000 && over < grace + 60_000 && s.positionUs == held ? "OK" : "FAIL")")
            let owed = s.awaitedPitches(atUs: s.visualUs())
            note("keys marked as owed: \(owed.sorted()) \(owed.contains(first.pitch) ? "OK" : "FAIL")")
            await shot("wait-held")
            let unused = (40...90).first { p in !notes.contains { $0.pitch == p } } ?? 22
            press(unused)
            await wait(0.3)
            note("a wrong key (\(unused)): still held \(e.isHeldAtGate) \(e.isHeldAtGate && s.positionUs == held ? "OK" : "FAIL")")
            for p in owed { press(p) }
            await wait(0.15)
            note("the owed keys pressed: \(e.isHeldAtGate && s.awaitedPitches(atUs: s.visualUs()).isEmpty == false ? "still held FAIL" : "moving on OK"), now \(ms(s.positionUs - held)) ms further")
            // Played in time, the music should not stop at all.
            let from = s.visualUs()
            let speed = await playAlong(from: from, to: min(s.durationUs - 500_000, from + 4_000_000))
            note("played in time for 4 s of music: ran at \(String(format: "%.3f", speed)) × \(abs(speed - 1) < 0.03 ? "OK (no stops)" : "FAIL")")
            // Half speed, in time.
            s.setRate(0.5)
            let from2 = s.visualUs()
            let slow = await playAlong(from: from2, to: min(s.durationUs - 500_000, from2 + 1_500_000))
            note("the same at half speed: ran at \(String(format: "%.3f", slow)) × \(abs(slow - 0.5) < 0.03 ? "OK" : "FAIL")")
            s.setRate(1)
            s.togglePlay()

            // A loop: every round asks again, starting with the loop's first note (not the lead-in's).
            let loop = s.bars.defaultLoop(at: s.durationUs / 3)
            s.setLoop(loop.lowerBound..<min(loop.upperBound, loop.lowerBound + Int64(s.bars.barUs * 2)))
            if let l = s.loop, let range = s.playRange, let inLoop = notes.first(where: { $0.startUs >= l.lowerBound && $0.startUs < l.upperBound }) {
                let wraps0 = e.loopWraps
                s.togglePlay()
                // Round one played in time, to the end of the loop.
                var next = notes.firstIndex { $0.startUs >= l.lowerBound } ?? notes.count
                let began = Date()
                while e.loopWraps == wraps0, Date().timeIntervalSince(began) < 15 {
                    let now = s.visualUs()
                    while next < notes.count, notes[next].startUs < l.upperBound, notes[next].startUs <= now + 20_000 { press(notes[next].pitch); next += 1 }
                    await wait(0.004)
                }
                let roundSeconds = Date().timeIntervalSince(began)
                // Round two: nobody plays.
                await wait(Double(inLoop.startUs - range.lowerBound) / 1e6 + 1.0)
                let at = s.positionUs
                note("loop \(ms(l.lowerBound))–\(ms(l.upperBound)) ms, played from \(ms(range.lowerBound)): round one took \(String(format: "%.2f", roundSeconds)) s (music \(String(format: "%.2f", Double(range.upperBound - range.lowerBound) / 1e6)) s), wrapped \(e.loopWraps - wraps0)×")
                note("round two with nobody playing: held \(e.isHeldAtGate) at \(ms(at - inLoop.startUs)) ms past the loop's first note \(e.isHeldAtGate && at - inLoop.startUs >= grace - 5_000 && at - inLoop.startUs < grace + 60_000 ? "OK" : "FAIL")")
                await shot("wait-loop")
            } else { note("FAIL no loop with notes") }

            // The keyboard goes away: nothing to wait for, the music plays on.
            MIDIEndpointDispose(virtual); MIDIClientDispose(client)
            await wait(0.8)
            let a = s.positionUs
            await wait(1.0)
            note("keyboard unplugged: active \(s.waitActive), held \(e.isHeldAtGate), moved \(ms(s.positionUs - a)) ms in a second \(!s.waitActive && !e.isHeldAtGate && s.positionUs != a ? "OK" : "FAIL")")
            s.togglePlay()
            s.toggleWait()
            if s.loopOn { s.toggleLoop() }
            note("done")
            return
        }
        s.setMidi(on: true)

        // Paused at a quarter of the way in.
        let quarter = s.durationUs / 4
        s.seek(toUs: quarter)
        await wait(0.6)
        note("seek while paused: asked \(quarter), at \(s.positionUs), drawn at \(s.visualUs())")
        await shot("1-paused")

        // Playing at full speed, then at half.
        func measure(_ seconds: Double) async -> Double {
            let a = s.positionUs, t = Date()
            await wait(seconds)
            return Double(s.positionUs - a) / 1e6 / Date().timeIntervalSince(t)
        }
        s.togglePlay()
        await wait(0.5)
        let drawnBefore = PracticeStageView.framesDrawn
        let full = await measure(2)
        // Nothing changes any view state during these two seconds: the stage has to redraw by itself.
        let fps = Double(PracticeStageView.framesDrawn - drawnBefore) / 2
        note("stage redrew \(String(format: "%.0f", fps)) times a second while playing, with no other change on the page \(fps >= 20 ? "OK" : "FAIL: the stage is not redrawing by itself")")
        note("speed 1.0: position moved at \(String(format: "%.3f", full)) × real time \(abs(full - 1) < 0.03 ? "OK" : "FAIL")")
        let lead = Double(s.visualUs() - s.positionUs) / 1000
        note("drawn position against the engine's: \(String(format: "%+.1f", lead)) ms (negative: the picture waits for the sound to come out)")
        s.setRate(0.5)
        await wait(0.6)
        let half = await measure(2)
        note("speed 0.5 set while playing: position moved at \(String(format: "%.3f", half)) × real time \(abs(half - 0.5) < 0.03 ? "OK" : "FAIL")")
        await shot("2-playing-half-speed")

        // Keys: − and = step the speed, L the loop, [ and ] its ends, space play/pause.
        key("-", code: 27); await wait(0.2)
        note("key −: speed \(s.settings.rate) \(abs(s.settings.rate - 0.5) < 1e-9 ? "OK (already at the slowest)" : "FAIL")")
        key("=", code: 24); await wait(0.2)
        note("key =: speed \(s.settings.rate) \(abs(s.settings.rate - 0.55) < 1e-9 ? "OK" : "FAIL")")
        key("=", code: 24); key("=", code: 24); await wait(0.2)
        key("-", code: 27); await wait(0.2)
        note("keys = = −: speed \(s.settings.rate) \(abs(s.settings.rate - 0.6) < 1e-9 ? "OK" : "FAIL")")
        key("l", code: 37); await wait(0.3)
        note("key L: loop \(s.loopOn ? "on" : "off") \(s.loop.map { "\($0.lowerBound)–\($0.upperBound) (bars \(s.bars.label($0)))" } ?? "-") \(s.loopOn ? "OK" : "FAIL")")
        key(" ", code: 49); await wait(0.3)
        note("key space: \(e.isPlaying ? "playing FAIL" : "paused OK")")
        key(" ", code: 49); await wait(0.3)
        note("key space again: \(e.isPlaying ? "playing OK" : "paused FAIL")")

        // The loop holds the position: one bar of lead-in before A, never past B.
        s.setRate(1)
        if let range = s.playRange, let loop = s.loop {
            var lowest = Int64.max, highest = Int64.min, wraps = 0, last = s.positionUs
            let span = Double(range.upperBound - range.lowerBound) / 1e6
            let t = Date()
            while Date().timeIntervalSince(t) < min(span * 1.6 + 1, 25) {
                await wait(0.05)
                let p = s.positionUs
                if p < last - 500_000 { wraps += 1 }
                last = p; lowest = min(lowest, p); highest = max(highest, p)
            }
            let inside = lowest >= range.lowerBound - 50_000 && highest <= range.upperBound + 50_000
            note("loop A–B \(loop.lowerBound)–\(loop.upperBound), played \(range.lowerBound)–\(range.upperBound): position stayed in \(lowest)–\(highest), wrapped \(wraps)× \(inside && wraps >= 1 ? "OK" : "FAIL")")
            await shot("3-looping")
            key("]", code: 30); await wait(0.3)
            note("key ]: loop now \(s.loop.map { "\($0.lowerBound)–\($0.upperBound)" } ?? "-")")
        } else { note("FAIL no loop to play") }

        // Real mouse drags, posted to the app as the system would: the speed slider dragged from
        // full speed to half over a second and a half, then the timeline dragged across four bars.
        if let w = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let content = w.contentView {
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint) {
                if let ev = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                    NSApp.postEvent(ev, atStart: false)
                }
            }
            func sliders(_ v: NSView) -> [NSSlider] { (v as? NSSlider).map { [$0] } ?? v.subviews.flatMap(sliders) }
            if s.loopOn { s.toggleLoop() }
            s.setRate(1)
            s.seek(toUs: s.durationUs / 8)
            if !e.isPlaying { s.togglePlay() }
            await wait(0.8)
            let sf = PracticeTopBar.debugSpeedFrame
            note("speed slider at \(sf), AppKit sliders in the window: \(sliders(content).count)")
            if sf.width > 10 {
                let y = content.bounds.height - sf.midY, right = sf.maxX - 8, left = sf.minX + 8
                mouse(.leftMouseDown, CGPoint(x: right, y: y))
                await wait(0.1)
                var line: [String] = []
                var last = s.positionUs, lastT = Date()
                let frames = PracticeStageView.framesDrawn
                let dragTicks = TransportModel.ticks
                let dragBegan = Date()
                defer {
                    let perSecond = Double(TransportModel.ticks - dragTicks) / Date().timeIntervalSince(dragBegan)
                    note("during the speed drag the time display's timer ticked \(String(format: "%.0f", perSecond)) times a second \(perSecond >= 20 ? "OK" : "FAIL: it stands still while a mouse button is down")")
                }
                // 150 small moves, 10 ms apart, as a hand would drag; a reading every tenth of a second.
                for step in 1...150 {
                    mouse(.leftMouseDragged, CGPoint(x: right + (left - right) * CGFloat(step) / 150, y: y))
                    await wait(0.01)
                    if step % 10 == 0 {
                        let p = s.positionUs, t = Date()
                        line.append(String(format: "%.2f→%.2f", s.settings.rate, Double(p - last) / 1e6 / t.timeIntervalSince(lastT)))
                        last = p; lastT = t
                    }
                }
                let fps = Double(PracticeStageView.framesDrawn - frames) / Date().timeIntervalSince(lastT.addingTimeInterval(-0.1 * Double(line.count) + 0.1)).magnitude
                let endRate = s.settings.rate
                await wait(0.5)
                let held = await measure(0.5)
                mouse(.leftMouseUp, CGPoint(x: left, y: y))
                await wait(0.3)
                note("speed slider dragged 1.0 → 0.5, each 0.1 s as (setting→measured speed): \(line.joined(separator: " "))")
                note("  at the end of the drag: setting \(endRate), measured \(String(format: "%.2f", held)) with the button still down \(abs(endRate - 0.5) < 0.03 && abs(held - 0.5) < 0.05 ? "OK" : "FAIL"); stage redrew about \(String(format: "%.0f", fps)) times a second during the drag")
            } else { note("FAIL speed slider not found") }
            // The engine's own response to one jump in speed, read every 50 ms.
            s.setRate(1); await wait(1)
            s.setRate(0.5)
            var response: [String] = []
            var p0 = s.positionUs, t0 = Date()
            for _ in 1...12 {
                await wait(0.05)
                let p = s.positionUs, t = Date()
                response.append(String(format: "%.2f", Double(p - p0) / 1e6 / t.timeIntervalSince(t0)))
                p0 = p; t0 = t
            }
            note("one jump 1.0 → 0.5, speed every 50 ms after it: \(response.joined(separator: " "))")
            // How long a seek holds the main thread.
            let began = Date()
            for i in 0..<100 { s.seek(toUs: s.durationUs / 3 + Int64(i) * 10_000) }
            note("100 seeks took \(String(format: "%.1f", Date().timeIntervalSince(began) * 1000)) ms on the main thread")
            s.setRate(1)
            let f = PracticeTimeline.debugFrame
            if f.width > 10 {
                func point(_ us: Int64) -> CGPoint {
                    CGPoint(x: f.minX + CGFloat(Double(us) / Double(s.durationUs)) * f.width, y: content.bounds.height - (f.minY + 34))
                }
                let from = s.durationUs / 2, to = s.durationUs / 2 + Int64(s.bars.barUs * 2)
                mouse(.leftMouseDown, point(from))
                await wait(0.15)
                var line: [String] = []
                var frames = PracticeStageView.framesDrawn
                let dragBegan = Date()
                for step in 1...100 {
                    let target = from + (to - from) * Int64(step) / 100
                    mouse(.leftMouseDragged, point(target))
                    await wait(0.01)
                    if step % 10 == 0 { line.append(String(format: "%.2f/%.2f", Double(target) / 1e6, Double(s.positionUs) / 1e6)) }
                }
                let dragFps = Double(PracticeStageView.framesDrawn - frames) / Date().timeIntervalSince(dragBegan)
                note("timeline drag of 100 moves 10 ms apart took \(String(format: "%.2f", Date().timeIntervalSince(dragBegan))) s")
                // Held still at the end of the drag: playback should carry on from there.
                frames = PracticeStageView.framesDrawn
                let heldSpeed = await measure(1)
                let heldFps = Double(PracticeStageView.framesDrawn - frames)
                mouse(.leftMouseUp, point(to))
                await wait(0.3)
                note("timeline dragged, each 0.1 s as (mouse at/position, seconds): \(line.joined(separator: " "))")
                note("  stage redrew \(String(format: "%.0f", dragFps)) times a second while dragging; held still with the button down, playback ran at \(String(format: "%.2f", heldSpeed)) × and the stage redrew \(String(format: "%.0f", heldFps)) times a second \(abs(heldSpeed - 1) < 0.1 && heldFps >= 20 ? "OK" : "FAIL")")
            } else { note("FAIL timeline not found") }
        }

        // A keyboard: a virtual MIDI source stands in for the piano. A key the music asks for
        // is judged right, another wrong, and both are forgotten when released.
        var midiClient = MIDIClientRef(), virtual = MIDIEndpointRef()
        MIDIClientCreateWithBlock("Musicnote 测试键盘" as CFString, &midiClient, nil)
        MIDISourceCreateWithProtocol(midiClient, "测试键盘" as CFString, ._1_0, &virtual)
        func send(_ pitch: Int, down: Bool) {
            var list = MIDIEventList()
            let first = MIDIEventListInit(&list, ._1_0)
            let word: UInt32 = (down ? 0x2090_0000 : 0x2080_0000) | UInt32(pitch) << 8 | (down ? 100 : 0)
            _ = MIDIEventListAdd(&list, 1024, first, mach_absolute_time(), 1, [word])
            MIDIReceivedEventList(virtual, &list)
        }
        await wait(0.8)
        note("keyboard sources seen: \(s.keyboard.sources) \(s.keyboard.sources.contains("测试键盘") ? "OK" : "FAIL")")
        if e.isPlaying { s.togglePlay() }
        if s.loopOn { s.toggleLoop() }
        // A long note whose pitch is silent for the two seconds before it, so an early press has nothing to land on.
        if let target = s.timeline.notes.first(where: { n in
            n.startUs > s.durationUs / 3 && n.endUs - n.startUs > 300_000
                && !s.timeline.notes.contains { $0.pitch == n.pitch && $0.endUs > n.startUs - 2_000_000 && $0.startUs < n.startUs }
        }) {
            let unused = (40...90).first { p in !s.timeline.notes.contains { $0.pitch == p } } ?? 22
            s.seek(toUs: target.startUs + 50_000)
            await wait(0.4)
            send(target.pitch, down: true); send(unused, down: true)
            await wait(0.3)
            note("paused inside a note of pitch \(target.pitch): pressing it is \(s.judge.held[target.pitch].map { "\($0)" } ?? "not seen") \(s.judge.held[target.pitch] == .hit ? "OK" : "FAIL"); pressing \(unused) is \(s.judge.held[unused].map { "\($0)" } ?? "not seen") \(s.judge.held[unused] == .wrong ? "OK" : "FAIL")")
            await shot("4-keys-pressed")
            send(target.pitch, down: false); send(unused, down: false)
            await wait(0.3)
            note("released: \(s.judge.held.count) keys held \(s.judge.held.isEmpty ? "OK" : "FAIL")")
            // Playing: press the next long note as it arrives, and the same pitch half a second too early.
            s.seek(toUs: max(0, target.startUs - 1_500_000))
            s.togglePlay()
            await wait(0.3) // the display clock catches up with the seek at the next rendered buffer
            while s.visualUs() < target.startUs - 600_000, e.isPlaying { await wait(0.01) }
            send(target.pitch, down: true); await wait(0.1)
            let early = s.judge.held[target.pitch]
            send(target.pitch, down: false)
            while s.visualUs() < target.startUs, e.isPlaying { await wait(0.005) }
            send(target.pitch, down: true); await wait(0.1)
            let onTime = s.judge.held[target.pitch]
            send(target.pitch, down: false)
            note("playing: pitch \(target.pitch) pressed 0.6 s early is \(early.map { "\($0)" } ?? "not seen") \(early == .wrong ? "OK" : "FAIL"), pressed as it arrives is \(onTime.map { "\($0)" } ?? "not seen") \(onTime == .hit ? "OK" : "FAIL")")
        } else { note("FAIL no long note to press") }
        MIDIEndpointDispose(virtual); MIDIClientDispose(midiClient)
        await wait(0.6)
        note("keyboard unplugged: sources \(s.keyboard.sources) \(s.keyboard.sources.contains("测试键盘") ? "FAIL" : "OK")")
        if !e.isPlaying { s.togglePlay() }

        // The other palette.
        UserDefaults.standard.set("cool", forKey: "practicePalette")
        await wait(0.8)
        await shot("5-cool")
        s.togglePlay()
        if s.loopOn { s.toggleLoop() }
        s.setMidi(on: false)
        note("done")
    }
}
