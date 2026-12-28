import Domain
import SwiftUI

/// The Explore tab: a stack of cards that offers one Book at a time. A card is answered with a swipe or with the
/// buttons under it, which sit where the swipes go; a tap turns it over.
struct ExploreView: View {
    let model: ExploreModel
    let opening: ExploreSignpost

    /// How far the top card is dragged.
    @State private var drag = CGSize.zero
    @GestureState private var isDragging = false
    /// The card that shows its back. Any other card that comes up starts with its front.
    @State private var turnedBookID: String?
    /// Answered cards on their way out.
    @State private var leaving: [LeavingCard] = []
    /// The card Undo is bringing back, on its way in from where it went.
    @State private var returning: ReturningCard?
    @State private var asksToReset = false
    /// Where VoiceOver is, or is sent to.
    @AccessibilityFocusState private var focus: ExploreFocus?
    /// Says what an answer or Undo did, then moves VoiceOver on.
    @State private var telling: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// How much of each card shows under the one in front of it.
    private static let edge: CGFloat = 9
    private static let flight = Animation.snappy(duration: 0.35)
    /// For Reduce Motion. An answered card stays long enough to read the answer on it.
    private static let fadeOut = Animation.easeIn(duration: 0.35).delay(0.3)
    private static let fade = Animation.easeInOut(duration: 0.3)

    var body: some View {
        // Worked out here and not in the closures below: those could see the model's new deck a frame before this
        // view's own state, and flash a returning card in place.
        let stack = stack
        ZStack {
            emptyState
            VStack(spacing: 14) {
                GeometryReader { space in
                    ZStack(alignment: .top) {
                        ForEach(stack) { place in
                            card(
                                place,
                                size: CGSize(width: space.size.width, height: max(space.size.height - 2 * Self.edge, 0))
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                ExploreAnswerButtons(lit: swipe.givenAnswer, answer: give)
            }
            .padding(.vertical, 8)
            .opacity(model.content == .cards || !leaving.isEmpty ? 1 : 0)
            .allowsHitTesting(model.content == .cards)
            // Not `accessibilityHidden(false)` while there are cards: that shows VoiceOver everything inside, also what
            // is hidden or can't be seen there.
            .accessibilityHidden(true, isEnabled: model.content != .cards)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Explore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sensoryFeedback(.impact(weight: .medium), trigger: swipe.givenAnswer) { _, answer in answer != nil }
        // A drag that's interrupted (by a call, say) never ends: put the card back.
        .onChange(of: isDragging) { if !isDragging, drag != .zero { putBack() } }
        // Only while it's on screen: the Library is read again every second during playback.
        .task(id: scenePhase == .background) {
            guard scenePhase != .background else { return }
            await model.follow()
        }
        .task(id: model.content) {
            guard model.content != .preparing else { return }
            await model.topCoverReady()
            await FrameShown.next()
            opening.end()
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch model.content {
        case .preparing, .cards:
            EmptyView()
        case .noBooksYet:
            ContentUnavailableView(
                "No Books yet", systemImage: "books.vertical",
                description: Text("The Library fills in when Logos can reach the Server."))
        case .noBooksLeft:
            ContentUnavailableView {
                Label("No Books left", systemImage: "books.vertical")
                    .accessibilityFocused($focus, equals: .noBooksLeft)
            } description: {
                // At the largest sizes it would push the button under the mini-player.
                if !textSize.isAccessibilitySize { Text("You've been through every Book that Explore can offer.") }
            } actions: {
                if model.notNowCount > 0 {
                    Button(model.resetTitle, action: reset)
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.roundedRectangle(radius: 24))
                }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                .disabled(model.undoTitle == nil)
                .accessibilityLabel(model.undoTitle ?? "Undo")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("More", systemImage: "ellipsis") {
                Button("Offer Not Now Books again", systemImage: "arrow.counterclockwise") { asksToReset = true }
                    .disabled(model.notNowCount == 0)
            }
            .confirmationDialog("\(model.resetTitle)?", isPresented: $asksToReset, titleVisibility: .visible) {
                Button("Offer Again", action: reset)
            }
        }
    }

    // MARK: The stack

    /// Where and how a card is drawn.
    private struct Place: Identifiable {
        let card: ExploreCard
        /// 0 for the top card, then counting down through the stack.
        var order = 0
        /// How far down the stack it's drawn: the same, except under a card that's fading in.
        var depth = 0
        var isLeaving = false
        var isTurned = false
        var offset = CGSize.zero
        var opacity = 1.0
        /// The answer it's getting, and how far it is towards it, from 0 to 1.
        var answer: ExploreAnswer?
        var progress = 0.0

        var id: String { card.id }
        var isTop: Bool { order == 0 && !isLeaving }
    }

    private struct LeavingCard: Identifiable {
        let id = UUID()
        let card: ExploreCard
        let answer: ExploreAnswer
        let isTurned: Bool
        var offset: CGSize
        var opacity = 1.0
    }

    private struct ReturningCard {
        let bookID: String
        /// With Reduce Motion it fades in where it belongs, instead of flying there.
        var fades = false
        var offset = CGSize.zero
        var opacity = 1.0
    }

    private var stack: [Place] {
        // A card that fades in does so over cards that stay where they are, and move down once it covers them.
        let isFadingIn = returning.map { $0.fades && $0.bookID == model.top?.id } ?? false
        var places = model.cards.enumerated().map { order, card in
            var place = Place(card: card, order: order, depth: isFadingIn ? max(order - 1, 0) : order)
            if order == 0 {
                place.isTurned = isTurned(card)
                if let returning, returning.bookID == card.id {
                    place.offset = returning.offset
                    place.opacity = returning.opacity
                } else {
                    place.offset = drag
                }
                place.answer = swipe.answer
                place.progress = swipe.progress
            }
            return place
        }
        // An answered card keeps its view, so it goes on from where the finger let go of it.
        for gone in leaving where !places.contains(where: { $0.id == gone.card.id }) {
            places.append(
                Place(
                    card: gone.card, isLeaving: true, isTurned: gone.isTurned, offset: gone.offset,
                    opacity: gone.opacity, answer: gone.answer, progress: 1))
        }
        return places
    }

    private func card(_ place: Place, size: CGSize) -> some View {
        ExploreCardView(
            card: place.card, size: size, isTurned: place.isTurned, focus: $focus,
            actions: ExploreCardActions(
                undoTitle: model.undoTitle, reducesMotion: reducesMotion, turn: { turn(place.card) }, answer: give,
                undo: undo)
        )
        .overlay {
            ExploreStamp(answer: place.answer, shift: -place.offset.width / 2)
                .opacity(place.progress)
        }
        .scaleEffect(1 - CGFloat(place.depth) * 0.05, anchor: .bottom)
        .offset(y: CGFloat(place.depth) * Self.edge)
        .rotationEffect(.degrees(reducesMotion ? 0 : place.offset.width / 22), anchor: .bottom)
        .offset(place.offset)
        .opacity(place.opacity)
        .zIndex(place.isLeaving ? 1 : -Double(place.order))
        .transition(.asymmetric(insertion: .identity, removal: .opacity))
        .onTapGesture { turn(place.card) }
        .gesture(dragging, isEnabled: place.isTop && !place.isTurned)
        .allowsHitTesting(place.isTop)
        .accessibilityHidden(true, isEnabled: !place.isTop)
    }

    private func isTurned(_ card: ExploreCard) -> Bool { turnedBookID == card.id }

    /// Turns the card over, and moves VoiceOver to the side that comes up.
    private func turn(_ card: ExploreCard) {
        let showsBack = !isTurned(card)
        withAnimation(reducesMotion ? Self.fade : .snappy) {
            turnedBookID = showsBack ? card.id : nil
        } completion: {
            // Until now that side couldn't be seen, so VoiceOver couldn't go there.
            guard model.top?.id == card.id, isTurned(card) == showsBack else { return }
            focus = showsBack ? .back(card.id) : .front(card.id)
        }
    }

    // MARK: Answers

    private var swipe: ExploreSwipe { ExploreSwipe(drag) }

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { drag = $0.translation }
            .onEnded { _ in
                if let answer = swipe.givenAnswer {
                    give(answer)
                } else {
                    putBack()
                }
            }
    }

    private func putBack() {
        withAnimation(reducesMotion ? .smooth(duration: 0.25) : .bouncy) { drag = .zero }
    }

    private func give(_ answer: ExploreAnswer) {
        guard let card = model.top else { return }
        let gone = LeavingCard(card: card, answer: answer, isTurned: isTurned(card), offset: drag)
        leaving.append(gone)
        drag = .zero
        turnedBookID = nil
        let counted: Bool
        if reducesMotion {
            // The next card is there at once, under this one, which fades where it is.
            counted = model.give(answer, to: card.id)
            withAnimation(Self.fadeOut) {
                leaving[leaving.count - 1].opacity = 0
            } completion: {
                leaving.removeAll { $0.id == gone.id }
            }
        } else {
            counted = withAnimation(Self.flight) {
                leaving[leaving.count - 1].offset = answer.exit
                return model.give(answer, to: card.id)
            } completion: {
                leaving.removeAll { $0.id == gone.id }
            }
        }
        moveOn(saying: counted ? answer.announcement : nil)
    }

    private func undo() {
        turnedBookID = nil
        guard let undone = withAnimation(reducesMotion ? nil : Self.flight, model.undo) else { return }
        if !reducesMotion, leaving.contains(where: { $0.card.id == undone.bookID }) {
            // Still on its way out: it turns around where it is.
            withAnimation(Self.flight) { leaving.removeAll { $0.card.id == undone.bookID } }
        } else {
            leaving.removeAll { $0.card.id == undone.bookID }
            returning =
                reducesMotion
                ? ReturningCard(bookID: undone.bookID, fades: true, opacity: 0)
                : ReturningCard(bookID: undone.bookID, offset: undone.answer.exit)
            Task { await bringBack(undone.bookID) }
        }
        moveOn(saying: undone.answer.undoneAnnouncement)
    }

    /// Starts the undone card's way in. It has to be drawn where it went first, or there's nothing to animate from.
    private func bringBack(_ bookID: String) async {
        await FrameShown.next()
        guard returning?.bookID == bookID else { return }
        withAnimation(reducesMotion ? Self.fade : Self.flight) {
            returning?.offset = .zero
            returning?.opacity = 1
        } completion: {
            if returning?.bookID == bookID { returning = nil }
        }
    }

    /// Has VoiceOver say what happened, then moves it to the card that came up, or to "No Books left".
    private func moveOn(saying announcement: String?) {
        telling?.cancel()
        telling = Task {
            // The new card has to be on screen before VoiceOver can go there.
            await FrameShown.next()
            if let announcement { await VoiceOver.say(announcement) }
            guard !Task.isCancelled else { return }
            focus = model.content == .noBooksLeft ? .noBooksLeft : model.top.map { .front($0.id) }
        }
    }

    private func reset() {
        withAnimation { model.reset() }
    }
}

/// Where in Explore VoiceOver is sent to.
enum ExploreFocus: Hashable {
    /// The side of this Book's card.
    case front(String)
    case back(String)
    case noBooksLeft
}

/// The answer a card is getting: its colour over the card, and its name.
private struct ExploreStamp: View {
    let answer: ExploreAnswer?
    /// Moves the name back towards the middle of the screen, so it can be read on a card that's halfway off it.
    let shift: CGFloat

    var body: some View {
        if let answer {
            RoundedRectangle(cornerRadius: ExploreCardView.cornerRadius)
                .fill(answer.tint.opacity(0.35))
                .overlay {
                    Label(answer.title, systemImage: answer.systemImage)
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(answer.tint, in: .capsule)
                        .offset(x: shift)
                }
                .accessibilityHidden(true)
        }
    }
}

/// The three answers as buttons, in the places the swipes go: left, up, right.
private struct ExploreAnswerButtons: View {
    /// The answer that letting go of the card gives now.
    let lit: ExploreAnswer?
    let answer: (ExploreAnswer) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(ExploreAnswer.allCases, id: \.self) { button($0) }
        }
        .padding(.top, 10)
        .padding(.horizontal, 16)
        // From here on, holding a button shows its name large.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func button(_ answer: ExploreAnswer) -> some View {
        Button {
            self.answer(answer)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: answer.systemImage)
                    .font(.title2.bold())
                    .foregroundStyle(lit == answer ? .white : answer.tint)
                    .frame(width: 60, height: 60)
                    .background(
                        lit == answer ? answer.tint : Color(uiColor: .secondarySystemGroupedBackground), in: .circle
                    )
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    // A checkmark would make its button "Selected".
                    .accessibilityHidden(true)
                Text(answer.buttonText)
                    .font(.caption)
                    // The secondary colour is too faint for text this small on this background.
                    .foregroundStyle(.primary.opacity(0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .offset(y: answer == .alreadyListened ? -10 : 0)
        .accessibilityLabel(answer.title)
        .accessibilityInputLabels(answer.voiceControlNames)
        .accessibilityShowsLargeContentViewer {
            Label(answer.title, systemImage: answer.systemImage)
        }
    }
}
