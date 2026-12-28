import SwiftUI

/// Book detail's bookmark icon beside the Finished icon: adds the Book to Want to Listen or takes it off.
struct WantToListenButton: View {
    let model: BookDetailModel

    var body: some View {
        if let toggle = model.wantToListenToggle {
            Button {
                model.toggleWantToListen()
            } label: {
                // As wide as the Finished icon, so the two circles are the same size.
                Image(systemName: "checkmark.circle")
                    .hidden()
                    .overlay {
                        Image(systemName: toggle.systemImage)
                            .contentTransition(.symbolEffect(.replace))
                    }
            }
            .bookDetailIcon()
            .accessibilityLabel(toggle.title)
        }
    }
}
