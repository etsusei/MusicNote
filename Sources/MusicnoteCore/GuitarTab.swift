import Foundation

// MARK: - Guitar tab

/// One note of a guitar tab: where it sounds in the clip, which string and fret play it, and
/// how (hammer-on, bend, …). Times are clip-local, like every other note in the app.
public struct GuitarTabNote: Codable, Hashable, Sendable {
    public var startUs: Int64
    public var endUs: Int64
    /// 1 is the high E string, 6 the low E.
    public var string: Int
    /// Counted from the capo; 0 is the open string (or the capo fret).
    public var fret: Int
    /// The sounding MIDI pitch: open string + capo + fret.
    public var pitch: Int
    public var velocity: Int
    public var techniques: [GuitarTechnique]
    /// Semitones bent, when `techniques` has `.bend`.
    public var bend: Double?

    public init(startUs: Int64, endUs: Int64, string: Int, fret: Int, pitch: Int, velocity: Int, techniques: [GuitarTechnique] = [], bend: Double? = nil) {
        self.startUs = startUs; self.endUs = endUs; self.string = string; self.fret = fret; self.pitch = pitch
        self.velocity = velocity; self.techniques = techniques; self.bend = bend
    }
}

public enum GuitarTechnique: String, Codable, Hashable, Sendable, CaseIterable {
    case bend, release
    case slideUp = "slide_up", slideDown = "slide_down", slideIn = "slide_in", slideOut = "slide_out"
    case hammer, pull, vibrato, mute
    case palmMute = "palm_mute", harmonic
    case letRing = "let_ring"
    case strumDown = "strum_down", strumUp = "strum_up"

    /// The mark a tab prints for it (empty when it is shown another way).
    public var mark: String {
        switch self {
        case .bend: "b"
        case .release: "r"
        case .slideUp: "/"
        case .slideDown: "\\"
        case .slideIn: "/"
        case .slideOut: "\\"
        case .hammer: "h"
        case .pull: "p"
        case .vibrato: "~"
        case .mute: "x"
        case .palmMute: "P.M."
        case .harmonic: "<>"
        case .letRing: ""
        case .strumDown: "↓"
        case .strumUp: "↑"
        }
    }

    public var display: String {
        switch self {
        case .bend: "推弦"
        case .release: "推回"
        case .slideUp: "上滑"
        case .slideDown: "下滑"
        case .slideIn: "滑入"
        case .slideOut: "滑出"
        case .hammer: "击弦"
        case .pull: "勾弦"
        case .vibrato: "揉弦"
        case .mute: "闷音"
        case .palmMute: "制音"
        case .harmonic: "泛音"
        case .letRing: "延音"
        case .strumDown: "下扫"
        case .strumUp: "上扫"
        }
    }
}

public enum GuitarSide: String, Codable, Hashable, Sendable {
    case left, right, center

    public var display: String {
        switch self { case .left: "左"; case .right: "右"; case .center: "中" }
    }
}

public struct GuitarTabTrack: Codable, Hashable, Sendable {
    public var name: String
    public var side: GuitarSide
    public var capo: Int
    public var notes: [GuitarTabNote]

    public init(name: String, side: GuitarSide, capo: Int, notes: [GuitarTabNote]) {
        self.name = name; self.side = side; self.capo = capo; self.notes = notes
    }
}

/// A place the model was unsure of, for the user to listen to.
public struct GuitarTabQuestion: Codable, Hashable, Sendable {
    public var track: Int
    public var timeUs: Int64
    public var text: String

    public init(track: Int, timeUs: Int64, text: String) { self.track = track; self.timeUs = timeUs; self.text = text }
}

public enum GuitarTabStatus: String, Codable, Sendable { case running, succeeded, failed, cancelled }

/// One run of the guitar-tab agent on a clip and, when it finished, its tab. A clip keeps one
/// tab: a new run replaces it only when it succeeds, and a run that failed stays beside it so the
/// clip can say why.
public struct GuitarTab: Record {
    public static let kind = "guitarTab"
    public var id: UUID
    public var analysisId: UUID
    public var trimRevision: Int
    public var status: GuitarTabStatus
    public var model: String
    public var effort: String
    public var startedAt: Date
    public var finishedAt: Date?
    /// The run's folder, relative to the app data root: input, the model's output in `out/`.
    public var directory: String
    public var tracks: [GuitarTabTrack]
    public var capoNote: String?
    public var summary: String?
    public var questions: [GuitarTabQuestion]
    /// Notes the app dropped while reading the result (bad string/fret, outside the clip …).
    public var warnings: [String]
    public var error: String?
    /// Shell commands and listening the model went through, for the progress line.
    public var steps: Int
    public var lastMessage: String?
    /// Points of the Codex 5-hour allowance the run used, when both readings were in one window.
    public var quotaUsed: Int?

    public init(analysisId: UUID, trimRevision: Int, model: String, effort: String, directory: String) {
        id = UUID(); self.analysisId = analysisId; self.trimRevision = trimRevision; status = .running
        self.model = model; self.effort = effort; startedAt = Date(); self.directory = directory
        tracks = []; questions = []; warnings = []; steps = 0
    }

    public var ownerId: UUID? { analysisId }
    public var sortKey: Double { startedAt.timeIntervalSince1970 }
    public var noteCount: Int { tracks.reduce(0) { $0 + $1.notes.count } }
    public var seconds: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
}

// MARK: - Reading the model's tab.json

public enum GuitarTabFile {
    /// Open strings, string 1 (high E) to 6 (low E).
    public static let standardTuning = [64, 59, 55, 50, 45, 40]
    public static let maxFret = 24

    public struct Parsed: Sendable {
        public var tracks: [GuitarTabTrack]
        public var capoNote: String?
        public var summary: String?
        public var questions: [GuitarTabQuestion]
        public var warnings: [String]
    }

    private struct Raw: Decodable {
        struct Track: Decodable {
            var name: String?
            var side: String?
            var capo: Int?
            var notes: [Note]?
        }
        struct Note: Decodable {
            var start: Double?
            var end: Double?
            var string: Int?
            var fret: Int?
            var pitch: Int?
            var velocity: Int?
            var tech: [String]?
            var bend: Double?
        }
        struct Question: Decodable {
            var track: Int?
            var time: Double?
            var question: String?
        }
        var capoNote: String?
        var tracks: [Track]?
        var summary: String?
        var uncertain: [Question]?
    }

    /// Reads `tab.json` and keeps what is playable: a note whose string, fret and pitch don't
    /// agree is fixed from its string and fret when that is unambiguous, else dropped, and every
    /// change is written into `warnings`.
    public static func parse(_ data: Data, durationUs: Int64) throws -> Parsed {
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) } catch {
            throw WorkerError(code: "TAB_INVALID", message: "tab.json 读不出来：\(error.localizedDescription)", retryable: false)
        }
        var warnings: [String] = []
        var tracks: [GuitarTabTrack] = []
        for (ti, t) in (raw.tracks ?? []).enumerated() {
            let name = (t.name?.isEmpty == false ? t.name! : "吉他 \(ti + 1)")
            let capo = min(max(t.capo ?? 0, 0), 12)
            var notes: [GuitarTabNote] = []
            var dropped = 0, fixed = 0
            for n in t.notes ?? [] {
                guard let s = n.start, let st = n.string, let f = n.fret, (1...6).contains(st), (0...maxFret).contains(f) else { dropped += 1; continue }
                let startUs = Int64((s * 1_000_000).rounded())
                var endUs = Int64(((n.end ?? s + 0.1) * 1_000_000).rounded())
                guard startUs < durationUs, startUs >= -500_000 else { dropped += 1; continue }
                endUs = min(max(endUs, startUs + 20_000), durationUs + 2_000_000)
                let pitch = standardTuning[st - 1] + capo + f
                if let p = n.pitch, p != pitch { fixed += 1 }
                let techs = (n.tech ?? []).compactMap(GuitarTechnique.init(rawValue:))
                notes.append(GuitarTabNote(startUs: max(0, startUs), endUs: endUs, string: st, fret: f, pitch: pitch,
                                           velocity: min(max(n.velocity ?? 90, 1), 127), techniques: techs,
                                           bend: techs.contains(.bend) ? (n.bend ?? 1) : n.bend))
            }
            notes.sort { ($0.startUs, $0.string) < ($1.startUs, $1.string) }
            if dropped > 0 { warnings.append("\(name)：\(dropped) 个音的弦、品或时间不合法，没有导入") }
            if fixed > 0 { warnings.append("\(name)：\(fixed) 个音的音高和弦、品对不上，按弦和品算") }
            tracks.append(GuitarTabTrack(name: name, side: GuitarSide(rawValue: t.side ?? "") ?? .center, capo: capo, notes: notes))
        }
        tracks.removeAll { $0.notes.isEmpty }
        guard !tracks.isEmpty else { throw WorkerError(code: "TAB_EMPTY", message: "tab.json 里没有可用的音符", retryable: false) }
        let questions = (raw.uncertain ?? []).prefix(6).compactMap { q -> GuitarTabQuestion? in
            guard let text = q.question, !text.isEmpty else { return nil }
            return GuitarTabQuestion(track: min(max(q.track ?? 0, 0), tracks.count - 1), timeUs: Int64(((q.time ?? 0) * 1_000_000).rounded()), text: text)
        }
        return Parsed(tracks: tracks, capoNote: raw.capoNote, summary: raw.summary, questions: questions, warnings: warnings)
    }
}
