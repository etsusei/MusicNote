// Core logic checks. Run with: swift run MusicnoteChecks
import Foundation
import MusicnoteCore

enum TagTextCheck {
    static func normalize(_ s: String) -> String {
        var t = s
        for d in ["–", "—", "−", " "] { t = t.replacingOccurrences(of: d, with: "-") }
        return t
    }
}

if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "autoanalyze" {
    exit(await runAutoAnalyze(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "skeleton" {
    exit(await runSkeleton(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "fixanchor" {
    exit(await runFixAnchor(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "fixstart" {
    exit(await runFixStart(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "tool" {
    exit(await runTool(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "adopt" {
    exit(runAdopt(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "voicings" {
    exit(runVoicings(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "regroup" {
    exit(runRegroup(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "seed" {
    exit(runSeed(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "drumwav" {
    exit(await runDrumWav(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "drums" {
    exit(await runDrumExtract(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "takeimport" {
    exit(runTakeImport(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "guitartab" {
    exit(await runGuitarTab(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "pianocheck" {
    exit(await runPianoCheck(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "practice" {
    exit(await runPracticeFiles(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "e2e" {
    let code = await runEndToEnd(Array(CommandLine.arguments.dropFirst()))
    exit(code)
}

var failures = 0
var passes = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if condition() { passes += 1 } else { failures += 1; print("FAIL \(file):\(line) \(message)") }
}
func eq<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) {
    check(a == b, "\(message) expected \(b), got \(a)", file: file, line: line)
}

// A04: 0.5 BPM rounding, halves round up.
eq(Tempo.roundToHalf(93.24), 93.0, "93.24")
eq(Tempo.roundToHalf(93.25), 93.5, "93.25")
eq(Tempo.roundToHalf(93.75), 94.0, "93.75")
eq(Tempo.roundToHalf(120.0), 120.0, "120")
check(Tempo.roundToHalf(0) == nil && Tempo.roundToHalf(-3) == nil, "non-positive rejected")
eq(Tempo.parseUserBpm("94.3"), 94.5, "typed 94.3")
check(Tempo.parseUserBpm("abc") == nil, "non-numeric rejected")

// Tap tempo: BPM from the taps' spacing, beat phase from where they landed in the clip.
do {
    var tap = TapTempo()
    for i in 0..<3 { tap.add(wallSec: 10 + Double(i) * 0.5, clipUs: 130_000 + Int64(i) * 500_000) }
    check(tap.bpm == nil, "three taps are not enough")
    // Human scatter of ±15 ms around a 120 BPM beat that starts 130 ms into the clip.
    let jitter = [0.0, 0.012, -0.015, 0.008, -0.004, 0.015, -0.010, 0.003]
    tap = TapTempo()
    for (i, j) in jitter.enumerated() {
        tap.add(wallSec: 10 + Double(i) * 0.5 + j, clipUs: 130_000 + Int64((Double(i) * 0.5 + j) * 1e6))
    }
    eq(tap.bpm, 120.0, "tapped 120")
    let origin = tap.beatOriginUs(bpm: 120) ?? -1
    check(abs(origin - 130_000) < 10_000, "tapped phase near 130 ms, got \(origin)")
    // The loop wrapped after the fifth tap: the tempo keeps all taps, the phase only the last three.
    tap = TapTempo()
    for i in 0..<8 {
        let clip: Int64 = i < 5 ? 3_000_000 + Int64(i) * 500_000 : 70_000 + Int64(i - 5) * 500_000
        tap.add(wallSec: Double(i) * 0.5, clipUs: clip)
    }
    eq(tap.bpm, 120.0, "tempo across a loop wrap")
    eq(tap.beatOriginUs(bpm: 120), 70_000, "phase from the taps after the wrap")
    // Paused playback: every tap on the same position gives a tempo but no phase.
    tap = TapTempo()
    for i in 0..<5 { tap.add(wallSec: Double(i) * 0.6, clipUs: 2_000_000) }
    eq(tap.bpm, 100.0, "tempo while paused")
    check(tap.beatOriginUs(bpm: 100) == nil, "no phase while paused")
    // A pause of more than two seconds starts over.
    tap.add(wallSec: 10, clipUs: 2_000_000)
    eq(tap.taps.count, 1, "long gap resets")
}

// Q and tempo conversions.
let grid = BeatGrid(bpm: 94.5, beatOriginUs: 0)
eq(grid.us(atQ: 2), 1_269_841, "2 beats at 94.5")
eq(grid.q(atUs: 1_269_841).rounded(), 2, "q back")
eq(Tempo.microsecondsPerQuarter(120), 500_000, "mpq")
let pickup = BeatGrid(bpm: 120, beatOriginUs: 250_000)
check(pickup.q(atUs: 0) < 0, "pickup Q negative")
eq(pickup.beatTimes(durationUs: 2_000_000), [250_000, 750_000, 1_250_000, 1_750_000], "beat times")
eq(MidiTicks.ticks(q: 1.5), 1440, "ticks")
eq(Meter(6, 8).quarterBeatsPerBar, 3, "6/8 Q per bar")

// Chord parsing.
func syms(_ s: String) -> [Int]? { ChordSymbol.parse(s).map { $0.intervals } }
eq(syms("Dm7"), [0, 3, 7, 10], "Dm7")
eq(syms("Cmaj7"), [0, 4, 7, 11], "Cmaj7")
eq(syms("C△7"), [0, 4, 7, 11], "C△7")
eq(syms("C7♯9"), [0, 4, 7, 10, 15], "C7#9")
eq(syms("C7#9"), [0, 4, 7, 10, 15], "C7#9 ascii")
eq(syms("G7(b9,#11)"), [0, 4, 7, 10, 13, 18], "G7(b9,#11)")
eq(syms("F♯ø"), [0, 3, 6, 10], "half dim")
eq(syms("Bbmaj9"), [0, 4, 7, 11, 14], "Bbmaj9")
eq(ChordSymbol.parse("Bbmaj9")?.root, 10, "Bb root")
eq(ChordSymbol.parse("C/E")?.bass, 4, "slash bass")
eq(ChordSymbol.parse("C/E")?.root, 0, "slash root stays C")
check(ChordSymbol.parse("Hello") == nil, "plain word not a chord")
check(ChordSymbol.parse("Cxyz") == nil, "garbage suffix rejected")
eq(syms("C7b9#11"), [0, 4, 7, 10, 13, 18], "stacked mods")

// Degrees (major-scale reference).
let cMajor = KeySignature(tonic: 0, tonicName: "C", mode: .major)
let cMinor = KeySignature(tonic: 0, tonicName: "C", mode: .minor)
eq(Degrees.label(symbol: "Dm7", key: cMajor)?.display, "ii7", "ii7")
eq(Degrees.label(symbol: "G7", key: cMajor)?.display, "V7", "V7")
eq(Degrees.label(symbol: "Cmaj7", key: cMajor)?.display, "Imaj7", "Imaj7")
eq(Degrees.label(symbol: "Cm", key: cMinor)?.display, "i", "minor tonic")
eq(Degrees.label(symbol: "E♭", key: cMinor)?.display, "♭III", "bIII in minor")
eq(Degrees.label(symbol: "A♭maj7", key: cMinor)?.display, "♭VImaj7", "bVI")
eq(Degrees.label(symbol: "C/E", key: cMajor)?.display, "I/3", "slash bass degree, root stays I")
eq(Degrees.label(symbol: "Bm7♭5", key: cMajor)?.display, "viiø7", "half-dim")
eq(Degrees.label(symbol: "F♯dim7", key: cMajor)?.display, "♯iv°7", "#iv°7")
eq(Degrees.tagStep(symbol: "F", key: cMajor), "4", "tag step")

// Standard voicing keeps required tones (A18).
let maj7 = StandardVoicing.pitches(symbol: "Cmaj7")!
check(Set(maj7.map { $0 % 12 }) == [0, 4, 7, 11], "maj7 keeps the seventh: \(maj7)")
let slash = StandardVoicing.pitches(symbol: "C/E")!
eq(slash.first.map { $0 % 12 }, 4, "slash bass lowest")
let c79 = StandardVoicing.pitches(symbol: "C7♯9")!
check(Set(c79.map { $0 % 12 }).isSuperset(of: [0, 4, 10, 3]), "C7#9 has #9 and 3: \(c79)")

// Transposition keeps quality and slash bass.
let ebKey = KeySignature(tonic: 3, tonicName: "E♭", mode: .major)
eq(ChordSymbol.transpose("Dm7/G", by: 3, key: ebKey), "Fm7/B♭", "transpose")

// Musicpy mapping.
eq(ChordSymbol.fromMusicpy(root: "D", type: "m7", bassPitchClass: 2, omit: [], key: cMajor), "Dm7", "musicpy m7")
eq(ChordSymbol.fromMusicpy(root: "C", type: "major", bassPitchClass: 4, omit: [], key: cMajor), "C/E", "musicpy slash")

// Context budget (A22).
eq(ContextBudget(actualWindow: 1_000_000, reserve: 32_000).trigger, 950_000, "1M trigger")
eq(ContextBudget(actualWindow: 200_000, reserve: 32_000).trigger, 168_000, "smaller window earlier")

// Grouping: an arpeggiated C major figure over 2 beats then G7 block chords.
func n(_ p: Int, _ s: Double, _ e: Double) -> MidiNote {
    MidiNote(pitch: p, startUs: Int64(s * 1_000_000), endUs: Int64(e * 1_000_000), instrument: "acoustic_piano")
}
// 120 BPM: beat = 0.5 s. Bar 1: C E G C arpeggio (eighths), bar 2: G7 block on each beat.
var notes: [MidiNote] = []
let arp = [48, 52, 55, 60, 64, 60, 55, 52]
for (i, p) in arp.enumerated() { notes.append(n(p, Double(i) * 0.25, Double(i) * 0.25 + 0.24)) }
for b in 0..<4 { for p in [43, 53, 59, 62] { notes.append(n(p, 2.0 + Double(b) * 0.5, 2.0 + Double(b) * 0.5 + 0.45)) } }
let groups = ChordGrouper().group(notes: notes, grid: BeatGrid(bpm: 120, beatOriginUs: 0), durationUs: 4_000_000, key: cMajor)
eq(groups.count, 2, "arpeggio + block → two events")
eq(groups.first?.candidates.first?.symbol, "C", "arpeggio recovers C")
eq(groups.first?.texture, .broken, "arpeggio texture")
eq(groups.last?.candidates.first?.symbol, "G7", "block G7")
eq(groups.last?.texture, .block, "block texture")

// Anticipated change: F chord pushed an eighth before beat 3 of bar 1.
var push: [MidiNote] = []
for p in [48, 52, 55] { push.append(n(p, 0, 0.74)) } // C on beats 1-2 (0 – 0.75 s)
for p in [53, 57, 60] { push.append(n(p, 0.75, 2.0)) } // F lands on the "and" of 2
let pg = ChordGrouper().group(notes: push, grid: BeatGrid(bpm: 120, beatOriginUs: 0), durationUs: 2_000_000, key: cMajor)
eq(pg.count, 2, "anticipation two events")
eq(pg.last?.startUs, 750_000, "boundary moved to the anticipated onset")

// Rests keep gaps.
let rest = [n(48, 0, 0.9), n(52, 0, 0.9), n(55, 0, 0.9), n(55, 2.0, 2.9), n(59, 2.0, 2.9), n(62, 2.0, 2.9)]
let rg = ChordGrouper().group(notes: rest, grid: BeatGrid(bpm: 120, beatOriginUs: 0), durationUs: 3_000_000, key: cMajor)
eq(rg.count, 2, "rest separates")
check((rg.last?.startUs ?? 0) >= 2_000_000 - 1, "second event starts after rest")

// MIDI writer emits a valid header and end-of-track.
let midi = MidiFileWriter(bpm: 94.5, meter: .fourFour, key: cMajor)
    .data(notes: [.init(pitch: 60, velocity: 100, startTick: 0, durationTicks: 960)])
check(midi.prefix(4) == Data("MThd".utf8), "MThd")
check(midi.suffix(4) == Data([0x00, 0xFF, 0x2F, 0x00]), "end of track")


// Playground (A23–A26): transposition keeps quality and slash bass; sustained notes aren't duplicated.
let srcTiming = TimingConfirmation(trimRevision: 1, bpm: 120, beatOriginUs: 0, meter: .fourFour, meterConfirmed: true, barAnchorUs: 0, key: cMajor)
let sustain = MidiNote(pitch: 36, startUs: 0, endUs: 2_000_000)
let e1n = [sustain, n(52, 0, 0.9), n(55, 0, 0.9)]
let e2n = [n(53, 1.0, 1.9), n(57, 1.0, 1.9)]
let allN = e1n + e2n
let ev1 = ChordEvent(id: "chord-01", order: 0, startUs: 0, endUs: 1_000_000, noteIds: e1n.map(\.id), noteRoles: [:], texture: .block, excludedNoteIds: [], namingPitches: [], candidates: [], symbol: "C/E", namingSource: .user, manualOverride: true, degree: nil, bassPitch: nil)
let ev2 = ChordEvent(id: "chord-02", order: 1, startUs: 1_000_000, endUs: 2_000_000, noteIds: [sustain.id] + e2n.map(\.id), noteRoles: [:], texture: .block, excludedNoteIds: [], namingPitches: [], candidates: [], symbol: "Fmaj7", namingSource: .user, manualOverride: true, degree: nil, bassPitch: nil)
let ctx = PlaygroundOps.SourceContext(analysisId: UUID(), harmonyRevision: 1, timing: srcTiming, notes: allN, segmentDurationUs: 2_000_000)
let dKey = KeySignature(tonic: 2, tonicName: "D", mode: .major)
let blocks = try! PlaygroundOps.blocks(events: [ev1, ev2], context: ctx, kind: "progression", voicing: .original, target: dKey)
eq(blocks.map(\.symbol), ["D/F♯", "Gmaj7"], "transposed symbols")
eq(blocks[1].startQ, 2, "second block at beat 2")
eq(blocks.flatMap { $0.originalNotes }.filter { $0.sourceNoteId == sustain.id }.count, 1, "sustain once")
eq(blocks[0].originalNotes.first { $0.sourceNoteId == sustain.id }?.pitch, 38, "transposed by +2")
check((try? PlaygroundOps.blocks(events: [ev1], context: ctx, kind: "chord", voicing: .original, target: dKey, octaveShift: -4)) == nil, "out of range rejected")
var resized = blocks[1]; resized.durationQ = 4
eq(PlaygroundOps.sounding(resized).first?.durationQ, 3.6, "edge drag scales inner timing (2→4 beats doubles 1.8)")
let sk = try! PlaygroundOps.skeletonBlocks(backbone: ["chord-02"], events: [ev1, ev2], context: ctx, voicing: .original, target: cMajor)
eq(sk.first?.startQ, 2, "skeleton keeps original gap")
check(sk.first?.simplified == true, "skeleton marked simplified")
var proj = PlaygroundProject(title: "t", key: cMajor, bpm: 100, meter: .fourFour)
proj.sections[0].blocks = blocks
let mid = PlaygroundOps.exportMidi(proj)
check(mid.count > 40, "playground midi")
eq(PlaygroundOps.problems(proj).count, 0, "no problems")
proj.sections[0].blocks.append(blocks[0])
check(!PlaygroundOps.problems(proj).isEmpty, "overlap reported")
eq(TagTextCheck.normalize("4–5–3–6"), TagTextCheck.normalize("4-5-3-6"), "tag normalize")

// Fast chromatic planing between beats: A → A♭ → G on eighths at 140 BPM, then G held.
let bm = KeySignature(tonic: 11, tonicName: "B", mode: .minor)
let b140 = 60.0 / 140
var plan: [MidiNote] = []
func at(_ q: Double, _ len: Double, _ ps: [Int]) { for p in ps { plan.append(n(p, q * b140, (q + len) * b140 - 0.01)) } }
at(0, 3, [54, 58, 61, 66])          // F♯ for three beats
at(3.5, 0.5, [57, 61, 64, 73])      // A on the "and" of 4
at(4, 0.5, [56, 60, 63, 72])        // A♭ (G♯) on beat 1
at(4.5, 4.5, [55, 59, 62, 71])      // G from the "and" of 1
let pl = ChordGrouper().group(notes: plan, grid: BeatGrid(bpm: 140, beatOriginUs: 0), durationUs: Int64(9 * b140 * 1e6), key: bm)
eq(pl.map { $0.candidates.first?.symbol ?? "?" }, ["F♯", "A", "G♯", "G"], "chromatic planing keeps each half-beat chord")

// A repeat whose second ending changes chords keeps its own changes (no forced alignment).
var rp: [MidiNote] = []
func put(_ q: Double, _ len: Double, _ ps: [Int]) { for p in ps { rp.append(n(p, q * b140, (q + len) * b140 - 0.01)) } }
for k in 0..<2 {
    let o = Double(k) * 16
    put(o + 0, 4, [54, 59, 61, 64])            // F♯sus
    put(o + 4, 8, [55, 59, 62])                // G
    if k == 0 { put(o + 12, 4, [54, 57, 61]) } // F♯m
    else { put(o + 12, 2, [52, 55, 59]); put(o + 14, 2, [54, 58, 61]) } // Em → F♯ the second time
}
let rg2 = ChordGrouper().group(notes: rp, grid: BeatGrid(bpm: 140, beatOriginUs: 0, barAnchorUs: 0), durationUs: Int64(32 * b140 * 1e6), key: bm)
eq(rg2.map { $0.candidates.first?.symbol ?? "?" }, ["F♯7sus4", "G", "F♯m", "F♯7sus4", "G", "Em", "F♯"], "second ending changes are kept")

// Comping: Cmaj7 re-struck on eighths (staccato with gaps) under a single-note melody = one chord per bar.
var comp: [MidiNote] = []
let b120 = 0.5
for e in [0.0, 1.5, 2.0, 3.5] { for p in [48, 52, 55, 59] { comp.append(n(p, e * b120, e * b120 + 0.2)) } }
for (i, p) in [72, 74, 76, 79, 77, 76, 74, 72].enumerated() { comp.append(n(p, Double(i) * 0.25, Double(i) * 0.25 + 0.2)) }
for e in [4.0, 5.5, 6.0, 7.5] { for p in [53, 57, 60, 64] { comp.append(n(p, e * b120, e * b120 + 0.2)) } }
let cg = ChordGrouper().group(notes: comp, grid: BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0), durationUs: 4_000_000, key: cMajor)
eq(cg.map { $0.candidates.first?.symbol ?? "?" }, ["Cmaj7", "Fmaj7"], "comping rhythm + melody = one chord per bar")

// Bar line estimate: chords land every 4 beats starting on grid beat 2 (beat origin is a pickup).
var shifted: [MidiNote] = []
for (bar, ps) in [[48, 52, 55], [53, 57, 60], [55, 59, 62], [48, 52, 55]].enumerated() {
    for p in ps { shifted.append(n(p, (1 + Double(bar) * 4) * b120, (1 + Double(bar) * 4 + 4) * b120 - 0.02)) }
}
let sr = ChordGrouper().run(notes: shifted, grid: BeatGrid(bpm: 120, beatOriginUs: 0), durationUs: 9_000_000, key: cMajor)
eq(sr.barAnchorUs, 500_000, "bar line estimated at the first chord, not the first detected beat")
check(sr.barAnchorEstimated, "anchor marked as estimated")
eq(sr.groups.map { $0.candidates.first?.symbol ?? "?" }, ["C", "F", "G", "C"], "one chord per bar")

// A new voicing struck on a downbeat is a new chord, even when the basic chord is the same
// (Gmaj7 for a bar, then G B D E F♯ A next bar); re-striking the same voicing stays one chord.
var vc: [MidiNote] = []
func vput(_ q: Double, _ len: Double, _ ps: [Int]) { for p in ps { vc.append(n(p, q * b140, (q + len) * b140 - 0.01)) } }
vput(0, 2, [55, 59, 62, 66, 71]); vput(2.5, 1.5, [55, 59, 62, 66])     // Gmaj7, re-struck
vput(4, 3.5, [55, 59, 62, 64, 66, 69])                               // next bar: add E and A
let vg = ChordGrouper().group(notes: vc, grid: BeatGrid(bpm: 140, beatOriginUs: 0, barAnchorUs: 0), durationUs: Int64(8 * b140 * 1e6), key: bm)
eq(vg.count, 2, "new voicing on the downbeat splits; the re-strike in bar 1 doesn't")

// Membership: the legato tail of the previous chord (14 ms overlap) is not part of the next chord;
// a bass held through the chord is.
let tail = MidiNote(pitch: 56, startUs: 0, endUs: 1_014_000)
let held = MidiNote(pitch: 43, startUs: 0, endUs: 3_000_000)
let struckIn = MidiNote(pitch: 59, startUs: 1_000_000, endUs: 2_000_000)
let mem = ChordGrouper.members([tail, held, struckIn], start: 1_000_000, end: 3_000_000, beatUs: 428_571)
eq(Set(mem.map(\.id)), Set([held.id, struckIn.id]), "legato tails excluded, held bass included")

// Key estimate from chords: the user's clip circles F♯ with G as ♭II → F♯ minor, not A major.
func ev(_ id: String, _ sym: String, _ s: Double, _ e: Double) -> ChordEvent {
    ChordEvent(id: id, order: 0, startUs: Int64(s * 1e6), endUs: Int64(e * 1e6), noteIds: [], noteRoles: [:], texture: .block,
               excludedNoteIds: [], namingPitches: [], candidates: [], symbol: sym, namingSource: .user, manualOverride: true, degree: nil, bassPitch: nil)
}
let clip = [ev("1", "F♯7sus4", 0.74, 1.79), ev("2", "A", 1.79, 2.02), ev("3", "G♯", 2.02, 2.22), ev("4", "G", 2.22, 4.17),
            ev("5", "Gmaj9", 4.17, 5.67), ev("6", "F♯m7", 5.67, 7.6), ev("7", "F♯7sus4", 7.6, 8.68), ev("8", "A", 8.68, 8.9),
            ev("9", "G♯", 8.9, 9.1), ev("10", "G", 9.1, 11.02), ev("11", "Gmaj13", 11.02, 12.31), ev("12", "F♯", 12.52, 13.4)]
let kc = KeyEstimator.candidates(events: clip)
eq(kc.first.map { "\($0.key.tonic)\($0.key.mode)" }, "6minor", "F♯ minor from where phrases start and land")
let twoFiveOne = [ev("1", "Dm7", 0, 2), ev("2", "G7", 2, 4), ev("3", "Cmaj7", 4, 8)]
eq(KeyEstimator.candidates(events: twoFiveOne).first.map { "\($0.key.tonic)\($0.key.mode)" }, "0major", "ii-V-I in C")
eq(Degrees.numberPattern(["F", "G", "Em", "Am"], key: cMajor), "4-5-3-6", "4536 numbering")
eq(Degrees.numberPattern(["F♯m7", "G", "F♯"], key: KeySignature(tonic: 6, tonicName: "F♯", mode: .minor)), "6-♭7-6", "minor counted from relative major")

// Logic Chord ID labels → app chord symbols (the vocabulary writes the seventh in parentheses).
eq(["Fm(7)", "Csus4(7)", "G(7)/B", "Ab(maj7)", "Bdim(7)", "C", "Ebm"].map { LogicChordLabel.symbol($0) ?? "nil" },
   ["Fm7", "C7sus4", "G7/B", "A♭maj7", "Bdim7", "C", "E♭m"], "Logic labels converted")
check(LogicChordLabel.symbol("N") == nil, "no-chord label rejected")

// Two transcriptions: B runs 30 ms late overall; offset removed, same pitches matched, extras kept as single-sided.
func en(_ p: Int, _ s: Int64) -> EvidenceNote { EvidenceNote(pitch: p, startUs: s, endUs: s + 400_000, velocity: 80, instrument: "acoustic_piano") }
let ta = [en(48, 0), en(55, 0), en(60, 500_000), en(64, 1_000_000)]
let tb = [en(48, 30_000), en(55, 30_000), en(60, 530_000), en(67, 1_030_000)]
let al = TranscriptionAligner.align(ta, tb, labels: ("muscriptor", "mt3"))
eq(al.offsetUs, -30_000, "global offset estimated")
eq([al.matched, al.onlyA, al.onlyB], [3, 1, 1], "matched / single-sided counts")
eq(al.merged.filter { $0.support == "mt3" }.map(\.startUs), [1_000_000], "single-sided note shifted onto A's timing")

// Bar/beat positions with a pickup: bar line at 0.5 s, 120 BPM 4/4.
let pkg = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 500_000)
eq([BarEvidence.position(500_000, grid: pkg).bar, BarEvidence.position(2_500_000, grid: pkg).bar], [1, 2], "bars counted from the anchor")
eq(BarEvidence.position(1_750_000, grid: pkg).beat, 3.5, "off-beat half")
eq(BarEvidence.position(2_250_000, grid: pkg).bar, 1, "last half beat stays in its bar")
eq(BarEvidence.position(2_250_000, grid: pkg).beat, 4.5, "last half beat is 4.5")
eq(BarEvidence.usAt(bar: 2, beat: 3.5, grid: pkg), 3_750_000, "bar.beat back to time")
eq(BarEvidence.barCount(grid: pkg, durationUs: 8_400_000), 4, "partial last bar counted")

// Played voicing: Cm9 struck on the beat with a melody F and a passing A♭ later; only chord tones, as struck.
let cm9Bar: [PlayedVoicing.Note] = [(48, 0, 2), (55, 0, 2), (58, 0, 2), (62, 0, 2), (63, 0.02, 2),   // C G B♭ D E♭
                                    (77, 0.4, 0.3), (68, 1.0, 0.2), (72, 1.2, 0.3)]                  // F (melody), A♭ (passing), C later
eq(PlayedVoicing.pitches(symbol: "Cm9", notes: cm9Bar), [48, 55, 58, 62, 63], "melody/passing notes and later notes left out")
// Broken chord: tones arrive one by one, so the whole event is used.
eq(PlayedVoicing.pitches(symbol: "F", notes: [(53, 0, 0.3), (57, 0.7, 0.3), (60, 1.4, 0.3), (62, 1.6, 0.2)]), [53, 57, 60], "arpeggio gathered, D dropped")
check(PlayedVoicing.pitches(symbol: "G7", notes: [(67, 0, 1), (74, 0, 1)]) == nil, "too few chord tones → standard voicing")

// Naming a voicing built on the keyboard: every pitch class accounted for, root in the bass first.
do {
    let c = KeySignature(tonic: 0, tonicName: "C", mode: .major)
    eq(ChordNaming.names(pitches: [60, 64, 67], key: c).first, "C", "triad")
    eq(ChordNaming.names(pitches: [52, 60, 67], key: c).first, "C/E", "inversion")
    eq(ChordNaming.names(pitches: [48, 64, 70], key: c).first, "C7", "seventh without its fifth")
    eq(Array(ChordNaming.names(pitches: [48, 57, 64, 67], key: c).prefix(2)), ["C6", "Am7/C"], "same notes, both names, bass root first")
    eq(ChordNaming.names(pitches: [50, 60, 64, 67], key: c).first, "C/D", "triad over a foreign bass")
    eq(ChordNaming.names(pitches: [50, 55, 57, 60], key: c).first, "D7sus4", "sus")
    eq(ChordNaming.names(pitches: [53, 57, 60, 64, 67], key: c).first, "Fmaj9", "ninth")
    check(ChordNaming.names(pitches: [60, 61, 62], key: c).isEmpty, "a cluster has no name")
    // setVoicing writes the block, renames, and the keyboard shows it as written.
    let g = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0)
    let ev = ChordEvent(id: "a", order: 0, startUs: 0, endUs: 2_000_000, noteIds: [], noteRoles: [:], texture: .block, excludedNoteIds: [],
                        namingPitches: [], candidates: [], symbol: "C", namingSource: .agent, manualOverride: false, degree: nil, bassPitch: nil)
    var st = HarmonyEdit.State(harmony: HarmonyRevision(analysisId: UUID(), revision: 1, midiRevision: 1, timingRevision: 1, key: c,
                                                        events: [ev], params: [:], namerVersion: "t"), notes: [])
    let names = try HarmonyEdit.setVoicing(&st, id: "a", pitches: [48, 57, 64, 67], key: c)
    eq(names.first, "C6", "named from the notes")
    eq(st.harmony.events[0].symbol, "C6"); check(st.midiChanged, "voicing goes into the MIDI")
    eq(HeardVoicing.pitches(st.harmony.events[0], notes: st.notes, beatUs: g.beatUs), [48, 57, 64, 67], "shown as written")
    _ = try HarmonyEdit.setVoicing(&st, id: "a", pitches: [60, 61, 62], key: c)
    eq(st.harmony.events[0].symbol, "C6", "no name fits: the name stays")
    do { try HarmonyEdit.setVoicing(&st, id: "a", pitches: [60], key: c); check(false, "one note refused") } catch { check(true, "") }
}

// Reading spans (shared by the bars and play-along): a chord struck half a beat early and held
// through the beat reads (and sounds) on that beat; the chord before it runs up to there.
do {
    let g = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0)
    func ev(_ id: String, _ s: Int64, _ e: Int64) -> ChordEvent {
        ChordEvent(id: id, order: 0, startUs: s, endUs: e, noteIds: [], noteRoles: [:], texture: .block, excludedNoteIds: [],
                   namingPitches: [], candidates: [], symbol: "C", namingSource: .user, manualOverride: false, degree: nil, bassPitch: nil)
    }
    let r = BarEvidence.readingSpans([ev("b", 1_750_000, 4_000_000), ev("a", 0, 1_750_000)], grid: g)
    eq(r.map(\.ev.id), ["a", "b"], "time order")
    eq(r.map(\.s), [0, 2_000_000], "anticipation reads on the bar line")
    eq(r[0].e, 2_000_000, "previous chord rings up to it")
    check(r[1].pushed && !r[0].pushed, "pushed marked")
    eq(BarEvidence.readingSpans([ev("a", 0, 1_750_000), ev("b", 1_750_000, 4_000_000)], grid: g, foldPushes: false).map(\.s), [0, 1_750_000], "unfolded keeps stored times")
}

// All of My Love: Bm9 for an eighth, then Gmaj9 pushed half a beat early (read on beat 2, so Bm9
// reads as a quarter). Dragging Bm9's end to the eighth, or the anticipation back across the bar
// line, sets those times by hand: they are then read and played where they are.
do {
    let g = BeatGrid(bpm: 128, beatOriginUs: 0, barAnchorUs: 0)
    let q = g.beatUs
    func ev(_ id: String, _ s: Double, _ e: Double) -> ChordEvent {
        ChordEvent(id: id, order: 0, startUs: Int64(s * q), endUs: Int64(e * q), noteIds: [], noteRoles: [:], texture: .block, excludedNoteIds: [],
                   namingPitches: [], candidates: [], symbol: "C", namingSource: .agent, manualOverride: false, degree: nil, bassPitch: nil)
    }
    let h = HarmonyRevision(analysisId: UUID(), revision: 1, midiRevision: 1, timingRevision: 1, key: KeySignature(tonic: 11, tonicName: "B", mode: .minor),
                            events: [ev("bm9", 0, 0.5), ev("gmaj9", 0.5, 4), ev("bm9b", 4, 7.5), ev("bm", 7.5, 12)], params: [:], namerVersion: "t")
    var r = BarEvidence.readingSpans(h.events, grid: g)
    eq(r.map(\.s), [0, Int64(q), Int64(4 * q), Int64(8 * q)], "anticipations read on the beat")
    var st = HarmonyEdit.State(harmony: h, notes: [])
    try HarmonyEdit.resize(&st, id: "bm9", leftEdge: false, to: Int64(0.5 * q), grid: g)
    try HarmonyEdit.resize(&st, id: "bm", leftEdge: true, to: Int64(7.5 * q), grid: g)
    r = BarEvidence.readingSpans(st.harmony.events, grid: g)
    eq(r[0].e, Int64(0.5 * q), "Bm9 an eighth once its end is set by hand")
    eq(r[1].s, Int64(0.5 * q), "Gmaj9 then reads where it starts")
    eq(r[3].s, Int64(7.5 * q), "Bm reads across the bar line once pulled there")
    eq(r[2].e, Int64(7.5 * q), "the chord before runs up to it")
}

// Video import: the audio track is extracted (ALAC .m4a, readable as a source) and reused on a
// second import; a video without audio is refused clearly.
do {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mn-video-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let paths = AppPaths(root: tmp.appendingPathComponent("lib"))
    try paths.ensure()
    let tools = ToolSettings.defaults(projectRoot: FileManager.default.currentDirectoryPath, separatorBinary: "")
    let pipeline = Pipeline(store: try Store(url: paths.database), paths: paths, tools: tools)
    let video = tmp.appendingPathComponent("clip.mp4"), silent = tmp.appendingPathComponent("silent.mov")
    _ = try await WorkerProcess(tools.ffmpeg, ["-v", "error", "-y", "-f", "lavfi", "-i", "color=c=black:s=64x64:d=2", "-f", "lavfi",
                                              "-i", "sine=frequency=440:sample_rate=48000:duration=2", "-shortest", "-c:v", "libx264", "-c:a", "aac", video.path]).run()
    _ = try await WorkerProcess(tools.ffmpeg, ["-v", "error", "-y", "-f", "lavfi", "-i", "color=c=black:s=64x64:d=1", "-c:v", "libx264", silent.path]).run()
    check(Pipeline.isVideo(video) && Pipeline.isVideo(silent) && !Pipeline.isVideo(URL(fileURLWithPath: "/a.mp3")), "video recognised")
    let audio = try await pipeline.extractVideoAudio(video)
    let src = try Pipeline.inspectSource(url: audio)
    check(abs(src.durationSec - 2) < 0.15 && src.sampleRate == 48000, "extracted audio readable: \(src.durationSec) s @ \(src.sampleRate)")
    let again = try await pipeline.extractVideoAudio(video)
    eq(again, audio, "same video reuses its extracted audio")
    eq(try Pipeline.inspectSource(url: again).fingerprint, src.fingerprint, "one fingerprint per video")
    do { _ = try await pipeline.extractVideoAudio(silent); check(false, "video without audio refused") }
    catch let e as WorkerError { check(e.message.contains("没有音轨"), "no-audio message: \(e.message)") }
}

// Links: pasted text is reduced to the Instagram post's or YouTube video's canonical address;
// anything else is refused.
do {
    for (text, want) in [("https://www.instagram.com/reel/CDUMkliABpa/?igsh=abc&utm_source=x", "https://www.instagram.com/reel/CDUMkliABpa/"),
                         ("https://instagram.com/p/aye83DjauH", "https://www.instagram.com/p/aye83DjauH/"),
                         ("https://m.instagram.com/reels/Ab_c-1/", "https://www.instagram.com/reels/Ab_c-1/"),
                         ("https://www.instagram.com/someone/reel/Abc123/", "https://www.instagram.com/reel/Abc123/"),
                         ("https://instagr.am/p/Abc123/", "https://www.instagram.com/p/Abc123/"),
                         ("www.instagram.com/tv/Abc123/", "https://www.instagram.com/tv/Abc123/"),
                         ("  看这个 https://www.instagram.com/reel/Abc123/?igsh=x  太好听了", "https://www.instagram.com/reel/Abc123/"),
                         ("看这个https://www.instagram.com/reel/Abc123/，太好听了", "https://www.instagram.com/reel/Abc123/"),
                         ("https://www.instagram.com/share/reel/BAabc_1?igsh=x", "https://www.instagram.com/share/reel/BAabc_1/"),
                         ("https://www.instagram.com/share/BAabc_1", "https://www.instagram.com/share/BAabc_1/"),
                         ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ&t=42s", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
                         ("https://youtu.be/dQw4w9WgXcQ?si=abc", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
                         ("https://m.youtube.com/watch?feature=share&v=dQw4w9WgXcQ", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
                         ("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RDAMVM", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
                         ("https://www.youtube.com/shorts/a-B_c1234567", "https://www.youtube.com/watch?v=a-B_c123456"),
                         ("https://youtube.com/shorts/aB_c-123456?feature=share", "https://www.youtube.com/watch?v=aB_c-123456"),
                         ("https://www.youtube.com/live/aB_c-123456", "https://www.youtube.com/watch?v=aB_c-123456"),
                         ("分享一首歌 youtu.be/dQw4w9WgXcQ 超好听", "https://www.youtube.com/watch?v=dQw4w9WgXcQ")] {
        eq(Pipeline.mediaLink(in: text)?.url.absoluteString, text.contains("a-B_c1234567") ? nil : want, "link: \(text)")
    }
    eq(Pipeline.mediaLink(in: "https://youtu.be/dQw4w9WgXcQ")?.site, .youtube, "youtube link site")
    eq(Pipeline.mediaLink(in: "https://www.instagram.com/p/Abc123/")?.site, .instagram, "instagram link site")
    for text in ["", "不是链接", "https://www.instagram.com/someone/", "https://www.instagram.com/stories/someone/123/",
                 "https://www.instagram.com/reels/audio/123/", "https://www.instagram.com.evil.example/reel/Abc123/",
                 "https://evil.example/instagram.com/reel/Abc123/", "file:///www.instagram.com/reel/Abc123/",
                 "https://www.youtube.com/playlist?list=PL123", "https://www.youtube.com/@someone", "https://www.youtube.com/watch?v=short",
                 "https://www.youtube.com/watch?v=dQw4w9WgXcQ%22x", "https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ",
                 "https://evil.example/youtu.be/dQw4w9WgXcQ"] {
        check(Pipeline.mediaLink(in: text) == nil, "not a supported link: \(text)")
    }
    eq(Pipeline.instagramTitle(caption: "#piano @me\n\n雨天的 neo soul 和弦 #chords\nmore", owner: "x"), "雨天的 neo soul 和弦", "title from the caption's first real line")
    eq(Pipeline.instagramTitle(caption: "#only #tags", owner: "Ja\u{0308}ger"), "J\u{00E4}ger 的 Instagram 视频", "title falls back to the owner")
    eq(Pipeline.instagramTitle(caption: nil, owner: ""), "Instagram 视频", "title without anything to go on")
    eq(Pipeline.instagramTitle(caption: String(repeating: "和", count: 50), owner: "x").count, 41, "long captions are cut")

    for (title, uploader, track, artist, want) in [
        ("Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)", "Rick Astley", nil, nil, ("Never Gonna Give You Up", "Rick Astley")),
        ("米津玄師 MV「Lemon」", "米津玄師", nil, nil, ("米津玄師 MV「Lemon」", "米津玄師")),
        ("周杰伦 Jay Chou【晴天 Sunny Day】Official MV", "杰威尔音乐", nil, nil, ("周杰伦 Jay Chou【晴天 Sunny Day】Official MV", "杰威尔音乐")),
        ("Lemon (Live) [Lyric Video]", "x", nil, nil, ("Lemon (Live)", "x")),
        ("Song – Name (feat. B) [MV]", "x", nil, nil, ("Name (feat. B)", "Song")),
        ("anything", "Cory Wong - Topic", "Dean Town", "Vulfpeck", ("Dean Town", "Vulfpeck")),
        ("anything", "Cory Wong - Topic", "Assassin", nil, ("Assassin", "Cory Wong")),
        ("(Official Video)", "x", nil, nil, ("(Official Video)", "x"))] as [(String, String, String?, String?, (String, String))] {
        let got = Pipeline.youtubeNames(title: title, uploader: uploader, track: track, artist: artist)
        check(got.title == want.0 && got.artist == want.1, "youtube names: \(title) → \(got)")
    }

    let igLogin = "ERROR: [Instagram] X: Instagram sent an empty media response. Check if this post is accessible in your browser without being logged-in. If it is not, then use --cookies-from-browser or --cookies for the authentication."
    let ytBot = "ERROR: [youtube] dQw4w9WgXcQ: Sign in to confirm you’re not a bot. Use --cookies-from-browser or --cookies for the authentication."
    for (stderr, site, browser, code) in [(igLogin, .instagram, nil, "LINK_LOGIN"), (igLogin, .instagram, "chrome", "LINK_LOGIN"),
                                          ("ERROR: could not find chrome cookies database in \"/x\"", .instagram, "chrome", "LINK_COOKIES"),
                                          ("PermissionError: [Errno 1] Operation not permitted: '/x/Cookies.binarycookies'", .youtube, "safari", "LINK_COOKIES"),
                                          ("ERROR: [Instagram] X: There is no video in this post", .instagram, nil, "LINK_NO_VIDEO"),
                                          ("ERROR: [Instagram] X: Unable to download webpage: The read operation timed out", .instagram, nil, "LINK_NETWORK"),
                                          (ytBot, .youtube, nil, "LINK_LOGIN"),
                                          ("ERROR: [youtube] X: Sign in to confirm your age. This video may be inappropriate for some users.", .youtube, nil, "LINK_LOGIN"),
                                          ("ERROR: [youtube] X: Private video. Sign in if you've been granted access to this video", .youtube, nil, "LINK_LOGIN"),
                                          ("ERROR: [youtube] BaW_jenozKc: This video is unavailable", .youtube, nil, "LINK_UNAVAILABLE"),
                                          ("ERROR: [youtube] X: Video unavailable. This video has been removed by the uploader", .youtube, nil, "LINK_UNAVAILABLE"),
                                          ("ERROR: [youtube] X: This live event will begin in 3 hours.", .youtube, nil, "LINK_UPCOMING"),
                                          ("ERROR: [youtube] X: Join this channel to get access to members-only content like this video", .youtube, nil, "LINK_MEMBERS"),
                                          ("ERROR: unable to download video data: HTTP Error 403: Forbidden", .youtube, nil, "LINK_DOWNLOAD")] as [(String, LinkSite, String?, String)] {
        eq(Pipeline.linkFailure(stderr: stderr, site: site, browser: browser).code, code, "failure class: \(stderr.prefix(60))")
    }
    check(Pipeline.linkFailure(stderr: igLogin, site: .instagram, browser: nil).message.contains("设置"), "anonymous login failure points to settings")
    check(Pipeline.linkFailure(stderr: ytBot, site: .youtube, browser: nil).message.contains("YouTube"), "youtube login failure names youtube")
    check(Pipeline.linkFailure(stderr: "ERROR: unable to download video data: HTTP Error 403: Forbidden", site: .youtube, browser: nil).message.contains("brew upgrade yt-dlp"), "unknown failure suggests updating yt-dlp")
}

// Link download against a stand-in yt-dlp: arguments, audio extraction, names, cover, cleanup, failure.
do {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mn-link-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let paths = AppPaths(root: tmp.appendingPathComponent("lib"))
    try paths.ensure()
    var tools = ToolSettings.defaults(projectRoot: FileManager.default.currentDirectoryPath, separatorBinary: "")
    let argsLog = tmp.appendingPathComponent("args.txt"), fake = tmp.appendingPathComponent("yt-dlp")
    // Names the file after the -o template's site prefix, as yt-dlp would.
    let script = """
    #!/bin/sh
    printf '%s\\n' "$@" > '\(argsLog.path)'
    while [ $# -gt 0 ]; do [ "$1" = "-P" ] && dir="$2"; [ "$1" = "-o" ] && site="${2%%-*}"; shift; done
    '\(tools.ffmpeg)' -v error -y -f lavfi -i sine=frequency=440:sample_rate=48000:duration=2 -c:a aac "$dir/$site-Abc123.m4a"
    printf 'cover' > "$dir/$site-Abc123.jpg"
    printf '{"id":"Abc123","title":"Someone - 雨天 (Official Audio)","uploader":"Someone","channel":"someone","description":"雨天 #chords","filepath":"%s"}\\n' "$dir/$site-Abc123.m4a"
    """
    try script.write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    func args() throws -> [String] { try String(contentsOf: argsLog, encoding: .utf8).split(separator: "\n").map(String.init) }
    func pair(_ a: [String], _ k: String, _ v: String) -> Bool { zip(a, a.dropFirst()).contains { $0 == k && $1 == v } }
    tools.ytDlp = fake.path
    tools.deno = "/bin/sh" // any executable stands in for deno
    let ig = Pipeline.mediaLink(in: "https://www.instagram.com/reel/Abc123/")!, yt = Pipeline.mediaLink(in: "https://youtu.be/dQw4w9WgXcQ")!
    let pipeline = Pipeline(store: try Store(url: paths.database), paths: paths, tools: tools)
    let media = try await pipeline.downloadLink(ig)
    eq(media.title, "雨天", "instagram title")
    eq(media.artist, "Someone", "instagram artist")
    eq(media.mediaId, "Abc123", "downloaded id")
    eq(media.artwork, Data("cover".utf8), "downloaded cover")
    check(media.audio.path.hasPrefix(paths.videoAudio.path) && media.audio.lastPathComponent.hasPrefix("instagram-Abc123-"), "audio kept in the library: \(media.audio.path)")
    let src = try Pipeline.inspectSource(url: media.audio)
    check(abs(src.durationSec - 2) < 0.15 && src.sampleRate == 48000, "downloaded audio readable: \(src.durationSec) s")
    let igArgs = try args()
    eq(Array(igArgs.suffix(2)), ["--", ig.url.absoluteString], "the link can't be read as an option")
    check(!igArgs.contains("--cookies-from-browser"), "anonymous unless a browser is chosen")
    check(!igArgs.contains("--js-runtimes"), "instagram needs no javascript runtime")
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("musicnote-link-") }
    check(leftovers.isEmpty, "download folder removed: \(leftovers)")

    let video = try await pipeline.downloadLink(yt)
    check(video.title == "雨天" && video.artist == "Someone", "youtube names: \(video.title) / \(video.artist)")
    check(video.audio.lastPathComponent.hasPrefix("youtube-Abc123-"), "youtube audio named by site: \(video.audio.lastPathComponent)")
    let ytArgs = try args()
    check(pair(ytArgs, "--js-runtimes", "deno:/bin/sh"), "youtube runs with deno")
    eq(Array(ytArgs.suffix(2)), ["--", "https://www.youtube.com/watch?v=dQw4w9WgXcQ"], "youtube canonical link passed")

    tools.ytDlpCookiesBrowser = "chrome"
    _ = try await Pipeline(store: try Store(url: paths.database), paths: paths, tools: tools).downloadLink(yt)
    let cookieArgs = try args()
    check(pair(cookieArgs, "--cookies-from-browser", "chrome"), "chosen browser passed on")

    var noDeno = tools; noDeno.deno = tmp.appendingPathComponent("nope").path
    do { _ = try await Pipeline(store: try Store(url: paths.database), paths: paths, tools: noDeno).downloadLink(yt); check(false, "youtube without deno refused") }
    catch let e as WorkerError { eq(e.code, "DENO_MISSING", "missing deno explained") }
    _ = try await Pipeline(store: try Store(url: paths.database), paths: paths, tools: noDeno).downloadLink(ig)

    try "#!/bin/sh\necho 'ERROR: [Instagram] Abc123: There is no video in this post' >&2\nexit 1\n".write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    do { _ = try await pipeline.downloadLink(ig); check(false, "failed download refused") }
    catch let e as WorkerError { eq(e.code, "LINK_NO_VIDEO", "failed download explained") }

    tools.ytDlp = tmp.appendingPathComponent("nope").path
    do { _ = try await Pipeline(store: try Store(url: paths.database), paths: paths, tools: tools).downloadLink(ig); check(false, "missing yt-dlp refused") }
    catch let e as WorkerError { eq(e.code, "YTDLP_MISSING", "missing yt-dlp explained") }

    // Settings saved before this feature still decode, and old sources have no link.
    let old = try JSONEncoder().encode(ToolSettings.defaults(projectRoot: "/x", separatorBinary: "/y"))
    var dict = try JSONSerialization.jsonObject(with: old) as! [String: Any]
    for k in ["ytDlpPath", "ytDlpCookiesBrowser", "denoPath"] { dict.removeValue(forKey: k) }
    let decoded = try JSONDecoder().decode(ToolSettings.self, from: JSONSerialization.data(withJSONObject: dict))
    eq(decoded.ytDlp, "/opt/homebrew/bin/yt-dlp", "old settings get the default yt-dlp")
    eq(decoded.deno, "/opt/homebrew/bin/deno", "old settings get the default deno")
    check(decoded.ytDlpCookiesBrowser == nil, "old settings stay anonymous")
}

// MCP bridge: initialize, list and call go through workers/mcp_bridge.py to the app-side socket;
// a wrong token is refused.
do {
    let sock = AgentToolSocket(tools: [["name": "echo", "description": "d", "inputSchema": ["type": "object"]]]) { name, args in
        ("\(name):\(args["x"] as? Int ?? -1)", true)
    }
    try sock.start()
    let reqs = [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
                #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
                #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
                #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"x":7}}}"#]
    func bridge(token: String) async -> [[String: Any]] {
        let w = WorkerProcess("/usr/bin/python3", ["-I", FileManager.default.currentDirectoryPath + "/workers/mcp_bridge.py"])
        w.environment = ["MUSICNOTE_MCP_SOCKET": sock.path, "MUSICNOTE_MCP_TOKEN": token]
        w.stdinData = Data((reqs.joined(separator: "\n") + "\n").utf8)
        nonisolated(unsafe) var out: [[String: Any]] = []
        _ = try? await w.run { if let m = decodeJSONLine($0) { out.append(m) } }
        return out
    }
    let ok = await bridge(token: sock.token)
    eq(ok.compactMap { $0["id"] as? Int }, [1, 2, 3], "bridge answers requests, skips notifications")
    let listed = ((ok.first { $0["id"] as? Int == 2 }?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
    eq(listed ?? [], ["echo"], "tools listed from the app")
    let called = (ok.first { $0["id"] as? Int == 3 }?["result"] as? [String: Any])
    eq(((called?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "", "echo:7", "call forwarded with arguments")
    let bad = await bridge(token: "wrong")
    let badCall = bad.first { $0["id"] as? Int == 3 }?["result"] as? [String: Any]
    check(bad.first { $0["id"] as? Int == 2 }.flatMap { (($0["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty } ?? true, "wrong token gets no tools")
    check(badCall?["isError"] as? Bool == true, "wrong token cannot call tools")
    sock.stop()
} catch { check(false, "socket: \(error)") }

// Adopting a model result: the proposal waits in the run; adopting copies it to a new current
// revision; a later program regroup un-adopts it without losing it; older runs (saved straight
// into the harmony list) still resolve.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mn-adopt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let st = try Store(url: dir.appendingPathComponent("t.sqlite"))
    let src = SourceRef(fileName: "a.wav", pathHint: "/a.wav", bookmark: nil, bytes: 1, durationSec: 10, sampleRate: 44100, frames: 441000, fingerprint: "x")
    var it = AnalysisItem(songId: UUID(), title: "t", source: src, trimStartUs: 0, trimEndUs: 8_000_000)
    it.harmonyRevision = 1
    try st.save(it)
    func hrev(_ n: Int, _ algo: String) -> HarmonyRevision {
        HarmonyRevision(analysisId: it.id, revision: n, midiRevision: 1, timingRevision: it.timingRevision, key: cMajor,
                        events: [ev("a", "C", 0, 2)], params: ["algorithm": algo], namerVersion: "t")
    }
    try st.save(hrev(1, "meter"))
    var run = AutoRun(analysisId: it.id, trimRevision: it.trimRevision, provider: "codex", model: "m", maxToolCalls: 1, maxSeconds: 1)
    var prop = hrev(0, "agent"); prop.events = [ev("chord-01", "Dm7", 0, 1), ev("chord-02", "G7", 1, 2)]
    prop.auto = AutoHarmony(runId: run.id, summary: "s", chordInfo: [:], toConfirm: [], key: nil, sources: [])
    run.proposal = prop
    try st.save(run)
    let cur0 = st.all(HarmonyRevision.self, owner: it.id).max { $0.revision < $1.revision }
    check(!AutoAdoption.isAdopted(run, current: cur0), "submitted result is not current until adopted")
    let adopted = try AutoAdoption.adopt(run, store: st)
    eq(adopted.revision, 2, "adopted as the next revision")
    eq(st.fetch(AnalysisItem.self, id: it.id)?.harmonyRevision, 2, "item points at the adopted revision")
    eq(adopted.events.compactMap(\.symbol), ["Dm7", "G7"], "chords copied as submitted")
    check(AutoAdoption.isAdopted(run, current: adopted), "adopted")
    try st.save(hrev(3, "meter"))
    let cur3 = st.all(HarmonyRevision.self, owner: it.id).max { $0.revision < $1.revision }
    check(!AutoAdoption.isAdopted(run, current: cur3) && run.result(in: st) != nil, "regroup un-adopts but the result stays")
    var legacy = AutoRun(analysisId: it.id, trimRevision: it.trimRevision, provider: "codex", model: "m", maxToolCalls: 1, maxSeconds: 1)
    var old = hrev(4, "agent"); old.auto = AutoHarmony(runId: legacy.id, summary: "", chordInfo: [:], toConfirm: [], key: nil, sources: [])
    try st.save(old); legacy.harmonyRevision = 4
    eq(legacy.result(in: st)?.revision, 4, "older runs resolve to the revision they saved")
} catch { check(false, "adoption: \(error)") }

// Store: reading inside a transaction must not deadlock (deleting a song used to crash);
// deleteOwned removes every kind owned by the item and nothing else.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mn-store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let st = try Store(url: dir.appendingPathComponent("t.sqlite"))
    let src = SourceRef(fileName: "a.wav", pathHint: "/a.wav", bookmark: nil, bytes: 1, durationSec: 10, sampleRate: 44100, frames: 441000, fingerprint: "x")
    let a = AnalysisItem(songId: UUID(), title: "a", source: src, trimStartUs: 0, trimEndUs: 1)
    let b = AnalysisItem(songId: UUID(), title: "b", source: src, trimStartUs: 0, trimEndUs: 1)
    try st.save(a); try st.save(b)
    for it in [a, b] {
        try st.save(HarmonyRevision(analysisId: it.id, revision: 1, midiRevision: 1, timingRevision: 0, key: cMajor, events: [], params: [:], namerVersion: "t"))
        try st.save(AutoRun(analysisId: it.id, trimRevision: 0, provider: "codex", model: "m", maxToolCalls: 1, maxSeconds: 1))
    }
    try st.transaction { tx in
        _ = st.all(HarmonyRevision.self, owner: a.id) // re-entrant read
        try tx.deleteOwned(by: a.id)
        try tx.delete(AnalysisItem.self, id: a.id)
    }
    check(st.all(HarmonyRevision.self, owner: a.id).isEmpty && st.all(AutoRun.self, owner: a.id).isEmpty && st.fetch(AnalysisItem.self, id: a.id) == nil, "item and everything it owns deleted")
    check(st.all(HarmonyRevision.self, owner: b.id).count == 1 && st.all(AutoRun.self, owner: b.id).count == 1, "other items untouched")
} catch { check(false, "store: \(error)") }

// Key profiles: a C-major scale weighting fits C major best; the same notes centred on A fit A minor.
let cMajScale: [Double] = [1, 0, 0.6, 0, 0.8, 0.6, 0, 0.9, 0, 0.6, 0, 0.5]
eq(KeyProfile.fits(cMajScale).first.map { "\($0.tonic)\($0.minor)" }, "0false", "C major profile")
let aMin: [Double] = [0.6, 0, 0.5, 0, 0.8, 0.5, 0, 0.5, 0, 1, 0, 0.6]
eq(KeyProfile.fits(aMin).first.map { "\($0.tonic)\($0.minor)" }, "9true", "A minor profile")

// Song grid: bar lines from detected beats, half-time reading, shifting, snapping, calibration.
do {
    let tk = (0..<64).map { 0.5 + Double($0) * 0.25 }   // detected at 240 BPM-ish spacing (0.25 s)
    var sg = SongGrid(ticks: tk, detectedBpm: 240, halfTime: false, beatsPerBar: 4, phase: 1, halfTimePhase: 3, margin: 1, fingerprint: "f")
    eq(sg.downbeats(from: 0, to: 3).map { ($0 * 100).rounded() / 100 }, [0.75, 1.75, 2.75], "bar lines every 4 beats from the phase")
    eq(sg.downbeats(from: -0.6, to: 0.5).map { ($0 * 100).rounded() / 100 }, [-0.25], "extrapolated before the first beat")
    eq(sg.snap(1.6, toBars: true), 1.75, "snap to nearest bar line")
    eq(sg.snap(1.6, toBars: false), 1.5, "snap to nearest beat")
    sg.shift(beats: 1); eq(sg.downbeats(from: 0.1, to: 2).first, 1.0, "shift by one beat")
    sg.setHalfTime(true); eq(sg.bpm, 120, "half-time BPM")
    eq(sg.downbeats(from: 0, to: 4).map { ($0 * 100).rounded() / 100 }, [1.25, 3.25], "half-time bars span 8 detected beats")
    var cal = SongGrid(ticks: tk, detectedBpm: 240, halfTime: false, beatsPerBar: 4, phase: 0, halfTimePhase: nil, margin: 0, fingerprint: "f")
    cal.calibrate(confirmedBpm: 120, beatsPerBar: 4, barLineAt: 2.26)
    check(cal.halfTime && abs(cal.snap(2.26, toBars: true) - 2.25) < 0.001, "calibrated to a confirmed half-time bar line")
    eq(cal.barAnchor(clipStart: 2.25, clipEnd: 10), 0, "clip starting on a bar line has its anchor at 0")
}

// Bar-line check: chords that change every bar on the current beat 3 (with some pushed half a
// beat early) mean the bar line is two beats off; a correct grid gets no suggestion.
do {
    let g = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0) // beat 0.5 s, bar 2 s
    func lg(_ starts: [Double]) -> [LogicChordEvent] {
        starts.enumerated().map { n, s in LogicChordEvent(label: ["A", "B", "C#m", "G#m"][n % 4], symbol: ["A", "B", "C♯m", "G♯m"][n % 4],
                                                          startUs: Int64(s * 1e6), endUs: Int64(((n + 1 < starts.count ? starts[n + 1] : s + 2)) * 1e6)) }
    }
    let off = lg([0, 1.0, 3.0, 5.0, 7.0, 8.75, 11.0, 12.75, 15.0])          // beat 3, some 3.5 pushes
    let r = BarLineCheck.check(grid: g, durationUs: 16_000_000, logic: off, notes: [])
    eq(r.suggestion, 2, "bar lines two beats off")
    let ok = lg([0, 2, 4, 6, 7.75, 10, 12, 14])
    check(BarLineCheck.check(grid: g, durationUs: 16_000_000, logic: ok, notes: []).suggestion == nil, "correct grid left alone")
    var steady = SongGrid(ticks: (0..<40).map { Double($0) * 0.5 }, detectedBpm: 120, halfTime: false, beatsPerBar: 4, phase: 0, halfTimePhase: nil, margin: 1, fingerprint: "")
    check(steady.steady(from: 2, to: 12), "steady beats")
    steady.ticks = (0..<40).map { Double($0) * 0.375 }
    check(!steady.steady(from: 2, to: 12), "beats locked to dotted eighths are not steady")
}

// Anticipations: struck an eighth before the bar and held into it → read on the bar line; a short
// passing chord on the off-beat stays where it is.
do {
    let g = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0)
    let pushed = BarEvidence.readingStart(1_750_000, endUs: 4_000_000, grid: g)
    check(pushed.pushed && pushed.us == 2_000_000, "pushed chord read on the bar line")
    check(!BarEvidence.readingStart(1_750_000, endUs: 2_250_000, grid: g).pushed, "short off-beat passing chord stays")
    check(!BarEvidence.readingStart(2_000_000, endUs: 4_000_000, grid: g).pushed, "on-beat chord unchanged")
}

// Lead-in: a chord struck 0.24 s before the selection and held is kept from 0; notes that end in
// the lead-in or start after the selection are dropped.
do {
    let lead: Int64 = 1_890_000
    let ns = [MidiNote(pitch: 57, startUs: 1_650_000, endUs: 3_500_000), MidiNote(pitch: 60, startUs: 200_000, endUs: 1_000_000),
              MidiNote(pitch: 64, startUs: 2_000_000, endUs: 2_400_000), MidiNote(pitch: 67, startUs: 20_000_000, endUs: 21_000_000)]
    let t = Pipeline.trimLeadIn(ns, leadInUs: lead, durationUs: 16_000_000, start: \.startUs, end: \.endUs)
    eq(t.map(\.pitch), [57, 64], "held-in chord kept, lead-in-only and out-of-range notes dropped")
    eq(t.first?.startUs, 0, "held-in note starts at the selection start")
    eq(t.last?.startUs, 110_000, "later notes shifted back by the lead-in")
}

// Hand edits: rename writes the standard voicing over the chord's notes; delete merges into the
// previous chord; insert splits on an eighth; moving a start snaps and keeps chords contiguous.
do {
    let g = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 0) // eighth = 250 ms
    let ns = [MidiNote(pitch: 48, startUs: 0, endUs: 2_000_000), MidiNote(pitch: 64, startUs: 0, endUs: 2_000_000),
              MidiNote(pitch: 53, startUs: 2_000_000, endUs: 4_000_000)]
    func ce(_ id: String, _ sym: String, _ s: Int64, _ e: Int64, _ ids: [UUID]) -> ChordEvent {
        ChordEvent(id: id, order: 0, startUs: s, endUs: e, noteIds: ids, noteRoles: [:], texture: .block, excludedNoteIds: [],
                   namingPitches: [], candidates: [], symbol: sym, namingSource: .agent, manualOverride: false, degree: nil, bassPitch: nil)
    }
    let h = HarmonyRevision(analysisId: UUID(), revision: 1, midiRevision: 1, timingRevision: 0, key: cMajor,
                            events: [ce("a", "C", 0, 2_000_000, [ns[0].id, ns[1].id]), ce("b", "F", 2_000_000, 4_000_000, [ns[2].id])],
                            params: [:], namerVersion: "t")
    var st = HarmonyEdit.State(harmony: h, notes: ns)
    try HarmonyEdit.rename(&st, id: "a", symbol: "Am7", key: cMajor, writeVoicing: true)
    let a = st.harmony.events[0]
    eq(a.symbol, "Am7", "renamed"); check(a.manualOverride, "marked as a hand edit")
    eq(Set(st.notes.filter { a.noteIds.contains($0.id) }.map { $0.pitch % 12 }), [9, 0, 4, 7], "standard voicing written for Am7")
    check(!st.notes.contains { $0.pitch == 64 && $0.transcribedIndex == nil && !$0.edited }, "old notes of the chord replaced")
    check(st.midiChanged, "MIDI marked changed")
    let newId = try HarmonyEdit.insert(&st, atUs: 1_090_000, symbol: "G7", key: cMajor, grid: g, writeVoicing: false)
    eq(st.harmony.events.map(\.symbol), ["Am7", "G7", "F"], "inserted in the middle")
    eq(st.harmony.events.first { $0.id == newId }?.startUs, 1_000_000, "insert snapped to the eighth")
    try HarmonyEdit.moveStart(&st, id: "b", toUs: 2_400_000, grid: g)
    eq(st.harmony.events[1].endUs, 2_500_000, "previous chord ends where the moved one starts (snapped)")
    try HarmonyEdit.delete(&st, id: newId, grid: g)
    eq(st.harmony.events.map(\.symbol), ["Am7", "F"], "deleted")
    eq(st.harmony.events[0].endUs, 1_000_000, "deleting leaves the time empty")
    // Moving onto others: the covered part is given up; a chord landed inside is split around it.
    var mv = HarmonyEdit.State(harmony: h, notes: ns)   // C 0–2 s, F 2–4 s
    try HarmonyEdit.move(&mv, id: "a", toStart: 2_480_000, grid: g)
    eq(mv.harmony.events.map { "\($0.symbol ?? "")@\($0.startUs / 1000)-\($0.endUs / 1000)" }, ["F@2000-2500", "C@2500-4500"], "move takes the overlapped time (snapped)")
    var cover = HarmonyEdit.State(harmony: h, notes: ns)
    try HarmonyEdit.place(&cover, id: "a", start: 0, end: 4_000_000, grid: g)
    eq(cover.harmony.events.map(\.symbol), ["C"], "a fully covered chord disappears")
    var inside = HarmonyEdit.State(harmony: h, notes: ns)
    let added = try HarmonyEdit.add(&inside, start: 2_500_000, end: 3_000_000, symbol: "G", key: cMajor, grid: g, writeVoicing: false)
    eq(inside.harmony.events.map(\.symbol), ["C", "F", "G", "F"], "added inside a chord splits it around")
    _ = added
    // Edges: only the chord under the pointer changes; a neighbour gives up time but keeps an eighth.
    var rz = HarmonyEdit.State(harmony: h, notes: ns)
    try HarmonyEdit.resize(&rz, id: "a", leftEdge: false, to: 1_500_000, grid: g)
    eq(rz.harmony.events.map { "\($0.startUs / 1000)-\($0.endUs / 1000)" }, ["0-1500", "2000-4000"], "shrinking leaves a gap; the neighbour stays")
    try HarmonyEdit.resize(&rz, id: "a", leftEdge: false, to: 2_750_000, grid: g)
    eq(rz.harmony.events.map { "\($0.symbol ?? "")@\($0.startUs / 1000)" }, ["C@0", "F@2750"], "stretching over the next bar takes its time")
    try HarmonyEdit.resize(&rz, id: "a", leftEdge: false, to: 6_000_000, grid: g)
    eq(rz.harmony.events.map { "\($0.symbol ?? "")@\($0.startUs / 1000)-\($0.endUs / 1000)" }, ["C@0-3750", "F@3750-4000"], "the neighbour keeps an eighth")
    check((try? HarmonyEdit.rename(&st, id: "a", symbol: "Hello", key: cMajor, writeVoicing: true)) == nil, "bad chord name refused")
} catch { check(false, "harmony edit: \(error)") }

// Typed chord names are case-insensitive and come out in the app's spelling.
eq(["am7", "f#m7/c#", "ebmaj7", "CMAJ7", "g7/b", "bb", "Bbm9", "cm7", "C7(b9)"].map { ChordSymbol.normalizeInput($0) ?? "nil" },
   ["Am7", "F♯m7/C♯", "E♭maj7", "Cmaj7", "G7/B", "B♭", "B♭m9", "Cm7", "C7(b9)"], "chord input normalised")
check(ChordSymbol.normalizeInput("hello") == nil && ChordSymbol.normalizeInput("") == nil, "non-chords rejected")

// 灵感进行: drops land on eighths and take the time they cover; a whole bar lands on a bar line;
// transposition goes the short way and respells; smart octave keeps the voicing in range.
do {
    var ip = InspirationProgression(bars: 4, bpm: 90)
    InspirationEdit.drop(&ip, [InspirationChord(symbol: "Cmaj7", startQ: 0, lengthQ: 4, pitches: [48, 52, 55, 59])], at: 0.2)
    eq(ip.chords.map(\.startQ), [0], "drop snapped to the eighth")
    InspirationEdit.drop(&ip, [InspirationChord(symbol: "Am7", startQ: 0, lengthQ: 2, pitches: [45, 52, 55, 60])], at: 2)
    eq(ip.chords.map { "\($0.symbol)@\($0.startQ)+\($0.lengthQ)" }, ["Cmaj7@0.0+2.0", "Am7@2.0+2.0"], "overlapped time given up")
    let bar = [InspirationChord(symbol: "Dm7", startQ: 0, lengthQ: 2, pitches: [50, 53, 57, 60]), InspirationChord(symbol: "G7", startQ: 2, lengthQ: 2, pitches: [43, 53, 59, 62])]
    InspirationEdit.drop(&ip, bar, at: InspirationEdit.snapBar(5.3))
    eq(ip.chords.map(\.symbol), ["Cmaj7", "Am7", "Dm7", "G7"], "a whole bar lands on the bar line")
    eq(ip.chords.first { $0.symbol == "Dm7" }?.startQ, 4, "bar 2 starts at 4 Q")
    InspirationEdit.drop(&ip, [InspirationChord(symbol: "F", startQ: 0, lengthQ: 8, pitches: [41, 53, 57, 60])], at: 14)
    eq(ip.chords.last?.endQ, 16, "clipped to the progression's end")
    let gMaj = KeySignature(tonic: 7, tonicName: "G", mode: .major)
    eq(InspirationTranspose.semitones(from: cMajor, to: gMaj, smart: true), -5, "smart transposition takes the short way")
    eq(InspirationTranspose.semitones(from: cMajor, to: gMaj, smart: false), 7, "plain transposition goes up")
    ip.targetKey = gMaj
    check(InspirationTranspose.detectedKey(ip) != nil && abs(InspirationTranspose.semitones(ip)) <= 6, "detected key and target give a short shift")
    let low = InspirationChord(symbol: "C", startQ: 0, lengthQ: 4, pitches: [36, 40, 43])
    eq(InspirationTranspose.pitches(low, by: -5, smart: true), [43, 47, 50], "smart octave keeps the bass at or above C2")
    eq(InspirationTranspose.symbol(InspirationChord(symbol: "B♭maj7", startQ: 0, lengthQ: 4, pitches: []), by: 1, key: KeySignature(tonic: 11, tonicName: "B", mode: .major)), "Bmaj7", "respelled in the target key")
    let payload = ChordDragPayload(chords: bar, wholeBar: true, bpm: 120)
    eq(ChordDragPayload.decode(payload.encoded)?.chords.map(\.symbol), ["Dm7", "G7"], "drag payload round trip")
    let single = ChordDragPayload(chords: [InspirationChord(symbol: "Cmaj9", startQ: 0, lengthQ: 3.5, pitches: [48])], wholeBar: false, bpm: nil)
    eq(single.placed.map(\.lengthQ), [1], "a single chord lands as a quarter note")
    eq(payload.placed.map(\.lengthQ), [2, 2], "a whole bar keeps its lengths")
}

// # 灵感进行 in chat: the teacher gets the progression as it plays (transposed names, degrees, voicings).
do {
    var ip = InspirationProgression(bars: 4, bpm: 88)
    ip.title = "ii-V-I"
    ip.chords = [InspirationChord(symbol: "Dm7", startQ: 0, lengthQ: 4, pitches: [50, 53, 57, 60]),
                 InspirationChord(symbol: "G7", startQ: 4, lengthQ: 4, pitches: [43, 53, 59, 62]),
                 InspirationChord(symbol: "Cmaj7", startQ: 8, lengthQ: 8, pitches: [48, 52, 55, 59], sourceLabel: "U&I 第 3 小节")]
    ip.targetKey = KeySignature(tonic: 2, tonicName: "D", mode: .major)
    let o = InspirationSnapshot.object(ip)
    let cs = o["chords"] as? [[String: Any]] ?? []
    eq(cs.compactMap { $0["symbol"] as? String }, ["Em7", "A7", "Dmaj7"], "chat sees names in the play key")
    eq(cs.compactMap { $0["degree"] as? String }, ["ii7", "V7", "Imaj7"], "and their degrees")
    eq(cs.last?["position"] as? String, "第 3 小节第 1 拍", "positions in bars and beats")
    eq(cs.last?["from"] as? String, "U&I 第 3 小节", "sources kept")
}

// Bar lines sit on beats: bar 1 at the clip start with the beat nudged +180 ms moves to that beat;
// an anchor already on a beat is kept; downbeats are never empty.
do {
    let nudged = BeatGrid(bpm: 119.5, beatOriginUs: 180_000, barAnchorUs: 0)
    eq(nudged.anchoredOnBeat.barAnchorUs, 180_000, "bar 1 moves to the first beat after the start")
    let onBeat = BeatGrid(bpm: 120, beatOriginUs: 0, barAnchorUs: 2_000_000)
    eq(onBeat.anchoredOnBeat.barAnchorUs, 2_000_000, "an anchor on a beat stays")
    let g = nudged.anchoredOnBeat
    check((0..<8).contains { g.isDownbeat(q: g.q(atUs: 180_000) + Double($0)) }, "downbeats exist once anchored on a beat")
    check(!(0..<8).contains { nudged.isDownbeat(q: nudged.q(atUs: 180_000) + Double($0)) }, "(the unanchored grid had none: Logic's empty-grid error)")
}

// Bar 1 picking: notes struck together are one onset; the current bar 1 preselects the nearest.
do {
    let ns = [MidiNote(pitch: 48, startUs: 180_000, endUs: 900_000), MidiNote(pitch: 55, startUs: 200_000, endUs: 900_000),
              MidiNote(pitch: 72, startUs: 40_000, endUs: 160_000), MidiNote(pitch: 50, startUs: 700_000, endUs: 1_200_000),
              MidiNote(pitch: 52, startUs: 9_000_000, endUs: 9_500_000)]
    let on = BarOne.onsets(ns, untilUs: 8_000_000)
    eq(on.map(\.us), [40_000, 180_000, 700_000], "onsets grouped within 60 ms, window respected")
    eq(on[1].pitches, [48, 55], "chord tones of one onset")
    eq(BarOne.nearest(on, to: 150_000)?.us, 180_000, "preselect the onset nearest the current bar 1")
}

// 灵感进行 edges: same rule; MIDI export plays as heard in the collection.
do {
    var ip = InspirationProgression(bars: 2, bpm: 100)
    ip.chords = [InspirationChord(id: "a", symbol: "C", startQ: 0, lengthQ: 2, pitches: [48, 52, 55]),
                 InspirationChord(id: "b", symbol: "F", startQ: 2, lengthQ: 2, pitches: [53, 57, 60])]
    InspirationEdit.resize(&ip, id: "a", leftEdge: false, to: 1)
    eq(ip.chords.map { "\($0.startQ)-\($0.endQ)" }, ["0.0-1.0", "2.0-4.0"], "shrink leaves a gap")
    InspirationEdit.resize(&ip, id: "b", leftEdge: true, to: 0)
    eq(ip.chords.map { "\($0.symbol)@\($0.startQ)-\($0.endQ)" }, ["C@0.0-0.5", "F@0.5-4.0"], "stretch leaves the neighbour an eighth")
    let mid = InspirationExport.midi(ip)
    check(mid.prefix(4) == Data("MThd".utf8) && mid.count > 60, "MIDI file written")
}

runDrumChecks()
runPracticeChecks()
runStretchChecks()
runOfflineStretchChecks()
runPracticePageChecks()
runPracticeJudgeChecks()
runHeldChordChecks()
runWaveformChecks()
runGuitarChordBookChecks()
runPracticeWaitChecks()
runGuitarTabChecks()
runPianoCheckChecks()

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
