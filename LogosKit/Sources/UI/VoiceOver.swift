import Accessibility
import UIKit

/// Saying something with VoiceOver when something else is about to be read.
enum VoiceOver {
    /// Longer than any announcement takes, also at a slow speaking rate: with the speech turned off (a braille
    /// display, say) nothing tells that an announcement is over.
    private static let longest = Duration.seconds(4)

    /// Says `text`, and returns when it has been said or was cut off. Moving VoiceOver before that would cut it off
    /// with whatever it reads there. Returns at once while VoiceOver is off.
    static func say(_ text: String) async {
        guard UIAccessibility.isVoiceOverRunning else { return }
        var announcement = AttributedString(text)
        // What VoiceOver reads by itself, because the item it was on went away, doesn't cut this off either.
        announcement.accessibilitySpeechAnnouncementPriority = .high

        let (finished, finish) = AsyncStream.makeStream(of: Void.self)
        let observer = NotificationCenter.default.addObserver(
            forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: .main
        ) { notification in
            let said = notification.userInfo?[UIAccessibility.announcementStringValueUserInfoKey]
            // An announcement this one interrupts finishes too.
            if (said as? String ?? (said as? NSAttributedString)?.string) == text { finish.finish() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let timeout = Task {
            try await Task.sleep(for: longest)
            finish.finish()
        }
        defer { timeout.cancel() }
        AccessibilityNotification.Announcement(announcement).post()
        for await _ in finished {}
    }
}
