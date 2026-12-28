// PROTOTYPE: throwaway, never merge. Variant A: a stack of cards, full screen, opened from the Library tab.

import SwiftUI

struct PrototypeStackScreen: View {
    typealias Card = PrototypeCards.Card
    typealias Answer = PrototypeCards.Answer

    let cards: PrototypeCards
    let onSwitch: (PrototypeCards.Variant) -> Void
    /// Variant D: in the Explore tab, which brings its own navigation stack and pill.
    var isTab = false

    @State private var drag: CGSize = .zero
    /// Cards on their way out (or back in), and where to.
    @State private var flying: [String: CGSize] = [:]
    @State private var flyingCards: [Card] = []
    @State private var isTurned = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let threshold: CGFloat = 100

    var body: some View {
        if isTab {
            screen
        } else {
            NavigationStack {
                screen
                    .safeAreaInset(edge: .bottom) { PrototypeSwitcher(cards: cards, onSwitch: onSwitch) }
            }
        }
    }

    private var screen: some View {
        VStack(spacing: isTab ? 4 : 16) {
            GeometryReader { space in
                ZStack {
                    if cards.remaining.isEmpty, flying.isEmpty { PrototypeNoBooksLeft(cards: cards) }
                    ForEach(shown) { card in
                        cardView(card, size: space.size)
                    }
                }
                .frame(width: space.size.width, height: space.size.height)
            }
            .padding(.horizontal, 16)
            buttons
        }
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(isTab ? "Explore" : "Find a Book")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isTab {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                    .disabled(cards.history.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Offer Not Now Books again", systemImage: "arrow.counterclockwise") {
                        cards.resetNotNow()
                    }
                    .disabled(cards.count(.notNow) == 0)
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: armed) { _, new in new != nil }
        .sensoryFeedback(.success, trigger: cards.count(.wantToListen)) { old, new in new > old }
    }

    // MARK: The stack

    private var top: Card? { cards.remaining.first }

    /// The front three, then the ones in flight, back to front.
    private var shown: [Card] {
        let front = Array(cards.remaining.prefix(3))
        return front + flyingCards.filter { card in !front.contains(card) }
    }

    private func depth(_ card: Card) -> Int {
        cards.remaining.prefix(3).firstIndex(of: card) ?? 0
    }

    private func offset(_ card: Card) -> CGSize {
        flying[card.id] ?? (card == top ? drag : .zero)
    }

    private func cardView(_ card: Card, size: CGSize) -> some View {
        let depth = depth(card)
        let offset = offset(card)
        let isTop = card == top
        return PrototypeStackCard(
            card: card, description: cards.description(of: card), size: size, isTurned: isTop && isTurned
        )
        .overlay { if isTop, let leaning { stamp(leaning.answer).opacity(leaning.amount) } }
        .scaleEffect(1 - CGFloat(depth) * 0.05)
        .offset(y: CGFloat(depth) * 18)
        .rotationEffect(.degrees(reduceMotion ? 0 : offset.width / 22), anchor: .bottom)
        .offset(offset)
        .zIndex(flying[card.id] != nil ? 10 : Double(3 - depth))
        .onTapGesture { withAnimation(.snappy) { isTurned.toggle() } }
        .gesture(dragging, isEnabled: isTop && !isTurned)
        .allowsHitTesting(isTop)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!isTop)
        .accessibilityActions {
            Button(Answer.wantToListen.label) { give(.wantToListen) }
            Button(Answer.alreadyListened.label) { give(.alreadyListened) }
            Button(Answer.notNow.label) { give(.notNow) }
        }
    }

    private func stamp(_ answer: Answer) -> some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(answer.tint.opacity(0.35))
            .overlay {
                Label(answer.label, systemImage: answer.systemImage)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(answer.tint, in: .capsule)
                    .shadow(radius: 8)
            }
    }

    // MARK: Swiping

    /// The answer the drag leans towards, and how far (1: letting go gives it). Right: Want to Listen, left: Not Now,
    /// up: Already Listened, down: nothing.
    private var leaning: (answer: Answer, amount: Double)? {
        let answer: Answer
        let distance: CGFloat
        if abs(drag.width) >= abs(drag.height) {
            (answer, distance) = (drag.width > 0 ? .wantToListen : .notNow, abs(drag.width))
        } else if drag.height < 0 {
            (answer, distance) = (.alreadyListened, -drag.height)
        } else {
            return nil
        }
        return distance > 8 ? (answer, min(distance / Self.threshold, 1)) : nil
    }

    private var armed: Answer? { leaning.flatMap { $0.amount >= 1 ? $0.answer : nil } }

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { _ in
                if let armed { give(armed) } else { withAnimation(.bouncy) { drag = .zero } }
            }
    }

    private func exit(_ answer: Answer) -> CGSize {
        switch answer {
        case .wantToListen: CGSize(width: 600, height: 0)
        case .notNow: CGSize(width: -600, height: 0)
        case .alreadyListened: CGSize(width: 0, height: -1000)
        }
    }

    private func give(_ answer: Answer) {
        guard let card = top else { return }
        flyingCards.append(card)
        flying[card.id] = drag
        withAnimation(.snappy(duration: 0.35)) {
            flying[card.id] = exit(answer)
            isTurned = false
            cards.answer(card, answer)
            drag = .zero
        } completion: {
            land(card)
        }
    }

    private func undo() {
        guard let last = cards.lastAnswer else { return }
        flyingCards.append(last.card)
        flying[last.card.id] = exit(last.answer)
        isTurned = false
        Task {
            // The card is laid out off screen first, then comes back the way it went.
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(.snappy(duration: 0.35)) {
                cards.undo()
                flying[last.card.id] = .zero
            } completion: {
                land(last.card)
            }
        }
    }

    private func land(_ card: Card) {
        flying[card.id] = nil
        flyingCards.removeAll { $0 == card }
    }

    // MARK: Buttons, placed like the swipes

    private var buttons: some View {
        HStack(alignment: .top, spacing: 28) {
            button(.notNow, "Not Now")
            button(.alreadyListened, "Listened")
                .offset(y: -10)
            button(.wantToListen, "Want to Listen")
        }
        .disabled(top == nil)
        .padding(.top, 10)
    }

    private func button(_ answer: Answer, _ label: String) -> some View {
        Button {
            give(answer)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: answer.systemImage)
                    .font(.title2.bold())
                    .foregroundStyle(armed == answer ? .white : answer.tint)
                    .frame(width: 60, height: 60)
                    .background(
                        armed == answer ? answer.tint : Color(uiColor: .secondarySystemGroupedBackground), in: .circle
                    )
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 92)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(answer.label)
    }
}

/// One card: the cover edge to edge with the essentials under it; turned over, the description and the rest.
private struct PrototypeStackCard: View {
    let card: PrototypeCards.Card
    let description: String?
    let size: CGSize
    let isTurned: Bool

    var body: some View {
        ZStack {
            front.opacity(isTurned ? 0 : 1)
            back.opacity(isTurned ? 1 : 0).rotation3DEffect(.degrees(180), axis: (0, 1, 0))
        }
        .frame(width: size.width, height: size.height - 36)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .rotation3DEffect(.degrees(isTurned ? 180 : 0), axis: (0, 1, 0), perspective: 0.4)
        .offset(y: -18)
    }

    private var front: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The whole cover always shows. Where there's no room for it edge to edge, a blur of it fills the sides.
            let side = min(size.width, size.height - 36 - 126)
            PrototypeCover(card: card, side: side, cornerRadius: 0)
                .frame(width: size.width)
                .background {
                    if side < size.width {
                        PrototypeCover(card: card, side: size.width, cornerRadius: 0).blur(radius: 24, opaque: true)
                    }
                }
                .clipped()
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.title2.bold())
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(card.author)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(card.meta)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let description {
                    Text(description)
                        .font(.subheadline)
                        .lineLimit(2)
                        .padding(.top, 4)
                        .layoutPriority(-1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            // Clear of the edge that shows under the card in front.
            .padding(.bottom, 24)
            Spacer(minLength: 0)
        }
    }

    private var back: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(card.title).font(.title3.bold())
                PrototypeFacts(card: card)
                Divider()
                Text(description ?? "No description")
                    .foregroundStyle(description == nil ? .secondary : .primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
