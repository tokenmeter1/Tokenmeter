import Foundation

/// Was a tool call slow in the tool, or was it a large answer on its way back? Worked out from what the MCP Proxy
/// noted of the call as it went by: when the answer's first byte came, when its last came, and the network's
/// round trip to the server's machine as Tokenmeter knew it then from calls it made anyway. Nothing is sent to
/// measure it.
///
/// - Way there and back: the round trip (0 on the same machine; unknown when Tokenmeter never called that
///   machine, and then left inside the wait for the first byte).
/// - In the server: from the call passing the proxy to the answer's first byte, less the round trip.
/// - Answer coming back: from the answer's first byte to its last. For a streamed answer only the answer itself
///   counts; progress messages before it are the server's time.
enum WireSplit {
    struct Split: Equatable {
        /// Seconds.
        var way: Double
        var server: Double
        var transfer: Double
        /// Whether the round trip was known, so `way` and `server` are apart; when not, `server` holds both.
        var tripKnown: Bool
        var seconds: Double { way + server + transfer }
    }

    /// The split of one proxy's sighting, or nil when the proxy didn't note when the answer began (0.8.29 and
    /// before, or a call that ended unanswered).
    static func of(_ seen: ToolCalls.Sighting) -> Split? {
        guard let first = seen.firstMs, let back = seen.backMs else { return nil }
        let wait = first / 1000
        if seen.witness == .wrap { return Split(way: 0, server: wait, transfer: back / 1000, tripKnown: true) }
        guard let trip = seen.rttMs else { return Split(way: 0, server: wait, transfer: back / 1000, tripKnown: false) }
        let way = min(wait, trip / 1000)
        return Split(way: way, server: wait - way, transfer: back / 1000, tripKnown: true)
    }

    enum Verdict: String, Equatable {
        case transfer, tool, way, mixed

        var words: String {
            switch self {
            case .transfer: return "mostly a large transfer"
            case .tool: return "mostly the tool"
            case .way: return "mostly the way there and back"
            case .mixed: return "no part stands out"
            }
        }
    }

    /// Answers of at least this many bytes can be a large transfer.
    static let largeBytes = 1_000_000

    /// Which part of a call's time stands out, checked in this order: the answer coming back (at least half the
    /// call and 0.5 s, the answer 1 MB or more), the server (60% or more), the way there and back (30% or more,
    /// or the machine resending 2% or more), else none.
    static func verdict(_ split: Split, bytes: Int?, resendPercent: Double? = nil) -> Verdict {
        let whole = split.seconds
        guard whole > 0 else { return .mixed }
        if split.transfer >= 0.5, split.transfer / whole >= 0.5, (bytes ?? 0) >= largeBytes { return .transfer }
        if split.server / whole >= 0.6 { return .tool }
        if split.tripKnown, split.way / whole >= 0.3 || (resendPercent ?? 0) >= 2 { return .way }
        return .mixed
    }

    /// "first byte after 0.4 s (0.4 ms round trip), answer 38.0 MB in 2.5 s: mostly a large transfer".
    static func line(_ seen: ToolCalls.Sighting) -> String? {
        guard let split = of(seen) else { return nil }
        var text = "first byte after \(DigDeeper.duration(split.way + split.server))"
        if seen.witness == .wrap {
            text += " (local pipe, no network)"
        } else if let trip = seen.rttMs {
            text += trip == 0 ? " (same machine)" : " (\(NetworkWords.milliseconds(trip)) round trip)"
        } else {
            text += " (round trip not known)"
        }
        let size = seen.bytesOut.map { XRay.bytes($0) + " " } ?? ""
        text += ", answer \(size)in \(DigDeeper.duration(split.transfer))"
        return text + ": " + verdict(split, bytes: seen.bytesOut).words
    }
}
