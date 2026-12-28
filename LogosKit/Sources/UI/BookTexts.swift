import Foundation

// How a Book's lengths, times and description read, on every screen.
//
// A length of time reads one of two ways: "2 h 5 min" (`durationText`) in Book detail's summary, on Explore's cards and
// in the Sleep Timer, and "2 hr, 5 min" (`hoursAndMinutesText`) on In Progress and for the time left.

/// "2 h 5 min", or "2 min" under an hour.
nonisolated func durationText(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
}

/// ``durationText(_:)`` in words, for VoiceOver: "2 hours, 5 minutes".
nonisolated func spokenDurationText(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded())
    // In English whatever the phone's language is, like the rest of the app.
    return Duration.seconds(minutes * 60).formatted(
        .units(allowed: [.hours, .minutes], width: .wide).locale(Locale(identifier: "en_US")))
}

/// "1 hr, 5 min".
nonisolated func hoursAndMinutesText(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds.rounded())
        .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
}

/// "1 hr, 5 min left", at 1×.
nonisolated func timeLeftText(_ seconds: TimeInterval) -> String {
    "\(hoursAndMinutesText(seconds)) left"
}

/// "1 hr, 5 min left (43 min)": the time left with the wall-clock time playing it takes at `speed` in parentheses,
/// or the time left alone where the speed doesn't change it.
nonisolated func timeLeftText(_ seconds: TimeInterval, speed: Double) -> String {
    let left = timeLeftText(seconds)
    guard speed > 0, speed.isFinite else { return left }
    let atSpeed = hoursAndMinutesText(seconds / speed)
    return atSpeed == hoursAndMinutesText(seconds) ? left : "\(left) (\(atSpeed))"
}

/// A place in a Book or the length of a Chapter: "4:05", or "1:02:05" from an hour.
nonisolated func clockText(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, rest)
        : String(format: "%d:%02d", minutes, rest)
}

/// A Chapter's length with the wall-clock time playing it takes at `speed` in parentheses: "10:00 (6:40)" at 1.5×, or
/// "10:00" alone where the speed doesn't change it.
nonisolated func chapterLengthText(_ seconds: Double, speed: Double) -> String {
    let length = clockText(seconds)
    guard speed > 0, speed.isFinite else { return length }
    let atSpeed = clockText(seconds / speed)
    return atSpeed == length ? length : "\(length) (\(atSpeed))"
}

/// Plain text from the Server's HTML description: paragraphs and line breaks kept, tags dropped, entities decoded.
/// Small and synchronous, unlike `NSAttributedString`'s HTML import (WebKit, main thread).
nonisolated func plainText(fromHTML html: String) -> String {
    var text = html
    for (pattern, replacement) in [
        (#"(?i)<br\s*/?>"#, "\n"),
        (#"(?i)</(p|div|li|h[1-6])>"#, "\n\n"),
        (#"<[^>]*>"#, ""),
    ] {
        text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
    text = decodeEntities(text)
    text = text.replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
    text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

nonisolated private func decodeEntities(_ text: String) -> String {
    guard text.contains("&") else { return text }
    let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
    var result = ""
    var rest = Substring(text)
    while let ampersand = rest.firstIndex(of: "&") {
        result += rest[..<ampersand]
        let afterAmpersand = rest.index(after: ampersand)
        guard let semicolon = rest[afterAmpersand...].prefix(10).firstIndex(of: ";") else {
            result += "&"
            rest = rest[afterAmpersand...]
            continue
        }
        let name = rest[afterAmpersand..<semicolon]
        var decoded: String?
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        } else if name.hasPrefix("#") {
            decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        } else {
            decoded = named[String(name)]
        }
        if let decoded {
            result += decoded
            rest = rest[rest.index(after: semicolon)...]
        } else {
            result += "&"
            rest = rest[afterAmpersand...]
        }
    }
    return result + rest
}
