/// Where tone mapping takes an HDR stream's peak brightness from.
public enum ToneMapSource: Int, Sendable {
    /// The HDR metadata the stream sends.
    case stream = 1
    /// A common peak, while nothing brighter is measured.
    case assumed = 2
    /// The brightest the stream measured so far, above the common peak, as it sends no HDR metadata.
    case measured = 3
}
