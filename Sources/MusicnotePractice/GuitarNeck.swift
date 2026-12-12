import Foundation
import MusicnoteCore

/// The guitar practice stage's geometry and what it lights: a window of twelve frets that
/// follows the hand along the neck, and the notes sounding or coming next.
public enum GuitarNeck {
    public static let frets = 24
    public static let windowFrets = 12

    /// Where fret `n` sits along the neck: 0 at the nut, 1 at the bridge (real fret spacing).
    public static func position(_ fret: Double) -> Double { 1 - pow(2, -fret / 12) }

    /// Where fret `n` falls across a window that starts at fret line `start` (0 to 1, real
    /// spacing inside the window, stretched to its width).
    public static func x(_ fret: Double, windowStart start: Double) -> Double {
        let a = position(start), b = position(start + Double(windowFrets))
        return (position(fret) - a) / (b - a)
    }

    /// The fret line the window starts after, so that the frets about to be played fit in it.
    /// It stays where it is while they fit, so the neck doesn't jump about; when it moves it
    /// leaves a fret of room below the lowest. Open positions (everything within the first
    /// twelve frets above the capo) show the nut end. `frets` are counted from the nut
    /// (capo + tab fret), open strings left out.
    public static func windowStart(frets played: [Int], capo: Int, current: Int) -> Int {
        let floor = capo > 0 ? capo - 1 : 0
        let ceiling = frets - windowFrets
        guard let lo = played.min(), let hi = played.max() else { return min(max(current, floor), ceiling) }
        if lo > current, hi <= current + windowFrets, current >= floor { return current }
        if hi <= floor + windowFrets { return floor }
        var start = lo - 2
        if hi > start + windowFrets { start = hi - windowFrets }
        if start >= lo { start = lo - 1 }
        return min(max(start, floor), ceiling)
    }

    /// Notes sounding at a moment, and the next two onsets after it (a strum's notes, a few ms
    /// apart, count as one onset).
    public struct Moment: Equatable, Sendable {
        public var sounding: [Int] = []
        public var next: [Int] = []
        public var afterNext: [Int] = []
    }

    /// Onsets closer than this are one strum.
    public static let strumUs: Int64 = 40_000

    /// `notes` sorted by start.
    public static func moment(_ notes: [GuitarTabNote], atUs now: Int64) -> Moment {
        var m = Moment()
        var groupStarts: [Int64] = []
        for (i, n) in notes.enumerated() {
            if n.startUs <= now {
                if n.endUs > now { m.sounding.append(i) }
                continue
            }
            if groupStarts.isEmpty || n.startUs - groupStarts.last! > strumUs {
                if groupStarts.count == 2 { break }
                groupStarts.append(n.startUs)
            }
            if groupStarts.count == 1 { m.next.append(i) } else { m.afterNext.append(i) }
        }
        return m
    }

    /// The frets to keep in view from a moment on: notes starting within `aheadUs`, plus what sounds.
    public static func upcomingFrets(_ notes: [GuitarTabNote], capo: Int, fromUs now: Int64, aheadUs: Int64) -> [Int] {
        notes.filter { $0.fret > 0 && $0.startUs < now + aheadUs && $0.endUs > now }.map { $0.fret + capo }
    }

    /// The note's sound for the demo: palm mute and dead notes have their own guitars.
    public static func muted(_ n: GuitarTabNote) -> (palm: Bool, dead: Bool) {
        (n.techniques.contains(.palmMute), n.techniques.contains(.mute))
    }

    /// Note names as the fretboard prints them.
    public static func noteName(_ pitch: Int) -> String {
        ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][((pitch % 12) + 12) % 12]
    }

    /// How a tab's track is named on the page: 吉他 1 · 左.
    public static func trackName(_ index: Int, _ track: GuitarTabTrack, count: Int) -> String {
        count == 1 && track.side == .center ? "吉他" : "吉他 \(index + 1)" + (track.side == .center ? "" : " · \(track.side.display)")
    }
}
