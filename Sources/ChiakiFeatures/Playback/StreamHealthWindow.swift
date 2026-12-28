import ChiakiModels
import Foundation
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// Accumulates main-thread stalls, rumble updates, controller input delay and audio counter growth over five
/// second windows for the stream health log.
public struct StreamHealthWindow {
    /// Log line produced at the end of a health window.
    public struct Report: Equatable {
        /// Level to log at, raised to info when audio or video problems or a main-thread stall occurred.
        public let level: LogLevel
        /// Summary of the window's stall, audio, rumble, input delay and controller figures.
        public let message: String

        /// Creates a report.
        ///
        /// - Parameters:
        ///   - level: Level to log at, raised to info when audio or video problems or a main-thread stall occurred.
        ///   - message: Summary of the window's stall, audio, rumble, input delay and controller figures.
        public init(level: LogLevel, message: String) {
            self.level = level
            self.message = message
        }
    }

    /// Length of a health window in seconds.
    public static let interval: TimeInterval = 5
    /// Gap between polls, in seconds, that counts as a main-thread stall.
    public static let stallThreshold: TimeInterval = 0.1
    private static var audioProblems: [KeyPath<RenderStatistics, Int>] {
        [\.audioUnderruns, \.audioOverflows, \.audioDroppedFrames, \.audioTrims, \.audioTrimmedFrames]
    }

    private static var audioCounters: [KeyPath<RenderStatistics, Int>] {
        audioProblems + [\.audioPushedFrames]
    }

    private static var videoProblems: [KeyPath<RenderStatistics, Int>] {
        [\.rejected, \.noDrawable, \.deadlineMisses, \.decoderFailures]
    }

    private static var counters: [KeyPath<RenderStatistics, Int>] {
        audioCounters + videoProblems + [
            \.coreAssembledVideo,
            \.submitted,
            \.completed,
            \.replacedFrames,
            \.idleTicks,
            \.refreshTicks,
            \.refreshTickMicroseconds,
            \.requestedTickRates,
            \.deliverySlowVideo,
            \.deliverySlowAudio,
            \.deliveryGaps,
            \.frameGenerationGeneratedCount,
            \.frameGenerationBypassed,
            \.frameGenerationFailures,
            \.generatedDrops,
            \.frameGenerationProcessed,
            \.frameGenerationMicroseconds,
            \.frameGenerationSlow,
            \.frameGenerationLate,
            \.frameGenerationStepDowns
        ]
    }

    private var windowStart: TimeInterval?
    private var reportedTiming: UInt64 = 0
    private var lastPoll: TimeInterval?
    private var longestGap: TimeInterval = 0
    private var rumbleUpdates = 0
    private var inputBatches = 0
    private var inputDelayTotal: UInt64 = 0
    private var inputDelayWorst: UInt64 = 0
    private var previous: [KeyPath<RenderStatistics, Int>: Int] = [:]

    /// Creates a stream health window.
    public init() {
    }

    /// Records a poll at the given uptime and tracks the longest gap since the previous poll.
    ///
    /// - Parameter now: The current system uptime in seconds.
    /// - Returns: `true` when the current window has lasted at least `interval` and a report is due.
    public mutating func poll(at now: TimeInterval) -> Bool {
        if let lastPoll, now > lastPoll {
            longestGap = max(longestGap, now - lastPoll)
        }
        lastPoll = now
        guard let windowStart else {
            self.windowStart = now
            return false
        }
        return now - windowStart >= Self.interval
    }

    /// Forgets the last poll time so the gap while the application is inactive does not count as a stall.
    public mutating func pause() {
        lastPoll = nil
    }

    /// Counts one rumble update sent to the controller in the current window.
    public mutating func rumbleSent() {
        rumbleUpdates += 1
    }

    /// Records one input batch and the delay from SDL to the stream, ignoring delays of ten seconds or more.
    ///
    /// - Parameter delay: The delay in microseconds.
    public mutating func inputSent(delayMicroseconds delay: UInt64) {
        guard delay < 10_000_000 else {
            return
        }
        inputBatches += 1
        inputDelayTotal += delay
        inputDelayWorst = max(inputDelayWorst, delay)
    }

    private var inputDelaySummary: String {
        guard inputBatches > 0 else {
            return "no controller input sent"
        }
        let average = Double(inputDelayTotal) / Double(inputBatches) / 1000
        let worst = Double(inputDelayWorst) / 1000
        return String(
            format: "input reached the stream %.1f ms after SDL on average, %.1f ms at worst (%d batches)",
            average, worst, inputBatches
        )
    }

    /// How frames reach the screen, with the rate refresh ticks really came at while they are paced.
    ///
    /// - Parameters:
    ///   - stats: The statistics now.
    ///   - refreshes: The refresh ticks delivered in the window.
    private func presentation(_ stats: RenderStatistics, refreshes: Refreshes) -> String {
        if stats.presentation == .paced {
            return "\(stats.presentation.logDescription) at \(stats.presentationFrameRate) fps"
                + measuredRefresh(refreshes) + overPictureNote(stats)
        }
        return stats.presentation.logDescription + overPictureNote(stats)
    }

    /// The rate refresh ticks really came at against the rate asked for: lower when the system holds the screen
    /// below it, as under a banner or in Low Power Mode, or when slow drawing leaves no drawable free; nothing
    /// when no tick was counted.
    private func measuredRefresh(_ refreshes: Refreshes) -> String {
        guard refreshes.ticks > 0, refreshes.seconds > 0 else {
            return ""
        }
        let measured = Int((Double(refreshes.ticks) / refreshes.seconds).rounded())
        let requested = Int((Double(refreshes.requestedRates) / (refreshes.seconds * 1_000_000)).rounded())
        return ", ticks at \(measured) of \(requested) Hz asked for"
    }

    /// The refresh ticks delivered in a window: how many, the seconds they spanned and the rates asked for,
    /// each times its tick's gap in microseconds, summed.
    private struct Refreshes {
        var ticks: Int
        var seconds: TimeInterval
        var requestedRates: Int
    }

    /// Says when the statistics show over the picture, which makes the system composite every frame, so the
    /// times read higher than the stream's own.
    private func overPictureNote(_ stats: RenderStatistics) -> String {
        let windowed = stats.windowed
            ? " (in a window, so the system composites every frame: the times below read one to two refreshes "
                + "higher than in full screen)"
            : ""
        guard stats.statisticsOverPicture else {
            return windowed
        }
        if stats.windowed {
            return windowed
        }
        return stats.presentation == .immediate
            ? " (statistics over the picture, so the system composites every frame and they still wait for the "
                + "refresh: the times below read about 10 ms higher than without them)"
            : " (statistics over the picture, so the system composites every frame: the times below read a few "
                + "milliseconds higher than without them)"
    }

    /// Where tone mapping took an HDR stream's peak from, and what HDR metadata the stream carried, or nothing
    /// outside HDR.
    private func hdrPeak(_ stats: RenderStatistics) -> String {
        guard stats.perceptualQuantizer, let source = ToneMapSource(rawValue: stats.toneMapSource) else {
            return ""
        }
        let peak = Int(stats.contentPeakNits.rounded())
        var found: [String] = []
        if stats.streamHDRMetadata & 1 != 0 {
            found.append("mastering display")
        }
        if stats.streamHDRMetadata & 2 != 0 {
            found.append("content light level")
        }
        // Where it came from: the SEI messages the app reads, and what the decoder attached
        var sources: [String] = []
        if !found.isEmpty {
            sources.append("read from its SEI messages")
        }
        if stats.streamHDRMetadata & 4 != 0 {
            sources.append("attached by the decoder")
        }
        let types = stats.seiTypes.isEmpty
            ? "no SEI messages"
            : "SEI message types " + stats.seiTypes.map(String.init).joined(separator: ", ")
        let kinds = found.isEmpty
            ? ""
            : ": " + found.joined(separator: " and ")
        let metadata = sources.isEmpty
            ? "no HDR metadata in the stream, \(types)"
            : "HDR metadata in the stream\(kinds), " + sources.joined(separator: " and ")
        switch source {
        case .stream:
            return "; HDR peak \(peak) nits from the stream (\(metadata))"
        case .measured:
            return "; HDR peak \(peak) nits, the brightest measured leaving out stray pixels (\(metadata))"
        case .assumed:
            return "; HDR peak \(peak) nits assumed, as nothing brighter was measured (\(metadata))"
        }
    }

    /// How long interpolations took in the last window, or nothing when none ran.
    private func interpolationTime(_ growth: [KeyPath<RenderStatistics, Int>: Int]) -> String {
        let processed = growth[\.frameGenerationProcessed] ?? 0
        guard processed > 0 else {
            return ""
        }
        let average = Double(growth[\.frameGenerationMicroseconds] ?? 0) / Double(processed) / 1000
        return String(format: ", interpolation %.1f ms on average", average)
            + ", \(growth[\.frameGenerationSlow] ?? 0) of \(processed) slower than a frame"
    }

    /// Describes what can hold the screen at a slower rate: Low Power Mode, how warm the device runs and windows
    /// over the picture, or nothing when they were not looked at.
    private func device(_ stats: RenderStatistics) -> String {
        guard let windows = stats.windowsAboveStream else {
            return ""
        }
        let above = windows.isEmpty
            ? "none"
            : windows.joined(separator: ", ")
        let lowPower = stats.lowPowerMode
            ? "on"
            : "off"
        return "; Low Power Mode \(lowPower), thermal state \(stats.thermalState), windows over the picture: \(above)"
    }

    /// Describes frame generation's last window, or nothing while it is off.
    private func frameGeneration(_ stats: RenderStatistics,
                                 growth: [KeyPath<RenderStatistics, Int>: Int]) -> String {
        guard let supported = stats.frameGenerationSupported else {
            return ""
        }
        return "; frame generation "
            + (supported
                ? "supported"
                : "not supported on this device, so frames are shown at the stream's rate")
                + ", generated +\(growth[\.frameGenerationGeneratedCount] ?? 0), "
                + "passed on +\(growth[\.frameGenerationBypassed] ?? 0), "
                + "failed +\(growth[\.frameGenerationFailures] ?? 0), "
                + "dropped by the screen +\(growth[\.generatedDrops] ?? 0), "
                + "too late +\(growth[\.frameGenerationLate] ?? 0), "
                + "stepped down +\(growth[\.frameGenerationStepDowns] ?? 0)"
                + interpolationTime(growth)
                + (stats.frameGenerationProblem.map { ", last problem: \($0)" } ?? "")
    }

    /// Summarises the window and starts the next one.
    ///
    /// - Parameters:
    ///   - stats: The player's statistics now.
    ///   - controller: Describes player one's controller.
    ///   - now: The current system uptime.
    /// - Returns: The report, at info level when audio or video problems grew or the main thread stalled.
    public mutating func report(_ stats: RenderStatistics, controller: String,
                                at now: TimeInterval) -> Report {
        let growth = Dictionary(uniqueKeysWithValues: Self.counters.map { key in
            (key, max(0, stats[keyPath: key] - previous[key, default: stats[keyPath: key]]))
        })
        for key in Self.counters {
            previous[key] = stats[keyPath: key]
        }
        let refreshes = Refreshes(
            ticks: growth[\.refreshTicks] ?? 0,
            seconds: Double(growth[\.refreshTickMicroseconds] ?? 0) / 1_000_000,
            requestedRates: growth[\.requestedTickRates] ?? 0
        )
        let active = stats.audioReceivedActiveChannels
        let activeChannelsNote = active > 0 && active < stats.audioReceivedChannels
            ? " (\(active) active)"
            : ""
        let gapMilliseconds = Int((longestGap * 1000).rounded())
        let audioGrew = Self.audioProblems.contains { growth[$0, default: 0] > 0 }
        let videoGrew = Self.videoProblems.contains { growth[$0, default: 0] > 0 }
        let stalled = longestGap >= Self.stallThreshold
        var message = "Stream health: longest main-thread gap \(gapMilliseconds) ms; audio underruns "
            + "+\(growth[\.audioUnderruns] ?? 0) (\(stats.audioUnderruns) total), overflows "
            + "+\(growth[\.audioOverflows] ?? 0), dropped frames +\(growth[\.audioDroppedFrames] ?? 0), "
            + "trims +\(growth[\.audioTrims] ?? 0) (\(growth[\.audioTrimmedFrames] ?? 0) frames), "
            + "pushed frames +\(growth[\.audioPushedFrames] ?? 0), "
            + "buffered \(stats.audioBufferedFrames) of at most \(stats.audioMaximumBufferedFrames) "
            + "frames; received audio \(stats.audioReceivedChannels) channels\(activeChannelsNote) at "
            + "\(stats.audioReceivedSampleRate) Hz; playback input \(stats.audioChannels) channels "
            + "at \(stats.audioSampleRate) Hz; video assembled +\(growth[\.coreAssembledVideo] ?? 0), "
            + "submitted +\(growth[\.submitted] ?? 0), completed +\(growth[\.completed] ?? 0), "
            + "replaced +\(growth[\.replacedFrames] ?? 0), rejected +\(growth[\.rejected] ?? 0), "
            + "no drawable +\(growth[\.noDrawable] ?? 0), deadline misses +\(growth[\.deadlineMisses] ?? 0), "
            + "idle refreshes +\(growth[\.idleTicks] ?? 0), decoder failures +\(growth[\.decoderFailures] ?? 0), "
            + "GPU \(String(format: "%.1f", stats.gpuMilliseconds)) ms, frames shown \(presentation(stats, refreshes: refreshes)); "
            + "delivery slow video +\(growth[\.deliverySlowVideo] ?? 0), "
            + "slow audio +\(growth[\.deliverySlowAudio] ?? 0), gaps +\(growth[\.deliveryGaps] ?? 0), "
            + "longest video \(stats.deliveryLongestVideoMicroseconds / 1000) ms, "
            + "audio \(stats.deliveryLongestAudioMicroseconds / 1000) ms, "
            + "gap \(stats.deliveryLongestGapMicroseconds / 1000) ms; "
            + "rumble updates \(rumbleUpdates); \(inputDelaySummary); \(controller)"
        message += frameGeneration(stats, growth: growth)
        message += device(stats)
        message += hdrPeak(stats)
        if stats.presentTiming.sequence != reportedTiming {
            reportedTiming = stats.presentTiming.sequence
            message += "; " + stats.presentTiming.summary
        }
        if audioGrew || videoGrew || stalled {
            message += "; audio or video problems or a main-thread stall in the last 5 s"
        }
        windowStart = now
        longestGap = 0
        rumbleUpdates = 0
        inputBatches = 0
        inputDelayTotal = 0
        inputDelayWorst = 0
        return Report(
            level: audioGrew || videoGrew || stalled
                ? .info
                : .debug,
            message: message
        )
    }
}
