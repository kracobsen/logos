import Domain
import Playback
import SwiftUI

/// The In Progress tab: started, unfinished Books, most recently listened first, with Want to Listen below them. A row
/// opens the Book's detail; its trailing button starts the Book's Download, or plays it once downloaded.
struct InProgressView: View {
    let model: InProgressModel
    /// Book details open through the Library (its Store and sync).
    let library: LibraryModel
    let launch: LaunchSignpost?
    @State private var opener = BookOpener()
    @Environment(DownloadsModel.self) private var downloads: DownloadsModel?

    var body: some View {
        List {
            ForEach(model.rows) { row in
                HStack(spacing: 12) {
                    Button {
                        opener.open(row.id)
                    } label: {
                        InProgressRowView(row: row)
                    }
                    .foregroundStyle(.primary)
                    Group {
                        if downloads?.isDamagedNotOnServer(row.id, isNotOnServer: row.isNotOnServer) == true {
                            // It can't be downloaded again: Book detail offers Remove Download.
                            DamagedNotOnServerLabel(compact: true)
                        } else {
                            // Starts the Download, or resumes a downloaded Book.
                            DownloadButton(bookID: row.id, size: 0, compact: true, resumes: true)
                                .buttonStyle(.borderless)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
            }
            if !model.wantToListen.isEmpty {
                Section("Want to Listen") {
                    ForEach(model.wantToListen) { row in
                        wantToListenRow(row)
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if model.rows.isEmpty, model.wantToListen.isEmpty {
                ContentUnavailableView(
                    "Nothing in progress",
                    systemImage: "play.circle",
                    description: Text(
                        """
                        Books you've started show up here, most recently listened first. \
                        So do the Books you pick in Explore.
                        """)
                )
            }
        }
        .navigationTitle("In Progress")
        .navigationDestination(item: $opener.opened) { route in
            BookDetailView(model: library.detail(for: route.bookID), onAppear: opener.detailAppeared)
        }
        .onAppear { launch?.end() }
    }

    private func wantToListenRow(_ row: WantToListenRow) -> some View {
        HStack(spacing: 12) {
            Button {
                opener.open(row.id)
            } label: {
                WantToListenRowView(row: row)
            }
            .foregroundStyle(.primary)
            // Starts the Download, or plays a downloaded Book.
            DownloadButton(bookID: row.id, size: 0, compact: true)
                .buttonStyle(.borderless)
                .frame(width: 44, height: 44)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "bookmark.slash", role: .destructive) {
                model.removeFromWantToListen(row.id)
            }
            .accessibilityLabel(WantToListenToggle.remove.title)
        }
    }
}

/// One Want to Listen row: cover, then title, author and duration on their own lines. Bounded height.
struct WantToListenRowView: View {
    let row: WantToListenRow

    var body: some View {
        HStack(spacing: 12) {
            CoverView(bookID: row.id, side: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title)
                    .font(.body)
                    .lineLimit(1)
                Group {
                    if !row.authorName.isEmpty {
                        Text(row.authorName)
                    }
                    if row.duration > 0 {
                        Text(hoursAndMinutes(row.duration))
                            .monospacedDigit()
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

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

/// One In Progress row: cover, then title, author and time left (and at the speed) on their own lines, with a thin
/// progress line. Bounded height.
struct InProgressRowView: View {
    let row: InProgressRow
    @Environment(Player.self) private var player: Player?

    var body: some View {
        HStack(spacing: 12) {
            CoverView(bookID: row.id, side: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title)
                    .font(.body)
                    .lineLimit(1)
                Group {
                    if !row.authorName.isEmpty {
                        Text(row.authorName)
                            .lineLimit(1)
                    }
                    if row.duration > 0 {
                        Text(timeLeftText(max(row.duration - row.position, 0), speed: player?.speed ?? 1))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                if row.duration > 0 {
                    ProgressView(value: min(row.position / row.duration, 1))
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A Book's progress, for its detail screen: Not started, how far in and how much is left, or Finished.
struct BookProgressSection: View {
    let model: BookProgressModel
    @Environment(Player.self) private var player: Player?

    var body: some View {
        Group {
            switch model.status {
            case .notStarted:
                Label("Not started", systemImage: "circle")
            case .inProgress(let fraction, let remaining):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: fraction)
                    let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
                    Text("\(percent) · \(timeLeftText(remaining, speed: player?.speed ?? 1))")
                        .monospacedDigit()
                }
            case .finished:
                Label("Finished", systemImage: "checkmark.circle.fill")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .task { await model.observe() }
    }
}

/// "1 hr, 5 min left (43 min)": the time left with the wall-clock time playing it takes at `speed` in parentheses,
/// or the time left alone where the speed doesn't change it.
func timeLeftText(_ seconds: TimeInterval, speed: Double) -> String {
    let left = timeLeftText(seconds)
    guard speed > 0, speed.isFinite else { return left }
    let atSpeed = hoursAndMinutes(seconds / speed)
    return atSpeed == hoursAndMinutes(seconds) ? left : "\(left) (\(atSpeed))"
}

/// "1 hr, 5 min left", at 1×.
func timeLeftText(_ seconds: TimeInterval) -> String {
    "\(hoursAndMinutes(seconds)) left"
}

/// "1 hr, 5 min".
private func hoursAndMinutes(_ seconds: TimeInterval) -> String {
    Duration.seconds(seconds.rounded())
        .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
}
