import Foundation

/// Runs the guitar-tab agent: the model gets a folder with the guitar stem, the clip's confirmed
/// timing and `workers/guitartab/PROMPT.md`, and works in it with a shell (Codex's
/// workspace-write sandbox: it can write only inside that folder, no network) until it has
/// written `out/tab.json`. It listens to audio itself through Codex's code mode.
public enum GuitarTabRunner {
    public struct Config: Sendable {
        /// A Codex new enough to pass audio to the model (the one inside ChatGPT.app).
        public var codex: String
        public var model: String
        public var effort: String
        /// `workers/guitartab/.venv/bin`: python with basic-pitch, pyguitarpro …
        public var toolsBin: String
        public var promptTemplate: URL
        public var soundFont: String

        public init(codex: String, model: String, effort: String, toolsBin: String, promptTemplate: URL, soundFont: String) {
            self.codex = codex; self.model = model; self.effort = effort; self.toolsBin = toolsBin
            self.promptTemplate = promptTemplate; self.soundFont = soundFont
        }
    }

    public struct Progress: Sendable {
        public var steps: Int
        /// The model's latest note on what it is doing.
        public var message: String?
    }

    public struct Meta: Encodable, Sendable {
        public struct BarLine: Encodable, Sendable {
            public var bar: Int
            public var seconds: Double
        }
        public struct MeterInfo: Encodable, Sendable {
            public var beatsPerBar: Int
            public var beatUnit: Int
        }
        public var title: String
        public var artist: String
        public var bpm: Double
        public var meter: MeterInfo
        public var key: String
        public var firstBarSeconds: Double
        public var barLines: [BarLine]
        public var durationSeconds: Double
        /// Guitar runs say how the strings are tuned; nil leaves it out.
        public var tuning: String? = "standard E2 A2 D3 G3 B3 E4"
        /// Which part of the band the audio is (the clip's chosen stems), when it is not the guitar.
        public var part: String?

        /// The clip's confirmed grid as practice draws it: bar 1 at the anchor, a pickup before it.
        public init(title: String, artist: String, timing: TimingConfirmation, durationUs: Int64) {
            let g = timing.anchoredOnBeat.grid
            let barUs = max(1, g.beatUs * g.meter.quarterBeatsPerBar)
            let anchor = g.barAnchorUs ?? g.beatOriginUs
            var lines: [BarLine] = []
            var k = Int(floor(Double(-anchor) / barUs))
            while true {
                let t = anchor + Int64((Double(k) * barUs).rounded())
                if t > durationUs { break }
                if t >= 0 { lines.append(BarLine(bar: k + 1, seconds: (Double(t) / 1_000_000 * 1000).rounded() / 1000)) }
                k += 1
            }
            self.title = title; self.artist = artist; bpm = g.bpm
            meter = MeterInfo(beatsPerBar: g.meter.numerator, beatUnit: g.meter.denominator)
            key = "\(timing.key.tonicName) \(timing.key.mode == .minor ? "minor" : "major")"
            firstBarSeconds = (Double(anchor) / 1_000_000 * 1000).rounded() / 1000
            barLines = lines
            durationSeconds = Double(durationUs) / 1_000_000
        }
    }

    /// Lays out the run's folder: `input/guitar.mp3` (+ `input/original.mp3`), `meta.json`,
    /// `PROMPT.md`, and empty `out/` and `work/`.
    public static func prepare(dir: URL, stem: URL, original: URL?, meta: Meta, config: Config) throws {
        let fm = FileManager.default
        for sub in ["input", "out", "work"] {
            try fm.createDirectory(at: dir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        let guitar = dir.appendingPathComponent("input/guitar.mp3")
        try? fm.removeItem(at: guitar)
        try fm.copyItem(at: stem, to: guitar)
        if let original {
            let dest = dir.appendingPathComponent("input/original.mp3")
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: original, to: dest)
        }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(meta).write(to: dir.appendingPathComponent("meta.json"))
        let prompt = try String(contentsOf: config.promptTemplate, encoding: .utf8)
            .replacingOccurrences(of: "{{SOUNDFONT}}", with: config.soundFont)
        try prompt.write(to: dir.appendingPathComponent("PROMPT.md"), atomically: true, encoding: .utf8)
    }

    /// Runs the model in `dir` until it finishes. Returns its last message. Cancelling the task
    /// stops the model's process.
    public static func run(dir: URL, config: Config, onProgress: @escaping @Sendable (Progress) -> Void) async throws -> String {
        let args = ["exec", "--ignore-user-config", "--ephemeral", "--skip-git-repo-check",
                    "-s", "workspace-write", "-C", dir.path, "-m", config.model,
                    "-c", "model_reasoning_effort=\"\(config.effort)\"", "-c", "approval_policy=\"never\"",
                    "--json", "-o", dir.appendingPathComponent("out/final.txt").path,
                    "按当前目录里 PROMPT.md 的要求完成任务。"]
        let w = WorkerProcess(config.codex, args)
        w.currentDirectory = dir
        w.stdinData = Data()
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [config.toolsBin, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["PYTHONWARNINGS"] = "ignore"
        w.environment = env
        let state = RunState()
        let r = try await w.run { line in
            guard let m = decodeJSONLine(line), let type = m["type"] as? String else { return }
            let item = m["item"] as? [String: Any]
            switch type {
            case "item.completed":
                switch item?["type"] as? String {
                case "agent_message":
                    if let t = item?["text"] as? String { onProgress(state.message(t)) }
                case "command_execution", "mcp_tool_call", "custom_tool_call", "function_call":
                    onProgress(state.step())
                default: break
                }
            case "turn.failed":
                state.fail((m["error"] as? [String: Any])?["message"] as? String ?? "模型没有完成")
            case "error":
                if let msg = m["message"] as? String { state.fail(msg) }
            default: break
            }
        }
        if let e = state.error { throw mapError(e) }
        guard r.status == 0 else { throw mapError(r.stderr.isEmpty ? "Codex 退出（\(r.status)）" : String(r.stderr.suffix(400))) }
        return (try? String(contentsOf: dir.appendingPathComponent("out/final.txt"), encoding: .utf8)) ?? state.last ?? ""
    }

    static func mapError(_ message: String) -> WorkerError {
        let low = message.lowercased()
        if low.contains("login") || low.contains("401") || low.contains("unauthorized") {
            return WorkerError(code: "LOGIN_REQUIRED", message: "Codex 需要重新登录", retryable: false)
        }
        if low.contains("usage limit") || low.contains("rate limit") || low.contains("quota") {
            return WorkerError(code: "QUOTA_EXHAUSTED", message: "Codex 额度用完了：\(message.prefix(200))", retryable: true)
        }
        if low.contains("model") && (low.contains("not") || low.contains("unsupported") || low.contains("does not exist")) {
            return WorkerError(code: "MODEL_UNAVAILABLE", message: "模型不可用：\(message.prefix(200))", retryable: false)
        }
        return WorkerError(code: "PROVIDER_ERROR", message: String(message.prefix(400)))
    }

    private final class RunState: @unchecked Sendable {
        private let lock = NSLock()
        private var steps = 0
        private(set) var last: String?
        private(set) var error: String?

        func step() -> Progress { lock.lock(); defer { lock.unlock() }; steps += 1; return Progress(steps: steps, message: last) }
        func message(_ t: String) -> Progress { lock.lock(); defer { lock.unlock() }; last = t; return Progress(steps: steps, message: t) }
        func fail(_ m: String) { lock.lock(); error = m; lock.unlock() }
    }
}
