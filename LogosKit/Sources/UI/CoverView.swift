import SwiftUI
import UIKit

/// A Book's cover, at a fixed size: a solid placeholder until the downscaled image is ready, so rows never jump.
///
/// Decoding happens off the main thread (``CoverImages``); a cover already decoded at this size shows in the first
/// frame. Reads ``CoverImages`` from the environment; without one it's just the placeholder. Use it in rows
/// (`side: 48`), on Book detail (`side: 240` or so) and on the player sheet (`side: 300`, all 900 px of the file at 3×).
struct CoverView: View {
    let bookID: String
    /// The width and height in points.
    let side: CGFloat
    var cornerRadius: CGFloat = 6

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        CoverImage(bookID: bookID, maxPixelSize: Int((side * displayScale).rounded(.up))) { image in
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color(uiColor: .systemGray5))
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .accessibilityHidden(true)
        }
    }
}

/// Decodes a Book's cover and follows its version. `content` gets the image, or `nil` until it's ready (or for good,
/// when the Book has no cover). One that's already decoded at this size is there in the first frame.
struct CoverImage<Content: View>: View {
    let bookID: String
    /// The longer side, in pixels.
    let maxPixelSize: Int
    @ViewBuilder let content: (UIImage?) -> Content

    @Environment(CoverImages.self) private var images: CoverImages?
    @State private var decoded: Decoded?

    /// Which Book the image is of: the player's view stays while its Book changes.
    private struct Decoded {
        let bookID: String
        let image: UIImage?
    }

    private struct Source: Hashable {
        let bookID: String
        let version: Int64?
    }

    var body: some View {
        let version = images?.version(ofBook: bookID)
        let image = decoded?.bookID == bookID ? decoded?.image : nil
        content(
            version == nil ? nil : (image ?? images?.cachedImage(forBook: bookID, maxPixelSize: maxPixelSize))
        )
        .task(id: Source(bookID: bookID, version: version)) {
            guard let images, let version else {
                decoded = nil
                return
            }
            let image = await images.image(forBook: bookID, version: version, maxPixelSize: maxPixelSize)
            guard !Task.isCancelled else { return }
            decoded = Decoded(bookID: bookID, image: image)
        }
    }
}
