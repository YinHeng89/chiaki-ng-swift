import Foundation

/// The renderer's, decoder's, transport's and audio's statistics for a live stream, decoded once from the
/// player.
///
/// Counters accumulate from the start of the stream. A value the player did not report reads as zero or
/// `false`, except ``frameGenerationGenerated``, which is `nil` while frame generation is not running.
public struct RenderStatistics: Equatable, Sendable {
    /// Video units received.
    public var received = 0
    /// Video bytes received.
    public var bytes = 0
    /// Video frames lost.
    public var lost = 0
    /// Frames shown after being pointed at an older reference picture because their own was lost.
    public var recovered = 0
    /// Frames the decoder failed.
    public var decoderFailures = 0
    /// Decoded surfaces handed to the renderer.
    public var surfaces = 0
    /// Whether the core reports transport diagnostics.
    public var coreDiagnosticsAvailable = false
    /// Video units the core received.
    public var coreVideoUnits = 0
    /// Packets the core rejected.
    public var coreRejectedPackets = 0
    /// Packets that failed authentication.
    public var coreCryptoRejections = 0
    /// Frames the core assembled.
    public var coreAssembledVideo = 0
    /// Frames rejected while waiting for a keyframe.
    public var coreDependencyRejections = 0
    /// Frames the core could not assemble.
    public var coreAssemblyRejections = 0
    /// Frames the core completed from FEC parity units.
    public var coreFecRepaired = 0
    /// Video units that arrived too late.
    public var coreVideoStale = 0
    /// Video units that only carried metadata.
    public var coreVideoMetadata = 0
    /// Duplicate video units.
    public var coreVideoDuplicate = 0
    /// Malformed video units.
    public var coreVideoInvalid = 0
    /// The Takion protocol version.
    public var takionVersion = 0
    /// Whether ``takionVersion`` is known.
    public var takionVersionKnown = false
    /// Whether the round trip time is measured.
    public var rttPresent = false
    /// The smoothed round trip time in microseconds.
    public var rttSmoothedMicroseconds = 0.0
    /// The round trip time's variation in microseconds.
    public var rttVariationMicroseconds = 0.0
    /// The round trip samples taken during the stream.
    public var rttSamples = 0
    /// The 99th percentile of the stream's latest round trips, in microseconds.
    public var rttP99Microseconds = 0.0
    /// The largest round trip of the last ten seconds, in microseconds; 0 when none arrived in that time.
    public var rttRecentMaxMicroseconds = 0.0
    /// Whether the console reports extension metrics.
    public var extensionPresent = false
    /// The jitter the console reports, in microseconds.
    public var extensionJitterMicroseconds = 0.0
    /// The packets the console reports lost.
    public var extensionLost = 0
    /// The loss ratio the console reports, from 0 to 1.
    public var extensionLossRatio = 0.0
    /// Whether the core measures video metrics.
    public var videoMetricsPresent = false
    /// The video throughput in bits per second.
    public var videoThroughputBPS = 0.0
    /// The video loss ratio, from 0 to 1.
    public var videoLossRatio = 0.0
    /// How long a video frame takes to arrive, in microseconds.
    public var videoTransferTimeMicroseconds = 0.0
    /// Whether packets carry a type of service marking.
    public var tosPresent = false
    /// Whether the last packet carried a type of service marking.
    public var tosLastPresent = false
    /// The last packet's DSCP value.
    public var tosLastDSCP = 0
    /// The last packet's ECN value.
    public var tosLastECN = 0
    /// Keyframes requested from the console.
    public var keyframeRequests = 0
    /// Packets the core received.
    public var corePacketsReceived = 0
    /// Packets skipped while reordering.
    public var coreReorderSkipped = 0
    /// Packets dropped while reordering.
    public var coreReorderDropped = 0
    /// Events the core dropped internally.
    public var coreDroppedPosts = 0
    /// Packets the core could not send.
    public var coreSendDropped = 0
    /// Errors in the core's network loop.
    public var coreLoopErrors = 0
    /// Whether the console reported the stream it granted.
    public var grantedPresent = false
    /// The granted height.
    public var grantedHeight = 0
    /// The granted frame rate.
    public var grantedFPS = 0
    /// The granted bitrate in kbps.
    public var grantedBitrate = 0
    /// Audio frames dropped because the playback buffer was full.
    public var audioDroppedFrames = 0
    /// Audio frames decoded and handed to playback.
    public var audioPushedFrames = 0
    /// Video frames whose hand-off from the core's session thread took 8 ms or more.
    public var deliverySlowVideo = 0
    /// Audio packets whose hand-off from the core's session thread, decoding included, took 8 ms or more.
    public var deliverySlowAudio = 0
    /// Times the core's session thread delivered no media for 50 ms or more.
    public var deliveryGaps = 0
    /// The longest video hand-off so far, in microseconds.
    public var deliveryLongestVideoMicroseconds = 0
    /// The longest audio hand-off so far, decoding included, in microseconds.
    public var deliveryLongestAudioMicroseconds = 0
    /// The longest time so far without media from the core's session thread, in microseconds.
    public var deliveryLongestGapMicroseconds = 0
    /// Times playback skipped ahead to its target delay after the buffer stayed too full.
    public var audioTrims = 0
    /// Audio frames skipped to bring playback back to its target delay.
    public var audioTrimmedFrames = 0
    /// Times audio ran out.
    public var audioUnderruns = 0
    /// Times audio overflowed.
    public var audioOverflows = 0
    /// Audio frames buffered for playback.
    public var audioBufferedFrames = 0
    /// The most audio frames ever buffered.
    public var audioMaximumBufferedFrames = 0
    /// The playback channels.
    public var audioChannels = 0
    /// The playback sample rate.
    public var audioSampleRate = 0
    /// The channels the console sends.
    public var audioReceivedChannels = 0
    /// The sample rate the console sends.
    public var audioReceivedSampleRate = 0
    /// The received channels that carry sound.
    public var audioReceivedActiveChannels = 0
    /// Audio frames concealed after a loss.
    public var audioConcealmentFrames = 0
    /// The audio output's state.
    public var audioState = 0
    /// Times the audio output device failed.
    public var audioDeviceFailures = 0
    /// The requested height.
    public var requestedHeight = 0
    /// The requested frame rate.
    public var requestedFPS = 0
    /// The requested bitrate in kbps.
    public var requestedBitrate = 0
    /// Whether HEVC was requested.
    public var requestedHEVC = false
    /// Whether HDR was requested.
    public var requestedHDR = false
    /// The route the stream takes, as the player's route value.
    public var route = 0
    /// The console the route reaches, as the player's console value.
    public var routeConsole = 0
    /// Seconds since the stream started.
    public var streamSeconds = 0.0
    /// Frames generated by frame generation, or `nil` while it is not running.
    public var frameGenerationGenerated: Int?
    /// Whether this device can generate frames, or `nil` while frame generation is off.
    public var frameGenerationSupported: Bool?
    /// Decoded frames frame generation passed on without generating one before them.
    public var frameGenerationBypassed = 0
    /// Frames frame generation failed to generate.
    public var frameGenerationFailures = 0
    /// Interpolations frame generation ran.
    public var frameGenerationProcessed = 0
    /// Microseconds those interpolations took in all.
    public var frameGenerationMicroseconds = 0
    /// Interpolations that took longer than a source frame, whose next frame was passed on.
    public var frameGenerationSlow = 0
    /// Generated frames that finished too late to show, after a newer decoded frame.
    public var frameGenerationLate = 0
    /// Times frame generation stepped down for the rest of the stream, to fewer frames between or to the stream's
    /// rate, because interpolations kept taking too long.
    public var frameGenerationStepDowns = 0
    /// The last reason frame generation did not generate a frame, or `nil` while none came up.
    public var frameGenerationProblem: String?
    /// Frames generated by frame generation, counting none while it is not running.
    public var frameGenerationGeneratedCount: Int {
        frameGenerationGenerated ?? 0
    }
    /// Frames submitted to the renderer.
    public var submitted = 0
    /// Frames the renderer completed.
    public var completed = 0
    /// Frames the renderer rejected.
    public var rejected = 0
    /// Frames rejected because no drawable was free.
    public var noDrawable = 0
    /// Generated frames dropped.
    public var generatedDrops = 0
    /// Frames replaced by a newer one before presentation.
    public var replacedFrames = 0
    /// Display refreshes with no new frame.
    public var idleTicks = 0
    /// Display refreshes delivered while frames are paced, at the rate the system lets the screen refresh.
    public var refreshTicks = 0
    /// The time those refreshes spanned, in microseconds, leaving out time the display link was stopped.
    public var refreshTickMicroseconds = 0
    /// The refresh rate the display link asked for at each of those refreshes times its gap in microseconds,
    /// summed.
    public var requestedTickRates = 0
    /// Presentation deadlines missed.
    public var deadlineMisses = 0
    /// How long decoded frames took to reach the screen over the last run of 300 presented frames.
    public var presentTiming = PresentTiming()
    /// The last GPU error, or `0`.
    public var gpuError = 0
    /// Whether the picture is upscaled.
    public var spatialUpscaling = false
    /// Whether the neural upscaler runs.
    public var advancedSpatial = false
    /// Whether the neural upscaler fell back for the frame budget.
    public var advancedBudgetFallback = false
    /// The decoded width.
    public var sourceWidth = 0
    /// The decoded height.
    public var sourceHeight = 0
    /// The rendered width.
    public var outputWidth = 0
    /// The rendered height.
    public var outputHeight = 0
    /// Whether the video is 10-bit.
    public var tenBit = false
    /// Whether the video uses the PQ transfer function.
    public var perceptualQuantizer = false
    /// Whether the video uses BT.2020 primaries.
    public var bt2020 = false
    /// Whether the layer presents in HDR.
    public var layerHDR = false
    /// Where tone mapping takes the content's peak from, as a `ToneMapSource` raw value; 0 outside HDR.
    public var toneMapSource = 0
    /// HDR metadata found in the stream: 1 its mastering display, 2 its content light level, as SEI messages;
    /// 4 when the decoder attached it to the frames itself.
    public var streamHDRMetadata = 0
    /// The types of the SEI messages the stream carried before its pictures, such as 137 for the mastering
    /// display and 144 for the content light level, to tell what it sends.
    public var seiTypes: [Int] = []
    /// The content's peak brightness in nits.
    public var contentPeakNits = 0.0
    /// The HDR luminance in nits drawn at standard dynamic range white.
    public var referenceWhiteNits = PictureAdjustments.referenceWhiteNits
    /// The GPU time per frame in milliseconds.
    public var gpuMilliseconds = 0.0
    /// The presentation frame rate.
    public var presentationFrameRate = 0
    /// When frames reach the screen.
    public var presentation = PresentationTiming.synced
    /// Whether the statistics show over the picture, so the system composites every frame and frames wait for the
    /// refresh even without V-Sync.
    public var statisticsOverPicture = false
    /// Whether a Mac shows the picture in a window rather than full screen, so the system composites every frame.
    public var windowed = false
    /// Windows shown over the picture, by app or kind and level, which make the system composite every frame and
    /// can hold the screen at a slower rate; `nil` when not looked at.
    public var windowsAboveStream: [String]?
    /// Whether Low Power Mode is on, which can hold a ProMotion screen at 60 Hz.
    public var lowPowerMode = false
    /// How warm the device runs: nominal, fair, serious or critical; the warmer, the more the system slows it.
    public var thermalState = ""
    /// The display's maximum refresh rate.
    public var displayMaximumFPS = 0
    /// The display's current EDR headroom.
    public var displayMaximumEDR = 0.0

    /// The headroom tone mapping fills, where 1 is SDR white: all the screen shows now, or what a reference display
    /// reproduces without tone mapping of its own.
    public var toneMapHeadroom = 0.0
    /// The EDR headroom the display could reach, which can exceed ``displayMaximumEDR`` while macOS
    /// holds headroom back.
    public var displayPotentialEDR = 0.0
    /// The light levels measured in the picture.
    public var light = StreamLightLevels()
    /// The measurements a PS5 cloud server reports, or `nil` when the server reports none.
    public var server: CloudServerStatistics?

    /// Creates statistics with every value zero.
    public init() {}
}

/// The measurements a PS5 cloud server reports about the stream it sends.
public struct CloudServerStatistics: Equatable, Sendable {
    /// The downstream bandwidth the server sees available, in kbps; zero when it did not say.
    public var availableDownKbps = 0

    /// The downstream bandwidth the stream uses, in kbps.
    public var usedDownKbps = 0

    /// The upstream bandwidth the stream uses, in kbps.
    public var usedUpKbps = 0

    /// The round trip time the server measures, in milliseconds.
    public var roundTripMilliseconds = 0

    /// The downstream loss, in percent.
    public var lossPercent = 0.0

    /// The upstream loss, in percent.
    public var upstreamLossPercent = 0.0

    /// The audio channels the server sends.
    public var audioChannels = 0

    /// The width of the picture the server sends.
    public var width = 0

    /// The height of the picture the server sends.
    public var height = 0

    /// The frames the server reports as corrupt.
    public var corruptFrames = 0

    /// Creates measurements with every value zero.
    public init() {}
}

/// The light levels the renderer measures in the picture while stream diagnostics or a video analysis show.
///
/// Each measurement window starts fresh when measuring is switched on or the picture's dynamic range
/// changes; the maximums cover the whole window.
public struct StreamLightLevels: Equatable, Sendable {
    /// The frames measured in this window.
    public var measurements = 0

    /// How long this window has measured, in seconds.
    public var seconds = 0.0

    /// The brightest pixel of the last measured frame, in nits.
    public var peakNits = 0.0

    /// The average brightness of the last measured frame, in nits.
    public var averageNits = 0.0

    /// The share of the last measured frame above SDR white, in percent.
    public var abovePercent = 0.0

    /// The brightest pixel of the window, in nits.
    public var maxCLL = 0.0

    /// The brightest channel the picture sends to the screen in the last measured frame, after tone mapping, where 1 is
    /// SDR white.
    public var outputPeak = 0.0

    /// The brightest channel the picture sends to the screen in the window, where 1 is SDR white.
    public var maxOutput = 0.0

    /// The luminance the picture sends to the screen at the brightness marker, where 1 is SDR white.
    public var markerOutput = 0.0

    /// The output peak of the last measured frame as a share of the headroom tone mapping filled for it, in percent.
    public var outputShare = 0.0

    /// The highest output peak of the window as a share of the headroom tone mapping filled for it, in percent.
    public var maxOutputShare = 0.0

    /// The brightest frame average of the window, in nits.
    public var maxFALL = 0.0

    /// The largest share of a frame above SDR white in the window, in percent.
    public var sessionAbovePercent = 0.0

    /// The largest share of a frame near SDR white in the window, in percent.
    public var sessionNearWhitePercent = 0.0

    /// The brightness under the marker, in nits.
    public var markerNits = 0.0

    /// Whether the marker follows the pointer rather than a placed point.
    public var markerFollowsPointer = false

    /// Whether the marker shows.
    public var markerVisible = false

    /// Creates levels with nothing measured.
    public init() {}
}

/// How long decoded frames took to reach the screen over one run of 300 presented frames, from the frame
/// reaching the surface to the drawable's presented time, and how far apart the presentations landed.
public struct PresentTiming: Equatable, Sendable {
    /// Counts up with each finished run; `0` until the first one.
    public var sequence: UInt64 = 0
    /// The mean time, in milliseconds.
    public var meanMilliseconds = 0.0
    /// The 95th percentile, in milliseconds.
    public var p95Milliseconds = 0.0
    /// The fastest frame, in milliseconds.
    public var bestMilliseconds = 0.0
    /// Gaps between presentations near 8, 17, 25 and 33 or more milliseconds, between frames showing a new picture.
    public var intervals = [0, 0, 0, 0]
    /// Shown pictures left out of the intervals for repeating the one before, as every second one does when a
    /// 60 fps stream carries a 30 fps game.
    public var repeats = 0
    /// The shortest step between any two frames reaching the screen one after the other, in milliseconds: with
    /// V-Sync, how often the screen refreshed at most, or a multiple of it when no two frames came a refresh
    /// apart; `0` when none.
    public var shortestStepMilliseconds = 0.0
    /// The most refreshes a second the screen can show, for comparing the shortest step with; `0` when unknown.
    public var screenMaximumFPS = 0
    /// Mean milliseconds queued, waiting for the render queue, waiting for the GPU, on the GPU, and from the GPU
    /// finishing to the screen, then from the display tick to the time it asked the frame to be on screen.
    public var stages = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    /// The mean time from a decoded frame reaching the player to the first frame showing its motion on screen:
    /// a generated frame while frames are generated, the frame itself otherwise; `0` when not measured.
    public var firstMotionMeanMilliseconds = 0.0
    /// The 95th percentile of the time to the first frame showing a decoded frame's motion.
    public var firstMotionP95Milliseconds = 0.0

    /// Creates an empty measurement.
    public init() {}

    /// The log text, in the form "arrival to screen mean 30.2 p95 48.4 best 19.1 ms; intervals 8/17/25/33+ ms:
    /// 0/299/0/1", with how many repeated pictures were left out of the intervals when any were, then the
    /// stages; how far ahead refresh ticks aimed is left out when frames had no ticks.
    public var summary: String {
        let left = repeats > 0
            ? " (\(repeats) repeated pictures left out)"
            : ""
        let text = String(
            format: "arrival to screen mean %.1f p95 %.1f best %.1f ms; intervals 8/17/25/33+ ms: %@%@; "
                + "stages queued %.1f, render queue %.1f, GPU wait %.1f, GPU %.1f, to screen %.1f ms",
            meanMilliseconds, p95Milliseconds, bestMilliseconds,
            intervals.map(String.init).joined(separator: "/"), left,
            stages[0], stages[1], stages[2], stages[3], stages[4]
        )
        let ticked = stages[5] > 0
            ? text + String(format: ", tick to target %.1f ms", stages[5])
            : text
        let ticks = shortestStepMilliseconds > 0
            ? ticked + String(format: "; shortest step on screen %.1f ms", shortestStepMilliseconds) + (
                screenMaximumFPS > 0
                    ? " (screen up to \(screenMaximumFPS) Hz)"
                    : ""
            )
            : ticked
        return firstMotionMeanMilliseconds > 0
            ? ticks + String(
                format: "; first motion mean %.1f p95 %.1f ms",
                firstMotionMeanMilliseconds, firstMotionP95Milliseconds
            )
            : ticks
    }
}
