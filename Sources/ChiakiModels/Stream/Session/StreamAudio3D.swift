/// Whether a stream carries the console's 3D audio, and the Takion version that decided it.
public struct StreamAudio3D: Equatable, Sendable {
    /// Whether 3D audio can play.
    public var available: Bool

    /// The Takion version the stream starts at.
    public var takion: UInt32

    /// Describes a stream's 3D audio.
    ///
    /// - Parameters:
    ///   - available: Whether 3D audio can play.
    ///   - takion: The Takion version the stream starts at.
    public init(available: Bool, takion: UInt32) {
        self.available = available
        self.takion = takion
    }
}
