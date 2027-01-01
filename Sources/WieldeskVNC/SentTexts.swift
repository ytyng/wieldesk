import Foundation

/// The texts a Mac will send back: it reports every change of its pasteboard,
/// also one that came from here.
struct SentTexts {
    /// After this a text from the Mac is news, even if it was sent once.
    static let patience: TimeInterval = 30

    private var texts: [(text: String, date: Date)] = []

    mutating func add(_ text: String, at date: Date = Date()) {
        texts.append((text, date))
        // Each may be megabytes.
        if texts.count > 8 { texts.removeFirst() }
    }

    /// Whether a text that arrived is one of these. It counts only once: the
    /// next time, somebody copied it on the Mac.
    mutating func takeEcho(_ text: String, at date: Date = Date()) -> Bool {
        texts.removeAll { date.timeIntervalSince($0.date) > Self.patience }
        guard let index = texts.firstIndex(where: { $0.text == text }) else { return false }
        // The Mac looks only now and then, so it may have missed the ones before.
        texts.removeSubrange(...index)
        return true
    }
}
