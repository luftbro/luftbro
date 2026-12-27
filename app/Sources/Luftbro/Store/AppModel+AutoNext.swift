import Foundation

/// The next episode of the show starts by itself: ten seconds into the end
/// credits when it is known where they start, else at the very end (starting
/// earlier could cut the final scene). Only `upNext` is ever started, and the
/// backend finds that by show name, so it never goes on to something else.
/// The countdown runs on the film's own position, so pausing holds it.
extension AppModel {
    static let autoNextKey = "autoNextEpisode"
    static let autoNextCountdown = 10.0
    /// Started by itself this many times with no sign of anyone, it asks instead.
    static let autoNextLimit = 3
    /// The end of a stream is a second or two short of the file's length on
    /// some TVs; ending this near it is "played to the end". Stop on the TV's
    /// remote during the credits also counts as finished, but is earlier.
    private static let endSlack = 15.0

    /// Seconds until the next episode starts, once that is close.
    var autoNextSeconds: Int? {
        guard let at = autoNextAt, let p = displayPosition, at - p <= Self.autoNextCountdown + 0.5 else { return nil }
        return max(0, Int((at - p).rounded(.up)))
    }

    /// Up Next asks before going on: several episodes started by themselves
    /// and nobody touched the Mac or paused.
    var asksStillWatching: Bool {
        autoNextOn && autoNextRun >= Self.autoNextLimit
    }

    private var autoNextOn: Bool { UserDefaults.standard.bool(forKey: Self.autoNextKey) }

    private var autoNextApplies: Bool {
        guard autoNextOn, upNext != nil, let path = live?.session?.file?.path, upNextDismissedFor != path else { return false }
        // Another file's ready screen is up and someone is at the Mac: it
        // would be swapped under their hands, with no countdown in sight.
        guard showsPlayer || Self.secondsSinceInput() > 30 else { return false }
        return autoNextRun < Self.autoNextLimit
    }

    /// After each state update.
    func followAutoNext() {
        if autoNextRun > 0, phase == .paused || Self.secondsSinceInput() < Date().timeIntervalSince(autoNextRanAt) - 1 {
            autoNextRun = 0
        }
        guard showUpNextCard, autoNextApplies, !startingPlayback, !goingToNext,
              let p = displayPosition, let left = remaining else {
            autoNextAt = nil
            return
        }
        let end = p + left - 2
        if inCredits {
            // Counted from where the credits were met; a jump within them counts anew.
            if let at = autoNextAt, p <= at + 3, p >= at - Self.autoNextCountdown - 1 {} else {
                autoNextAt = min(p + Self.autoNextCountdown, end)
            }
        } else if autoNextAt != end {
            autoNextAt = end
        }
        // Space pauses during the countdown, it doesn't skip ahead.
        if activeMarker == .credits { markerTakesSpace = false }
        if phase == .playing, let at = autoNextAt, p >= at { startNextByItself() }
    }

    private func startNextByItself() {
        autoNextAt = nil
        autoNextRun += 1
        autoNextRanAt = Date()
        markerRanAt = Date()
        playNext()
    }

    /// The film ended before the countdown did (a TV that stops a little
    /// early): go on all the same, if it really was the end.
    func continuesAfterEnd(position: Double?, duration: Double?) -> Bool {
        guard autoNextApplies, let position, let duration, position >= duration - Self.endSlack else { return false }
        autoNextRun += 1
        autoNextRanAt = Date()
        return true
    }

    func dismissUpNext() {
        upNextDismissedFor = live?.session?.file?.path
        autoNextAt = nil
    }

    func autoNextChanged(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.autoNextKey)
        followAutoNext()
    }

    /// Between two episodes: the old one ending is not the end of watching.
    var goingToNext: Bool { Date() < nextUntil }
}
