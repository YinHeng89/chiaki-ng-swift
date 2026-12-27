import ChiakiClients
import ChiakiModels
import ChiakiTestSupport
import Foundation
import Testing
import ComposableArchitecture
@testable import ChiakiFeatures
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

private func sample(_ step: Int, lost: Int = 0) -> StreamStatisticsSample {
    StreamStatisticsSample(
        statistics: RenderStatistics(fixture: [
            "surfaces": NSNumber(value: step * 30),
            "completed": NSNumber(value: step * 30),
            "bytes": NSNumber(value: step * 625_000),
            "lost": NSNumber(value: lost),
            "rttPresent": true,
            "rttSmoothedMicroseconds": 9000
        ]),
        uptime: Double(step) / 2
    )
}

@MainActor @Test func diagnosticsSampleTheStreamAndRestoreTheSavedAppearance() async {
    let saved = StreamDiagnosticsAppearance(level: .standard, glass: .clear)
    let (stream, continuation) = AsyncStream<StreamStatisticsSample>.makeStream()
    let store = TestStore(initialState: StreamDiagnosticsReducer.State()) {
        StreamDiagnosticsReducer()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.streamSession.loadDiagnosticsAppearance = {
            saved
        }
        $0.streamSession.statisticsSamples = {
            stream
        }
    }
    store.exhaustivity = .off
    let task = await store.send(.task)
    await store.receive(\.appearanceLoaded) {
        $0.appearance = saved
        $0.preferences = .loaded
    }
    continuation.yield(sample(1))
    await store.receive(\.sampled)
    continuation.yield(sample(2))
    await store.receive(\.sampled)
    #expect(store.state.telemetry.sourceFPS == 60)
    #expect(store.state.telemetry.bitrateMbps == 10)
    #expect(store.state.history.frames.count == 1)
    await task.cancel()
}

@MainActor @Test func diagnosticsIgnoreSamplesFromAnEarlierRun() async {
    var state = StreamDiagnosticsReducer.State()
    state.sampling = .running(UUID(1))
    let store = TestStore(initialState: state) {
        StreamDiagnosticsReducer()
    }
    await store.send(.sampled(UUID(0), sample(1)))
}

@MainActor @Test func diagnosticsChoiceMadeWhileLoadingWinsAndIsSaved() async {
    var state = StreamDiagnosticsReducer.State()
    state.preferences = .loading(UUID(0))
    let saves = LockIsolated<[StreamDiagnosticsAppearance]>([])
    let store = TestStore(initialState: state) {
        StreamDiagnosticsReducer()
    } withDependencies: {
        $0.streamSession.saveDiagnosticsAppearance = { appearance in
            saves.withValue {
                $0.append(appearance)
            }
        }
    }
    await store.send(.selectLevel(.full)) {
        $0.appearance.level = .full
        $0.preferences = .loaded
    }
    await store.send(.appearanceLoaded(UUID(0), StreamDiagnosticsAppearance(level: .compact)))
    await store.send(.selectGlass(.solid)) {
        $0.appearance.glass = .solid
    }
    await store.send(.selectLayout(.floating)) {
        $0.appearance.layout = .floating
    }
    await store.finish()
    #expect(saves.value.last == StreamDiagnosticsAppearance(level: .full, glass: .solid, layout: .floating))
}

@MainActor @Test func diagnosticsCycleThroughEveryLevelAndGlass() async {
    let store = TestStore(initialState: StreamDiagnosticsReducer.State()) {
        StreamDiagnosticsReducer()
    }
    store.exhaustivity = .off
    var levels = [StreamDiagnosticsAppearance.Level]()
    for _ in 0..<4 {
        await store.send(.cycleLevel(fullFits: true))
        levels.append(store.state.appearance.level)
    }
    #expect(levels == [.compact, .standard, .full, .off])
    var short = [StreamDiagnosticsAppearance.Level]()
    for _ in 0..<3 {
        await store.send(.cycleLevel(fullFits: false))
        short.append(store.state.appearance.level)
    }
    #expect(short == [.compact, .standard, .off])
    var glasses = [StreamDiagnosticsAppearance.Glass]()
    for _ in 0..<5 {
        await store.send(.cycleGlass)
        glasses.append(store.state.appearance.glass)
    }
    #expect(glasses == [.clear, .clearDimmed, .healthTint, .solid, .regular])
    await store.finish()
}

@MainActor @Test func diagnosticsRaiseTheLossBadgeOnlyWhileTheOverlayIsOff() async {
    var state = StreamDiagnosticsReducer.State()
    state.sampling = .running(UUID(0))
    state.appearance.level = .compact
    let store = TestStore(initialState: state) {
        StreamDiagnosticsReducer()
    }
    store.exhaustivity = .off
    for step in 1...6 {
        await store.send(.sampled(UUID(0), sample(step, lost: step * 10)))
    }
    #expect(store.state.lossWarning.visiblePercent == nil)
    await store.send(.selectLevel(.off))
    for step in 7...12 {
        await store.send(.sampled(UUID(0), sample(step, lost: step * 10)))
    }
    #expect(store.state.lossWarning.visiblePercent != nil)
    await store.finish()
}

@Test func diagnosticsHistoryKeepsSixtySecondsAndSumsTheLastTen() {
    var sampler = StreamTelemetrySampler()
    var history = StreamDiagnosticsHistory()
    _ = sampler.update(sample(0))
    for step in 1...150 {
        history.append(sampler.update(sample(step, lost: step)))
    }
    #expect(history.frames.count == StreamDiagnosticsHistory.capacity)
    #expect(history.recent(\.framesLost) == UInt64(StreamDiagnosticsHistory.window))
    #expect(history.recentRate(\.framesLost) == 2)
    #expect(history.marks(.networkLoss).count == StreamDiagnosticsHistory.capacity)
    #expect(history.marks(.audioUnderrun).isEmpty)
}

@Test func diagnosticsAppearanceDecodesUnknownValuesAsDefaults() throws {
    let decoded = try JSONDecoder().decode(
        StreamDiagnosticsAppearance.self,
        from: Data(#"{"level":"huge","glass":"clear"}"#.utf8)
    )
    #expect(decoded == StreamDiagnosticsAppearance(level: .off, glass: .clear, layout: .sheet))
    let floating = try JSONDecoder().decode(
        StreamDiagnosticsAppearance.self,
        from: Data(#"{"level":"full","glass":"solid","layout":"floating"}"#.utf8)
    )
    #expect(floating.layout == .floating)
    let empty = try JSONDecoder().decode(StreamDiagnosticsAppearance.self, from: Data("{}".utf8))
    #expect(empty == StreamDiagnosticsAppearance())
}

@Test func diagnosticsAppearanceKeepsDrawingIntoThePictureAndDefaultsItOff() throws {
    let empty = try JSONDecoder().decode(StreamDiagnosticsAppearance.self, from: Data("{}".utf8))
    #expect(!empty.inPicture)
    let drawn = StreamDiagnosticsAppearance(level: .standard, inPicture: true)
    let decoded = try JSONDecoder().decode(
        StreamDiagnosticsAppearance.self,
        from: JSONEncoder().encode(drawn)
    )
    #expect(decoded == drawn)
}

@MainActor @Test func diagnosticsSaveDrawingIntoThePictureAndTellThePlayerEveryTime() async {
    var state = StreamDiagnosticsReducer.State()
    state.preferences = .loaded
    let saves = LockIsolated<[StreamDiagnosticsAppearance]>([])
    let placements = LockIsolated<[StreamStatisticsPlacement]>([])
    let store = TestStore(initialState: state) {
        StreamDiagnosticsReducer()
    } withDependencies: {
        $0.streamSession.saveDiagnosticsAppearance = { appearance in
            saves.withValue {
                $0.append(appearance)
            }
        }
        // The player draws while it is told anything but to hide them, standing in for one drawing frames
        $0.streamSession.applyStatisticsPlacement = { placement in
            placements.withValue {
                $0.append(placement)
            }
            return placement != .hidden
        }
    }
    await store.send(.selectInPicture(true)) {
        $0.appearance.inPicture = true
    }
    await store.send(.placeStatistics(.overPicture)) {
        $0.placement = .overPicture
    }
    await store.receive(\.statisticsDrawn) {
        $0.drawnByPlayer = true
    }
    await store.send(.placeStatistics(.overPicture))
    await store.receive(\.statisticsDrawn)
    await store.send(.placeStatistics(.hidden)) {
        $0.placement = .hidden
    }
    await store.receive(\.statisticsDrawn) {
        $0.drawnByPlayer = false
    }
    await store.finish()
    #expect(saves.value.last?.inPicture == true)
    #expect(placements.value == [.overPicture, .overPicture, .hidden])
}
