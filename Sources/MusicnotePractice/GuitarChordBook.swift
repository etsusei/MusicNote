import Foundation
import MusicnoteCore
import SwiftyChords

/// Guitar shapes for a chord name, from SwiftyChords' chord book (chords-db: about 650 chords,
/// a few shapes each, with fingers). Our names are mapped onto its keys and suffixes; a slash
/// chord it does not have falls back to the chord over its own root.
public enum GuitarChordBook {
    public struct Entry: Sendable {
        /// The chord the shapes are for, in our spelling.
        public var name: String
        public var shapes: [ChordPosition]
        /// Said when the shapes are for something near the chord asked for.
        public var note: String?
    }

    /// Our chord suffixes → the book's.
    static let suffixes: [String: Chords.Suffix] = [
        "": .major, "m": .minor, "dim": .dim, "aug": .aug, "sus2": .susTwo, "sus4": .susFour, "5": .five,
        "6": .six, "m6": .minorSix, "7": .seven, "maj7": .majorSeven, "m7": .minorSeven, "mMaj7": .minorMajorSeven,
        "m7♭5": .minorSevenFlatFive, "dim7": .dimSeven, "7sus4": .sevenSusFour, "aug7": .augSeven,
        "maj7♯5": .majorSevenSharpFive, "add9": .addNine, "madd9": .minorAddNine, "6/9": .sixNine, "9": .nine,
        "maj9": .majorNine, "m9": .minorNine, "7♭9": .sevenFlatNine, "7♯9": .sevenSharpNine, "11": .eleven,
        "m11": .minorEleven, "13": .thirteen, "maj13": .majorThirteen, "7alt": .altered,
    ]

    /// The book's shapes by (pitch class of the key, suffix). Loaded on first use. Some keys are
    /// in the book under both spellings (G♯ and A♭) with the same shapes; each shape counts once.
    nonisolated(unsafe) static let book: [Int: [Chords.Suffix: [ChordPosition]]] = {
        var out: [Int: [Chords.Suffix: [ChordPosition]]] = [:]
        var seen = Set<String>()
        for p in Chords.guitar {
            guard let pc = Pitch.parsePitchClass(p.key.rawValue),
                  seen.insert("\(pc) \(p.suffix.rawValue) \(p.baseFret) \(p.frets)").inserted else { continue }
            out[pc, default: [:]][p.suffix, default: []].append(p)
        }
        return out
    }()

    /// Whether the book could be read (it ships as a resource next to the app).
    public static var available: Bool { !book.isEmpty }

    /// The book's slash suffix for a bass under a major or minor chord ("/E", "m/B"), if it has one.
    static func slash(_ bass: Int, minor: Bool) -> Chords.Suffix? {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]
        return Chords.Suffix(rawValue: (minor ? "m/" : "/") + names[Pitch.pc(bass)])
    }

    public static func lookup(_ name: String) -> Entry? {
        guard let spec = ChordSymbol.parse(name), let suffix = suffixes[spec.suffix],
              // Extra notes in brackets (7(♭9,♯11)) make it another chord.
              ChordCatalog.qualities.first(where: { $0.suffix == spec.suffix }).map({ Set($0.intervals) == Set(spec.intervals) }) == true
        else { return nil }
        let base = spec.rootName + spec.suffix
        let shapes = book[spec.root] ?? [:]
        if let bass = spec.bass, bass != spec.root {
            if let s = slash(bass, minor: spec.suffix == "m") ?? (spec.suffix == "" ? slash(bass, minor: false) : nil),
               spec.suffix == "" || spec.suffix == "m", let found = shapes[s], !found.isEmpty {
                return Entry(name: spec.symbol, shapes: found)
            }
            guard let found = shapes[suffix], !found.isEmpty else { return nil }
            return Entry(name: base, shapes: rootFirst(found, root: spec.root), note: "按法库里没有 \(spec.symbol)，下面是 \(base)，低音另外弹 \(spec.bassName ?? "")")
        }
        guard let found = shapes[suffix], !found.isEmpty else { return nil }
        return Entry(name: base, shapes: rootFirst(found, root: spec.root))
    }

    /// Some of the book's shapes have another chord note in the bass; those go after the ones
    /// with the root at the bottom (each keeps its place in the book otherwise).
    static func rootFirst(_ shapes: [ChordPosition], root: Int) -> [ChordPosition] {
        shapes.filter { bass(of: $0) == root } + shapes.filter { bass(of: $0) != root }
    }

    /// The pitch class of a shape's lowest note.
    public static func bass(of shape: ChordPosition) -> Int? { shape.midi.min().map(Pitch.pc) }
}
