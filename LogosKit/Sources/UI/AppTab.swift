/// The five tabs of the shell, the most an iPhone's tab bar shows. There's no separate Search tab: search lives in
/// Library.
public enum AppTab: Hashable, CaseIterable, Sendable {
    case inProgress
    case library
    case series
    case downloaded
    case explore

    public var title: String {
        switch self {
        case .inProgress: "In Progress"
        case .library: "Library"
        case .series: "Series"
        case .downloaded: "Downloaded"
        case .explore: "Explore"
        }
    }

    var systemImage: String {
        switch self {
        case .inProgress: "play.circle"
        case .library: "books.vertical"
        case .series: "square.stack"
        case .downloaded: "arrow.down.circle"
        case .explore: "sparkle.magnifyingglass"
        }
    }
}
