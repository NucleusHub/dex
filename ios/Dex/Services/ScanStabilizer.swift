import Foundation

/// Turns a jittery stream of per-frame guesses into one steady answer. A card is locked once it has been the best
/// guess in most of the recent frames; it stays locked until another card is held steady or the frame is empty a while.
struct ScanStabilizer {
    struct Reading { var at: Date; var best: String? }

    /// How far back frames count, how many agreeing frames lock a card, and how long an empty frame keeps the lock.
    var window: TimeInterval = 1.5
    var needed = 3
    var release: TimeInterval = 2.5

    private(set) var locked: String?
    private var readings: [Reading] = []
    private var lastSeen = Date.distantPast

    /// Feeds one frame's best guess; returns true when the locked card changed.
    mutating func feed(_ best: String?, at now: Date = Date()) -> Bool {
        readings.append(Reading(at: now, best: best))
        readings.removeAll { now.timeIntervalSince($0.at) > window }
        if best != nil, best == locked { lastSeen = now }

        let counts = Dictionary(grouping: readings.compactMap(\.best), by: { $0 }).mapValues(\.count)
        if let (leader, n) = counts.max(by: { $0.value < $1.value }), n >= needed, leader != locked,
           n * 2 > readings.count {
            locked = leader
            lastSeen = now
            return true
        }
        if locked != nil, now.timeIntervalSince(lastSeen) > release {
            locked = nil
            return true
        }
        return false
    }

    /// Locks a card straight away (a captured still or a tap on another candidate).
    mutating func force(_ id: String?, at now: Date = Date()) {
        locked = id
        lastSeen = now
        readings.removeAll()
    }
}
