import Domain
import SwiftUI

/// One card. The front has the cover and what's needed to decide at a glance; the back has the rest, and scrolls.
struct ExploreCardView: View {
    let card: ExploreCard
    let size: CGSize
    let isTurned: Bool
    let focus: AccessibilityFocusState<ExploreFocus?>.Binding
    let actions: ExploreCardActions

    static let cornerRadius: CGFloat = 28

    var body: some View {
        TurningCard(
            angle: isTurned ? 180 : 0, fades: actions.reducesMotion,
            front: ExploreCardFront(card: card, width: size.width, focus: focus),
            back: ExploreCardBack(card: card, focus: focus, actions: actions), actions: actions
        )
        .frame(width: size.width, height: size.height)
    }
}

/// Turns a card around its upright axis: the front until it's edge-on, the back from there. With Reduce Motion the one
/// side fades into the other instead.
@Animatable
private struct TurningCard: View {
    /// 0 shows the front, 180 the back.
    var angle: Double
    @AnimatableIgnored let fades: Bool
    @AnimatableIgnored let front: ExploreCardFront
    @AnimatableIgnored let back: ExploreCardBack
    @AnimatableIgnored let actions: ExploreCardActions

    var body: some View {
        ZStack {
            front
                .modifier(actions)
                .opacity(1 - backOpacity)
            if angle > 0 {
                back
                    .opacity(backOpacity)
                    .rotation3DEffect(.degrees(fades ? 0 : 180), axis: (0, 1, 0))
            }
        }
        .clipShape(.rect(cornerRadius: ExploreCardView.cornerRadius))
        .background {
            RoundedRectangle(cornerRadius: ExploreCardView.cornerRadius)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        }
        .overlay {
            // The shadow doesn't show in dark mode: without an edge the cards in the stack would run together.
            RoundedRectangle(cornerRadius: ExploreCardView.cornerRadius)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
        }
        .contentShape(.rect(cornerRadius: ExploreCardView.cornerRadius))
        .rotation3DEffect(.degrees(fades ? 0 : angle), axis: (0, 1, 0), perspective: 0.4)
    }

    private var backOpacity: Double {
        if fades { return angle / 180 }
        return angle < 90 ? 0 : 1
    }
}

/// What VoiceOver can do with a card besides reading it: turn it over, and the three answers and Undo as actions. Every
/// item on the card needs them: on the back VoiceOver is on one of its texts, not on the card.
struct ExploreCardActions: ViewModifier {
    /// `nil` when there's nothing to undo.
    let undoTitle: String?
    /// How the closures below move the cards.
    let reducesMotion: Bool
    let turn: () -> Void
    let answer: (ExploreAnswer) -> Void
    let undo: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityAction(.default, turn)
            .accessibilityActions {
                // SwiftUI hands them over last first.
                if let undoTitle { Button(undoTitle, action: undo) }
                ForEach(ExploreAnswer.allCases.reversed(), id: \.self) { answer in
                    Button(answer.title) { self.answer(answer) }
                }
            }
    }
}

/// Closures can't be compared, and without this every card would be worked out again in each frame of a drag. For one
/// card they do the same as long as these are the same.
extension ExploreCardActions: nonisolated Equatable {
    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.undoTitle == other.undoTitle && one.reducesMotion == other.reducesMotion
    }
}

private struct ExploreCardFront: View {
    let card: ExploreCard
    let width: CGFloat
    let focus: AccessibilityFocusState<ExploreFocus?>.Binding
    @Environment(\.dynamicTypeSize) private var textSize

    /// Under this height a cover says nothing, so it goes and leaves its room empty.
    private static let smallestCover: CGFloat = 60

    var body: some View {
        // The text takes what it needs and the cover gets the rest, up to a square as wide as the card.
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { space in
                if space.size.height >= Self.smallestCover { ExploreCover(bookID: card.id) }
            }
            .frame(maxHeight: width)
            text
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Turns the card over")
        .accessibilityInputLabels([card.title])
        .accessibilityFocused(focus, equals: .front(card.id))
    }

    @ViewBuilder private var text: some View {
        if textSize.isAccessibilitySize {
            // Little or nothing of the Series fits beside the duration: it gets its own line if there's room, and goes
            // if it would only be a letter or two.
            ViewThatFits(in: .vertical) {
                lines {
                    if !card.series.isEmpty { Text(card.series).lineLimit(1) }
                    Text(card.duration)
                }
                lines {
                    ViewThatFits(in: .horizontal) {
                        seriesAndDuration
                        Text(card.duration)
                    }
                }
            }
        } else {
            lines { seriesAndDuration }
        }
    }

    /// On one line, where a long Series makes way for the duration.
    private var seriesAndDuration: some View {
        HStack(spacing: 0) {
            if !card.series.isEmpty {
                Text(card.series).lineLimit(1)
                if !card.duration.isEmpty { Text(" · ") }
            }
            Text(card.duration).fixedSize()
        }
    }

    private func lines(@ViewBuilder seriesAndDuration: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.title)
                .font(.title2.bold())
                .lineLimit(2)
            if !card.author.isEmpty {
                Text(card.author)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Group { seriesAndDuration() }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !card.descriptionLine.isEmpty, !textSize.isAccessibilitySize {
                Text(card.descriptionLine)
                    .font(.subheadline)
                    .lineLimit(1)
                    .padding(.top, 4)
            }
        }
    }
}

/// The whole cover, whatever its shape and the room for it, with a blur of it where it doesn't reach the sides.
private struct ExploreCover: View {
    let bookID: String

    var body: some View {
        CoverImage(bookID: bookID, maxPixelSize: ExploreCard.coverPixelSize) { image in
            Color(uiColor: .systemGray5)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 24, opaque: true)
                            // Blurred once, not again in every frame the card moves.
                            .drawingGroup()
                    } else {
                        Image(systemName: "book.closed")
                            .font(.system(size: 48))
                            .foregroundStyle(.tertiary)
                    }
                }
                .clipped()
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    }
                }
        }
    }
}

private struct ExploreCardBack: View {
    let card: ExploreCard
    let focus: AccessibilityFocusState<ExploreFocus?>.Binding
    let actions: ExploreCardActions

    private static let factSpacing: CGFloat = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                item(Text(card.title))
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Turns the card back")
                    .accessibilityFocused(focus, equals: .back(card.id))
                VStack(alignment: .leading, spacing: Self.factSpacing) {
                    fact(card.narrator, "waveform", "Narrated by \(card.narrator)")
                    fact(card.year, "calendar", "Published in \(card.year)")
                    fact(card.genres, "tag", "Genres: \(card.genres)")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                Divider()
                item(Text(card.description.isEmpty ? "No description" : card.description))
                    .foregroundStyle(card.description.isEmpty ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func fact(_ text: String, _ systemImage: String, _ spoken: String) -> some View {
        if !text.isEmpty {
            item(Label(text, systemImage: systemImage))
                .accessibilityLabel(spoken)
                // Half the space to the next one, so a finger finds it more easily.
                .contentShape(.accessibility, Rectangle().inset(by: -Self.factSpacing / 2))
        }
    }

    /// One of the items VoiceOver goes through here. The two-finger scrub turns the card back as well.
    private func item(_ content: some View) -> some View {
        content
            .modifier(actions)
            .accessibilityAction(.escape, actions.turn)
            // Turning the card is what a double-tap does here too, but "button" after every fact is only noise.
            .accessibilityRemoveTraits(.isButton)
    }
}
