import SwiftUI

/// One card. The front has the cover and what's needed to decide at a glance; the back has the rest, and scrolls.
struct ExploreCardView: View {
    let card: ExploreCard
    let size: CGSize
    let isTurned: Bool

    static let cornerRadius: CGFloat = 28

    var body: some View {
        TurningCard(
            angle: isTurned ? 180 : 0, front: ExploreCardFront(card: card, width: size.width),
            back: ExploreCardBack(card: card)
        )
        .frame(width: size.width, height: size.height)
    }
}

/// Turns a card around its upright axis: the front until it's edge-on, the back from there.
@Animatable
private struct TurningCard: View {
    /// 0 shows the front, 180 the back.
    var angle: Double
    @AnimatableIgnored let front: ExploreCardFront
    @AnimatableIgnored let back: ExploreCardBack

    var body: some View {
        ZStack {
            front.opacity(angle < 90 ? 1 : 0)
            if angle > 0 {
                back
                    .opacity(angle < 90 ? 0 : 1)
                    .rotation3DEffect(.degrees(180), axis: (0, 1, 0))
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
        .rotation3DEffect(.degrees(angle), axis: (0, 1, 0), perspective: 0.4)
    }
}

private struct ExploreCardFront: View {
    let card: ExploreCard
    let width: CGFloat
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
        .accessibilityLabel(
            [card.title, card.author, card.series, card.duration].filter { !$0.isEmpty }.joined(separator: ", ")
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Turns the card over")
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(card.title)
                    .font(.title3.bold())
                VStack(alignment: .leading, spacing: 6) {
                    fact(card.narrator, "waveform", "Narrated by \(card.narrator)")
                    fact(card.year, "calendar", "Published in \(card.year)")
                    fact(card.genres, "tag", "Genres: \(card.genres)")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                Divider()
                Text(card.description.isEmpty ? "No description" : card.description)
                    .foregroundStyle(card.description.isEmpty ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func fact(_ text: String, _ systemImage: String, _ spoken: String) -> some View {
        if !text.isEmpty {
            Label(text, systemImage: systemImage)
                .accessibilityLabel(spoken)
        }
    }
}
