import Foundation
import MusicnoteCore

/// One run of the piano-check agent on a clip: the model listens to the stem the MIDI was
/// transcribed from, corrects the MIDI practice uses, and the result becomes the clip's newest
/// take (`PracticeMidi`), so "不用这一版" goes back to what was there. A clip keeps the record
/// of its latest run only.
public struct PianoCheck: Record {
    public static let kind = "pianoCheck"
    public var id: UUID
    public var analysisId: UUID
    public var status: GuitarTabStatus
    public var model: String
    public var effort: String
    public var startedAt: Date
    public var finishedAt: Date?
    /// The run's folder, relative to the app data root.
    public var directory: String
    /// The take the run corrected (nil: the transcription) and the take it made.
    public var baseTakeId: UUID?
    public var takeId: UUID?
    public var changes: PianoCheckChanges?
    public var summary: String?
    public var questions: [PianoCheckQuestion]
    public var warnings: [String]
    public var error: String?
    public var steps: Int
    public var lastMessage: String?
    public var quotaUsed: Int?

    public init(analysisId: UUID, model: String, effort: String, directory: String, baseTakeId: UUID?) {
        id = UUID(); self.analysisId = analysisId; status = .running; self.model = model; self.effort = effort
        startedAt = Date(); self.directory = directory; self.baseTakeId = baseTakeId
        questions = []; warnings = []; steps = 0
    }

    public var ownerId: UUID? { analysisId }
    public var sortKey: Double { startedAt.timeIntervalSince1970 }
    public var seconds: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
}

public struct PianoCheckQuestion: Codable, Hashable, Sendable {
    public var timeUs: Int64
    public var text: String
    public init(timeUs: Int64, text: String) { self.timeUs = timeUs; self.text = text }
}

/// How the corrected notes differ from the ones the run started from.
public struct PianoCheckChanges: Codable, Hashable, Sendable {
    public var added: Int
    public var removed: Int
    /// Same key, struck at about the same time, but moved or held for another length.
    public var changed: Int
    public var kept: Int

    public var total: Int { added + removed + changed }

    /// Pairs each corrected note with the closest unclaimed one of the same pitch struck within
    /// 60 ms; a pair within 15 ms at the start and 40 ms at the end is the same note.
    public static func between(_ before: [MidiNote], _ after: [MidiNote]) -> PianoCheckChanges {
        var byPitch: [Int: [MidiNote]] = [:]
        for n in before { byPitch[n.pitch, default: []].append(n) }
        var used = Set<UUID>()
        var added = 0, changed = 0, kept = 0
        for n in after {
            let near = (byPitch[n.pitch] ?? []).filter { !used.contains($0.id) && abs($0.startUs - n.startUs) <= 60_000 }
            guard let m = near.min(by: { abs($0.startUs - n.startUs) < abs($1.startUs - n.startUs) }) else { added += 1; continue }
            used.insert(m.id)
            if abs(m.startUs - n.startUs) <= 15_000 && abs(m.endUs - n.endUs) <= 40_000 { kept += 1 } else { changed += 1 }
        }
        return PianoCheckChanges(added: added, removed: before.count - used.count, changed: changed, kept: kept)
    }
}

// MARK: - Reading the model's notes.json

public enum PianoCheckFile {
    public struct Parsed: Sendable {
        public var notes: [MidiNote]
        public var pedals: [PedalSpan]
        public var summary: String?
        public var questions: [PianoCheckQuestion]
        public var warnings: [String]
    }

    private struct Raw: Decodable {
        struct Note: Decodable { var start: Double?; var end: Double?; var pitch: Int?; var velocity: Int? }
        struct Span: Decodable { var start: Double?; var end: Double? }
        struct Question: Decodable { var time: Double?; var question: String? }
        var notes: [Note]?
        var pedals: [Span]?
        var summary: String?
        var uncertain: [Question]?
    }

    /// Reads `notes.json`: notes on the piano's keys inside the clip are kept (cut to it), the
    /// rest dropped and counted in `warnings`. `pedals` nil in the file keeps `fallbackPedals`.
    public static func parse(_ data: Data, durationUs: Int64, fallbackPedals: [PedalSpan] = []) throws -> Parsed {
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) } catch {
            throw WorkerError(code: "NOTES_INVALID", message: "notes.json 读不出来：\(error.localizedDescription)", retryable: false)
        }
        func us(_ s: Double) -> Int64 { Int64((s * 1_000_000).rounded()) }
        var dropped = 0
        var notes: [MidiNote] = []
        for n in raw.notes ?? [] {
            guard let s = n.start, let p = n.pitch, (21...108).contains(p) else { dropped += 1; continue }
            let start = max(0, us(s))
            let end = min(durationUs, us(n.end ?? s + 0.2))
            guard start < durationUs, end > start else { dropped += 1; continue }
            notes.append(MidiNote(pitch: p, velocity: min(max(n.velocity ?? 80, 1), 127), velocitySource: .edited,
                                  startUs: start, endUs: max(end, min(durationUs, start + 20_000)), instrument: "piano"))
        }
        notes = LogicRoundTrip.withoutOverlaps(notes)
        guard !notes.isEmpty else { throw WorkerError(code: "NOTES_EMPTY", message: "notes.json 里没有可用的音符", retryable: false) }
        let pedals = raw.pedals.map { spans in
            spans.compactMap { p -> PedalSpan? in
                guard let s = p.start, let e = p.end else { return nil }
                let a = max(0, us(s)), b = min(durationUs, us(e))
                return b > a ? PedalSpan(startUs: a, endUs: b) : nil
            }.sorted { $0.startUs < $1.startUs }
        } ?? fallbackPedals
        let questions = (raw.uncertain ?? []).prefix(8).compactMap { q -> PianoCheckQuestion? in
            guard let text = q.question, !text.isEmpty else { return nil }
            return PianoCheckQuestion(timeUs: us(q.time ?? 0), text: text)
        }
        return Parsed(notes: notes, pedals: pedals, summary: raw.summary, questions: questions,
                      warnings: dropped > 0 ? ["\(dropped) 个音的音高或时间不合法，没有导入"] : [])
    }
}
