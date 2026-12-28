// PROTOTYPE: throwaway, never merge. Variant B: a tab of its own, one Book per page, made for reading.

import SwiftUI

struct PrototypeFeedScreen: View {
    typealias Card = PrototypeCards.Card
    typealias Answer = PrototypeCards.Answer

    let cards: PrototypeCards
    @State private var position: String?
    @State private var reading: Card?

    private static let end = "end"

    var body: some View {
        GeometryReader { space in
            // Pages are the whole screen, so paging lands exactly and the next Book doesn't peek out under the tab bar.
            let insets = space.safeAreaInsets
            let height = space.size.height + insets.top + insets.bottom
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(cards.deck) { card in
                        page(card)
                            .padding(.top, insets.top)
                            .padding(.bottom, insets.bottom)
                            .frame(width: space.size.width, height: height)
                            .id(card.id)
                    }
                    PrototypeNoBooksLeft(cards: cards)
                        .frame(width: space.size.width, height: height)
                        .id(Self.end)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
        }
        .background { backdrop }
        .navigationTitle("Explore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Offer Not Now Books again", systemImage: "arrow.counterclockwise") {
                        cards.resetNotNow()
                        position = cards.deck.first?.id
                    }
                    .disabled(cards.count(.notNow) == 0)
                }
            }
        }
        .onAppear { if position == nil { position = cards.remaining.first?.id ?? Self.end } }
        .onChange(of: position) { old, new in moved(from: old, to: new) }
        .sheet(item: $reading) { PrototypeDetailSheet(card: $0, description: cards.description(of: $0)) }
        .sensoryFeedback(.success, trigger: cards.count(.wantToListen)) { old, new in new > old }
    }

    /// Scrolling on from a Book without an answer is Not Now. Scrolling back to it takes that back.
    private func moved(from old: String?, to new: String?) {
        let ids = cards.deck.map(\.id) + [Self.end]
        guard let old, let new, let from = ids.firstIndex(of: old), let to = ids.firstIndex(of: new) else { return }
        if to > from {
            for card in cards.deck[from..<to] where cards.answers[card.id] == nil { cards.answer(card, .notNow) }
        } else if let card = cards.card(new), cards.answers[card.id] == .notNow {
            cards.clear(card)
        }
    }

    private var backdrop: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            if let card = position.flatMap(cards.card) {
                GeometryReader { space in
                    PrototypeCover(card: card, side: max(space.size.width, space.size.height), cornerRadius: 0)
                        .frame(width: space.size.width, height: space.size.height)
                        .blur(radius: 60)
                }
                .id(card.id)
                .transition(.opacity)
                Rectangle().fill(.regularMaterial)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: position)
        .ignoresSafeArea()
    }

    private func page(_ card: Card) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 16) {
                PrototypeCover(card: card, side: 150)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.length)
                    if !card.series.isEmpty { Text(card.series).lineLimit(2) }
                    if let year = card.year { Text(year) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.system(.title, design: .serif, weight: .bold))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                Text(card.author).font(.headline)
                Text("Read by \(card.narrator)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !card.genres.isEmpty {
                HStack {
                    ForEach(card.genres.prefix(3), id: \.self) { genre in
                        Text(genre)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.fill.tertiary, in: .capsule)
                    }
                }
            }
            Button {
                reading = card
            } label: {
                Text(cards.description(of: card) ?? "No description")
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the whole description")
            buttons(card)
            Label("Scroll on for Not Now", systemImage: "chevron.compact.down")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func buttons(_ card: Card) -> some View {
        HStack(spacing: 10) {
            toggle(card, .alreadyListened, off: "Listened", on: "Finished")
                .tint(.indigo)
            toggle(card, .wantToListen, off: "Want to Listen", on: "On the list")
                .tint(.green)
        }
        .controlSize(.large)
    }

    /// Tapping gives the answer and moves on; on a Book scrolled back to, tapping again takes it back.
    @ViewBuilder
    private func toggle(_ card: Card, _ answer: Answer, off: String, on: String) -> some View {
        let isOn = cards.answers[card.id] == answer
        let button = Button {
            if isOn {
                cards.clear(card)
            } else {
                cards.answer(card, answer)
                advance(from: card)
            }
        } label: {
            WideButtonLabel(isOn ? on : off, systemImage: answer.systemImage)
        }
        if isOn { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    private func advance(from card: Card) {
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard position == card.id, let index = cards.deck.firstIndex(of: card) else { return }
            let next = index + 1 < cards.deck.count ? cards.deck[index + 1].id : Self.end
            withAnimation(.smooth) { position = next }
        }
    }
}
