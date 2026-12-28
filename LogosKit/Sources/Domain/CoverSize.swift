/// The size the Books' covers are kept at: one file per Book, for every place that shows it.
public enum CoverSize {
    /// In pixels: enough for the player sheet at 3×, downscaled for rows. The Server scales smaller originals up to it.
    /// Another width takes a migration that has every cover fetched again.
    public static let width = 900
}
