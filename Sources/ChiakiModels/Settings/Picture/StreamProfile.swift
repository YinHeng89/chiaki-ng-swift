import Foundation

/// The resolution, frame rate, bitrate and upscale a stream asks for.
public struct StreamProfile: Codable, Equatable, Sendable {
    /// The supported vertical resolutions.
    public static let heights = [720, 1080]

    /// The supported frame rates.
    public static let frameRates = [30, 60]

    /// The supported console bitrates in megabits per second. The top of the range sends each frame faster on a
    /// fast wired network, but many networks cannot carry it, so the defaults stay far below.
    public static let bitrateRange = 2...250

    /// The supported cloud bitrates in megabits per second.
    public static let cloudBitrateRange = 2...100

    /// The highest bitrate a 30 fps stream asks for, in megabits per second. A console ends a 30 fps session with
    /// more data per frame than this within seconds, while 60 fps carries the whole range.
    public static let thirtyFPSBitrateLimit = 100

    /// The bitrates a stream at a frame rate can ask for, in megabits per second.
    ///
    /// - Parameters:
    ///   - range: The bitrates the stream's target supports.
    ///   - fps: The stream's frame rate.
    /// - Returns: The range, lowered to ``thirtyFPSBitrateLimit`` at 30 fps.
    public static func bitrates(_ range: ClosedRange<Int>, at fps: Int) -> ClosedRange<Int> {
        guard fps == 30 else {
            return range
        }
        return range.lowerBound...max(range.lowerBound, min(range.upperBound, thirtyFPSBitrateLimit))
    }

    /// The profile remote streams start with.
    public static let remoteDefault = StreamProfile(
        height: 720,
        fps: 60,
        bitrateMbps: 15,
        upscaledOutput: .fullHD
    )

    /// The bitrate chosen when ``automaticBitrate`` is on.
    ///
    /// - Parameter height: The vertical resolution.
    /// - Returns: The bitrate in megabits per second.
    public static func automaticBitrateMbps(height: Int) -> Int {
        height <= 720
            ? 10
            : 15
    }

    /// The vertical resolution.
    public var height: Int

    /// The frame rate.
    public var fps: Int

    /// The bitrate in megabits per second used when ``automaticBitrate`` is off.
    public var bitrateMbps: Int

    /// Whether the bitrate follows the resolution.
    public var automaticBitrate: Bool

    /// The resolution video is upscaled to.
    public var upscaledOutput: UpscaledOutput

    /// The bitrate the stream requests: the manual one is kept as chosen, and lowered only here at 30 fps, so going
    /// back to 60 finds it again.
    public var effectiveBitrateMbps: Int {
        automaticBitrate
            ? Self.automaticBitrateMbps(height: height)
            : min(bitrateMbps, Self.bitrates(Self.bitrateRange, at: fps).upperBound)
    }

    /// Creates a profile, raising retired heights to 720, capping the bitrate and fitting the upscale.
    ///
    /// - Parameters:
    ///   - height: The vertical resolution.
    ///   - fps: The frame rate.
    ///   - bitrateMbps: The manual bitrate.
    ///   - automaticBitrate: Whether the bitrate follows the resolution.
    ///   - upscaledOutput: The upscale.
    public init(
        height: Int = 1080,
        fps: Int = 60,
        bitrateMbps: Int = 30,
        automaticBitrate: Bool = true,
        upscaledOutput: UpscaledOutput = .fourK
    ) {
        self.height = [360, 540].contains(height)
            ? 720
            : height
        self.fps = fps
        self.bitrateMbps = min(bitrateMbps, Self.bitrateRange.upperBound)
        self.automaticBitrate = automaticBitrate
        self.upscaledOutput = upscaledOutput.compatible(with: self.height)
    }

    /// Decodes a profile, defaulting anything missing.
    ///
    /// - Parameter decoder: The decoder holding the stored profile.
    /// - Throws: `DecodingError` when a stored value has the wrong type.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            height: try values.decodeIfPresent(Int.self, forKey: .height) ?? 1080,
            fps: try values.decodeIfPresent(Int.self, forKey: .fps) ?? 60,
            bitrateMbps: try values.decodeIfPresent(Int.self, forKey: .bitrateMbps) ?? 30,
            automaticBitrate: try values.decodeIfPresent(Bool.self, forKey: .automaticBitrate) ?? true,
            upscaledOutput: try values.decodeIfPresent(UpscaledOutput.self, forKey: .upscaledOutput) ?? .fourK
        )
    }

    /// The profile with its upscale fitted to its height.
    ///
    /// - Returns: The normalised profile.
    public func normalized() -> Self {
        var value = self
        value.upscaledOutput = upscaledOutput.compatible(with: height)
        return value
    }

    /// Checks every value against what streams support.
    ///
    /// - Returns: The profile unchanged.
    /// - Throws: ``PictureSettingsError/invalid`` when a value is unsupported.
    public func validated() throws -> Self {
        guard Self.heights.contains(height), Self.frameRates.contains(fps),
              Self.bitrateRange.contains(bitrateMbps),
              UpscaledOutput.available(for: height).contains(upscaledOutput)
        else {
            throw PictureSettingsError.invalid
        }
        return self
    }
}
