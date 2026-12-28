import ChiakiModels
import ChiakiTestSupport
import Foundation
import Testing
@testable import ChiakiFeatures

@Test func streamHealthReportsOncePerWindowAndStaysDebugWhenHealthy() {
    var window = StreamHealthWindow()
    var due = [Double]()
    for step in 0...1000 {
        let now = 10 + Double(step) * 0.01
        if window.poll(at: now) {
            due.append(now)
            let report = window.report(
                RenderStatistics(fixture: ["audioUnderruns": 3]),
                controller: "pad",
                at: now
            )
            #expect(report.level == .debug)
            #expect(report.message.contains("audio underruns +0 (3 total)"))
            #expect(report.message.contains("longest main-thread gap 10 ms"))
        }
    }
    #expect(due.count == 2)
    #expect(abs((due.first ?? 0) - 15) < 0.001)
    #expect(abs((due.last ?? 0) - 20) < 0.001)
}

@Test func streamHealthEscalatesWhenAudioCountersGrow() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    _ = window.report(
        RenderStatistics(fixture: ["audioUnderruns": 2, "audioDroppedFrames": 5]),
        controller: "pad",
        at: 0
    )
    _ = window.poll(at: 5)
    let report = window.report(
        RenderStatistics(fixture: ["audioUnderruns": 4, "audioDroppedFrames": 5]),
        controller: "pad",
        at: 5
    )
    #expect(report.level == .info)
    #expect(report.message.contains("audio underruns +2 (4 total)"))
    #expect(report.message.contains("dropped frames +0"))
}

@Test func streamHealthCountsPushedFramesWithoutCallingThemAProblem() {
    var window = StreamHealthWindow()
    var reports = [StreamHealthWindow.Report]()
    for step in 0...1000 {
        let now = 10 + Double(step) * 0.01
        if window.poll(at: now) {
            let pushed = NSNumber(value: 1000 + reports.count * 240_000)
            reports.append(window.report(
                RenderStatistics(fixture: ["audioPushedFrames": pushed]),
                controller: "pad",
                at: now
            ))
        }
    }
    #expect(reports.count == 2)
    #expect(reports.last?.level == .debug)
    #expect(reports.last?.message.contains("pushed frames +240000") == true)
    #expect(reports.last?.message.contains("trims +0 (0 frames)") == true)
}

@Test func streamHealthEscalatesWhenPlaybackTrimsItsDelay() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    _ = window.report(RenderStatistics(fixture: [:]), controller: "pad", at: 0)
    _ = window.poll(at: 5)
    let report = window.report(
        RenderStatistics(fixture: ["audioTrims": 1, "audioTrimmedFrames": 3840]),
        controller: "pad",
        at: 5
    )
    #expect(report.level == .info)
    #expect(report.message.contains("trims +1 (3840 frames)"))
}

@Test func streamHealthReportsVideoPresentationAndEscalatesOnMissedFrames() {
    var window = StreamHealthWindow()
    var reports = [StreamHealthWindow.Report]()
    let windows: [[String: NSNumber]] = [
        ["coreAssembledVideo": 0, "submitted": 0, "completed": 0],
        ["coreAssembledVideo": 300, "submitted": 300, "completed": 300, "idleTicks": 300]
    ]
    for step in 0...1000 {
        let now = 10 + Double(step) * 0.01
        if window.poll(at: now), reports.count < windows.count {
            reports.append(window.report(
                RenderStatistics(fixture: windows[reports.count]),
                controller: "pad",
                at: now
            ))
        }
    }
    #expect(reports.count == 2)
    #expect(reports[1].level == .debug)
    #expect(reports[1].message.contains(
        "video assembled +300, submitted +300, completed +300, replaced +0, rejected +0, no drawable +0, "
            + "deadline misses +0, idle refreshes +300"
    ))
}

@Test func streamHealthReportsHowTheCoreHandedMediaOver() {
    var window = StreamHealthWindow()
    var reports = [StreamHealthWindow.Report]()
    let windows: [[String: NSNumber]] = [
        [:],
        [
            "deliverySlowVideo": 3, "deliverySlowAudio": 1, "deliveryGaps": 2,
            "deliveryLongestVideoMicroseconds": 12_400, "deliveryLongestAudioMicroseconds": 9_000,
            "deliveryLongestGapMicroseconds": 140_000
        ]
    ]
    for step in 0...1000 {
        let now = 10 + Double(step) * 0.01
        if window.poll(at: now), reports.count < windows.count {
            reports.append(window.report(
                RenderStatistics(fixture: windows[reports.count]),
                controller: "pad",
                at: now
            ))
        }
    }
    #expect(reports.count == 2)
    #expect(reports[1].message.contains(
        "delivery slow video +3, slow audio +1, gaps +2, longest video 12 ms, audio 9 ms, gap 140 ms"
    ))
}

@Test func streamHealthEscalatesWhenVideoMissesItsDeadlines() {
    var window = StreamHealthWindow()
    var reports = [StreamHealthWindow.Report]()
    for step in 0...1000 {
        let now = 10 + Double(step) * 0.01
        if window.poll(at: now) {
            let misses = NSNumber(value: reports.count * 4)
            reports.append(window.report(
                RenderStatistics(fixture: ["deadlineMisses": misses, "noDrawable": misses]),
                controller: "pad",
                at: now
            ))
        }
    }
    #expect(reports.count == 2)
    #expect(reports[1].level == .info)
    #expect(reports[1].message.contains("no drawable +4, deadline misses +4"))
}

@Test func streamHealthReportsTheLongestGapAndResetsRumbleEachWindow() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    _ = window.poll(at: 0.25)
    window.rumbleSent()
    window.rumbleSent()
    _ = window.poll(at: 0.26)
    let stalled = window.report(RenderStatistics(), controller: "pad", at: 0.26)
    #expect(stalled.level == .info)
    #expect(stalled.message.contains("longest main-thread gap 250 ms"))
    #expect(stalled.message.contains("rumble updates 2"))
    _ = window.poll(at: 0.27)
    let calm = window.report(RenderStatistics(), controller: "pad", at: 0.27)
    #expect(calm.level == .debug)
    #expect(calm.message.contains("longest main-thread gap 10 ms"))
    #expect(calm.message.contains("rumble updates 0"))
}

@Test func streamHealthIgnoresTheGapWhileMeasurementIsPaused() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    _ = window.poll(at: 0.01)
    window.pause()
    _ = window.poll(at: 3)
    _ = window.poll(at: 3.01)
    let report = window.report(RenderStatistics(), controller: "pad", at: 3.01)
    #expect(report.level == .debug)
    #expect(report.message.contains("longest main-thread gap 10 ms"))
}

@Test func streamHealthReportsHowLongInputTookToReachTheStream() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    let idle = window.report(RenderStatistics(), controller: "pad", at: 0)
    #expect(idle.message.contains("no controller input sent"))
    window.inputSent(delayMicroseconds: 2000)
    window.inputSent(delayMicroseconds: 6000)
    window.inputSent(delayMicroseconds: 20_000_000)
    let report = window.report(RenderStatistics(), controller: "pad", at: 0)
    #expect(report.message.contains("4.0 ms after SDL on average, 6.0 ms at worst (2 batches)"))
    let reset = window.report(RenderStatistics(), controller: "pad", at: 0)
    #expect(reset.message.contains("no controller input sent"))
}

@Test func streamHealthReportsReceivedAndPlaybackAudioFormatsSeparately() {
    var window = StreamHealthWindow()
    let report = window.report(RenderStatistics(fixture: [
        "audioReceivedChannels": 12,
        "audioReceivedSampleRate": 48000,
        "audioChannels": 8,
        "audioSampleRate": 48000
    ]), controller: "pad", at: 0)
    #expect(report.message.contains("received audio 12 channels at 48000 Hz"))
    #expect(report.message.contains("playback input 8 channels at 48000 Hz"))
}

@Test func streamHealthNotesWhenOnlySomeReceivedChannelsCarrySound() {
    var window = StreamHealthWindow()
    let report = window.report(RenderStatistics(fixture: [
        "audioReceivedChannels": 8,
        "audioReceivedActiveChannels": 2,
        "audioReceivedSampleRate": 48000
    ]), controller: "pad", at: 0)
    #expect(report.message.contains("received audio 8 channels (2 active) at 48000 Hz"))
}

@Test func streamHealthAddsEachFinishedRunOfFrameTimingOnce() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    #expect(!window.report(stats, controller: "pad", at: 5).message.contains("arrival to screen"))
    stats.presentTiming.sequence = 1
    stats.presentTiming.meanMilliseconds = 30.25
    stats.presentTiming.p95Milliseconds = 48.4
    stats.presentTiming.bestMilliseconds = 19.1
    stats.presentTiming.intervals = [0, 299, 0, 1]
    #expect(window.report(stats, controller: "pad", at: 10).message.contains(
        "arrival to screen mean 30.2 p95 48.4 best 19.1 ms; intervals 8/17/25/33+ ms: 0/299/0/1"
    ))
    #expect(!window.report(stats, controller: "pad", at: 15).message.contains("arrival to screen"))
}

@Test func streamHealthAddsTheTimeToTheFirstFrameShowingNewMotion() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentTiming.sequence = 1
    stats.presentTiming.meanMilliseconds = 60
    #expect(!window.report(stats, controller: "pad", at: 5).message.contains("first motion"))
    stats.presentTiming.sequence = 2
    stats.presentTiming.firstMotionMeanMilliseconds = 71.25
    stats.presentTiming.firstMotionP95Milliseconds = 80.5
    #expect(window.report(stats, controller: "pad", at: 10).message.contains(
        "first motion mean 71.2 p95 80.5 ms"
    ))
}

@Test func streamHealthSaysHowFramesReachTheScreen() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentation = .immediate
    #expect(window.report(stats, controller: "pad", at: 5).message
        .contains("frames shown on arrival without V-Sync"))
    stats.presentation = .paced
    stats.presentationFrameRate = 60
    #expect(window.report(stats, controller: "pad", at: 10).message
        .contains("frames shown paced to refresh ticks at 60 fps"))
}

@Test func streamHealthSaysWhatTheScreenReallyRefreshedAt() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentation = .paced
    stats.presentationFrameRate = 120
    _ = window.report(stats, controller: "pad", at: 5)
    // The system held the screen at 60 Hz, as under a banner, though frames were paced for 120; the ticks
    // spanned 5 s of the window, whatever its length
    stats.requestedTickRates = 120 * 5_000_000
    stats.refreshTicks = 300
    stats.refreshTickMicroseconds = 5_000_000
    #expect(window.report(stats, controller: "pad", at: 30).message
        .contains("frames shown paced to refresh ticks at 120 fps, ticks at 60 of 120 Hz asked for"))
}

@Test func aChangeOfRateWithinAWindowIsNoShortfall() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentation = .paced
    stats.presentationFrameRate = 60
    _ = window.report(stats, controller: "pad", at: 5)
    // 5 s at 120 Hz and 5 s at 60 Hz, every tick on time
    stats.refreshTicks = 600 + 300
    stats.refreshTickMicroseconds = 10_000_000
    stats.requestedTickRates = 120 * 5_000_000 + 60 * 5_000_000
    #expect(window.report(stats, controller: "pad", at: 15).message
        .contains("ticks at 90 of 90 Hz asked for"))
}

@Test func frameTimingLeavesOutTickTargetsWithoutTicks() {
    var timing = PresentTiming()
    timing.stages = [0, 0, 0.8, 1.6, 0.7, 0]
    #expect(!timing.summary.contains("tick to target"))
    timing.stages[5] = 16.1
    #expect(timing.summary.hasSuffix(", tick to target 16.1 ms"))
}

@Test func frameTimingShowsTheShortestStepOnScreenWhenMeasured() {
    var timing = PresentTiming()
    #expect(!timing.summary.contains("shortest step"))
    timing.shortestStepMilliseconds = 16.7
    #expect(timing.summary.hasSuffix("; shortest step on screen 16.7 ms"))
    timing.screenMaximumFPS = 120
    #expect(timing.summary.hasSuffix("; shortest step on screen 16.7 ms (screen up to 120 Hz)"))
}

@Test func streamHealthNamesWhatCanHoldTheScreenSlower() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    #expect(!window.report(RenderStatistics(), controller: "pad", at: 0).message.contains("Low Power Mode"))
    var stats = RenderStatistics()
    stats.windowsAboveStream = []
    stats.thermalState = "nominal"
    #expect(window.report(stats, controller: "pad", at: 5).message
        .contains("; Low Power Mode off, thermal state nominal, windows over the picture: none"))
    stats.lowPowerMode = true
    stats.thermalState = "fair"
    stats.windowsAboveStream = ["Notch Tool (level 26)", "Clock (level 25)"]
    #expect(window.report(stats, controller: "pad", at: 10).message
        .contains(
            "; Low Power Mode on, thermal state fair, windows over the picture: Notch Tool (level 26), Clock (level 25)"
        ))
}

@Test func streamHealthReportsFrameGenerationOnlyWhileItIsOn() {
    var window = StreamHealthWindow()
    _ = window.poll(at: 0)
    let off = window.report(RenderStatistics(), controller: "pad", at: 0)
    #expect(!off.message.contains("frame generation"))
    var stats = RenderStatistics()
    stats.frameGenerationSupported = true
    stats.frameGenerationGenerated = 10
    _ = window.report(stats, controller: "pad", at: 0)
    _ = window.poll(at: 5)
    stats.frameGenerationGenerated = 310
    stats.frameGenerationFailures = 2
    stats.frameGenerationProcessed = 300
    stats.frameGenerationMicroseconds = 3_600_000
    stats.frameGenerationSlow = 15
    stats.frameGenerationStepDowns = 1
    let running = window.report(stats, controller: "pad", at: 5)
    #expect(running.message
        .contains(
            "frame generation supported, generated +300, passed on +0, failed +2, dropped by the screen +0, "
                + "too late +0, stepped down +1, interpolation 12.0 ms on average, "
                + "15 of 300 slower than a frame"
        ))
    stats.frameGenerationProblem = "frames are 1920x1088, not 1920x1080 or 1280x720"
    #expect(window.report(stats, controller: "pad", at: 7).message
        .contains("last problem: frames are 1920x1088, not 1920x1080 or 1280x720"))
    stats.frameGenerationSupported = false
    let unsupported = window.report(stats, controller: "pad", at: 10)
    #expect(unsupported.message.contains("frame generation not supported on this device"))
}

@Test func streamHealthSaysWhenStatisticsOverThePictureMakeTheTimesReadHigher() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentation = .immediate
    #expect(!window.report(stats, controller: "pad", at: 5).message.contains("statistics over the picture"))
    stats.statisticsOverPicture = true
    #expect(window.report(stats, controller: "pad", at: 10).message.contains(
        "frames shown on arrival without V-Sync (statistics over the picture"
    ))
    #expect(window.report(stats, controller: "pad", at: 15).message.contains("about 10 ms higher"))
    stats.presentation = .synced
    #expect(window.report(stats, controller: "pad", at: 20).message.contains("a few milliseconds higher"))
    stats.presentation = .paced
    stats.presentationFrameRate = 60
    #expect(window.report(stats, controller: "pad", at: 25).message.contains(
        "paced to refresh ticks at 60 fps (statistics over the picture"
    ))
}

@Test func streamHealthSaysWhenAWindowMakesTheTimesReadHigher() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.presentation = .synced
    #expect(!window.report(stats, controller: "pad", at: 5).message.contains("in a window"))
    stats.windowed = true
    stats.statisticsOverPicture = true
    let message = window.report(stats, controller: "pad", at: 10).message
    #expect(message.contains("frames shown on arrival at the next refresh (in a window"))
    #expect(!message.contains("statistics over the picture"))
}

@Test func streamHealthSaysWhereTheHDRPeakComesFrom() {
    var window = StreamHealthWindow()
    var stats = RenderStatistics()
    stats.toneMapSource = ToneMapSource.measured.rawValue
    stats.contentPeakNits = 6900
    #expect(!window.report(stats, controller: "pad", at: 5).message.contains("HDR peak"))
    stats.perceptualQuantizer = true
    #expect(window.report(stats, controller: "pad", at: 10).message.contains(
        "HDR peak 6900 nits, the brightest measured leaving out stray pixels (no HDR metadata in the stream, no "
            + "SEI messages)"
    ))
    stats.seiTypes = [1, 5]
    #expect(window.report(stats, controller: "pad", at: 12).message.contains(
        "(no HDR metadata in the stream, SEI message types 1, 5)"
    ))
    stats.toneMapSource = ToneMapSource.stream.rawValue
    stats.contentPeakNits = 1000
    stats.streamHDRMetadata = 1 | 2
    #expect(window.report(stats, controller: "pad", at: 15).message.contains(
        "HDR peak 1000 nits from the stream (HDR metadata in the stream: mastering display and content light "
            + "level, read from its SEI messages)"
    ))
    // Metadata only the decoder attached is metadata too
    stats.streamHDRMetadata = 4
    #expect(window.report(stats, controller: "pad", at: 18).message.contains(
        "HDR peak 1000 nits from the stream (HDR metadata in the stream, attached by the decoder)"
    ))
    stats.streamHDRMetadata = 1 | 4
    #expect(window.report(stats, controller: "pad", at: 21).message.contains(
        "(HDR metadata in the stream: mastering display, read from its SEI messages and attached by the decoder)"
    ))
}
