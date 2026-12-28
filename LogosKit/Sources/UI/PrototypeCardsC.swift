// PROTOTYPE: throwaway, never merge. Variant C: no screen, one card at the foot of the In Progress list.

import SwiftUI

struct PrototypeInlineSection: View {
    typealias Card = PrototypeCards.Card
    typealias Answer = PrototypeCards.Answer

    let cards: PrototypeCards
    @State private var reading: Card?

    var body: some View {
        Section {
            lastAnswerLine
                .listRowSeparator(.hidden)
            Group {
                if let card = cards.remaining.first {
                    content(card)
                        .id(card.id)
                        .transition(.push(from: .trailing))
                } else {
                    PrototypeNoBooksLeft(cards: cards)
                }
            }
            .listRowSeparator(.hidden)
        } header: {
            HStack {
                Text("What's next?").font(.title3.bold()).foregroundStyle(Color.primary)
                Spacer()
                Menu("More", systemImage: "ellipsis") {
                    Button("Offer Not Now Books again", systemImage: "arrow.counterclockwise") {
                        withAnimation { cards.resetNotNow() }
                    }
                    .disabled(cards.count(.notNow) == 0)
                }
                .labelStyle(.iconOnly)
            }
            .textCase(nil)
        }
        .sheet(item: $reading) { PrototypeDetailSheet(card: $0, description: cards.description(of: $0)) }
    }

    /// What the last answer did, with Undo. Always takes its space, so the card never jumps.
    private var lastAnswerLine: some View {
        HStack {
            if let last = cards.lastAnswer {
                Label {
                    Text("\(last.answer.done): \(last.card.title)").lineLimit(1)
                } icon: {
                    Image(systemName: last.answer.systemImage).foregroundStyle(last.answer.tint)
                }
                Spacer()
                Button("Undo") { withAnimation { _ = cards.undo() } }
                    .buttonStyle(.borderless)
            } else {
                Text("A Book from the Library you haven't started")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(minHeight: 24)
    }

    private func content(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                reading = card
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        PrototypeCover(card: card, side: 104)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.title).font(.headline).lineLimit(3)
                            Text(card.author).lineLimit(1)
                            if !card.series.isEmpty { Text(card.series).lineLimit(1) }
                            Text(card.length)
                        }
                        .font(.subheadline)
                    }
                    if let description = cards.description(of: card) {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the Book")
            Button {
                give(.wantToListen, card)
            } label: {
                WideButtonLabel("Want to Listen", systemImage: "bookmark")
            }
            .buttonStyle(.borderedProminent)
            HStack(spacing: 10) {
                Button {
                    give(.alreadyListened, card)
                } label: {
                    WideButtonLabel("Already Listened", systemImage: "checkmark")
                }
                Button {
                    give(.notNow, card)
                } label: {
                    WideButtonLabel("Not Now", systemImage: "clock")
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func give(_ answer: Answer, _ card: Card) {
        withAnimation(.snappy) { cards.answer(card, answer) }
    }
}
