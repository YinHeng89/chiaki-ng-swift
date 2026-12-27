import CoreGraphics

/// Where the statistics overlay shows, which the player needs to know: over the picture the system composites
/// every frame, so frames wait for the refresh even without V-Sync, and drawn into it they do not.
public enum StreamStatisticsPlacement: Equatable, Sendable {
    /// The overlay is hidden.
    case hidden

    /// The overlay is a view over the picture.
    case overPicture

    /// The player draws the overlay into the picture.
    ///
    /// - Parameters:
    ///   - image: The overlay as an image.
    ///   - frame: Where it shows, in window coordinates with the origin at the top left.
    case inPicture(CGImage, frame: CGRect)
}
