import ChiakiAssets
import enum ChiakiBridge.chiaki_bridge
import enum ChiakiBridge.libchiaking
import ChiakiClients
import ChiakiClientsLive
import ChiakiCoreBridge
import ChiakiDiagnostics
import ChiakiFeatures
import ChiakiModels
import Dependencies
import Foundation
import MenuFocus
import PlatformUI
import Video
#if os(iOS)
    import UIKit
#endif

/// The native `CNLiveVideoPlayer` as the `ChiakiClients/StreamPlayer` one live session drives.
///
/// The player's handlers fire on the main queue; each is turned straight into a
/// `ChiakiClients/PlayerSignal` on the main actor, with no task per handler, so the session sees them in the
/// order they fired. The player also owns the sound rendering that follows the audio output device.
@MainActor
final class NativeStreamPlayer: StreamPlayer {
    /// The native player.
    let native: CNLiveVideoPlayer

    private let inputs: InputServices

    private var spatialAudio = SpatialAudio()
    /// What a 30 fps stream would bring this console stream, or `nil` where the stream's frame rate cannot be
    /// chosen, as for cloud streams.
    private var thirtyFrameAdvice: ThirtyFrameAdvice?
    /// Whether frame generation was turned on in the settings when the picture was last configured, or `nil`
    /// before it was.
    private var generatingFrames: Bool?
    /// What frame generation was last configured for, whose step down is remembered.
    private var stepDownKey: FrameGenerationMemory.Key?
    /// The rates this stream was configured with, each noted once as a stream starting with them.
    private var startedKeys: [FrameGenerationMemory.Key] = []
    /// How far frame generation stepped down in this stream for each of its rates, kept when they change and
    /// change back.
    private var streamStepDowns: [FrameGenerationMemory.Key: Int] = [:]
    private let frameGenerationMemory = FrameGenerationMemory()
    /// The picture last configured, to work frame generation out again when the stream's rate changes.
    private var configuredPicture: ConfiguredPicture?
    /// The frame rate the stream turned out at, where it differs from the one it was configured for, as a guest
    /// stream's can; later configurations keep to it.
    private var streamFrameRate: Int?
    /// Whether Low Power Mode was on when frame generation was last worked out, and what follows its changes.
    private var configuredLowPower = false
    /// The screen's fastest rate the rates were worked out for, which can be slower than it reports later.
    private var configuredScreenMaximum = 0
    private var powerObserver: NSObjectProtocol?

    /// Whether the rates Low Power Mode turning on brings start with frame generation stepped off, as it was.
    private var carriesStepOff = false

    /// Whether the app's banners, the on-screen gamepad or the stream chrome show over the picture, as last told.
    static var pictureCovered = false

    /// Whether Low Power Mode is on: it slows interpolation on any screen, a Mac's too, so what frame generation
    /// keeps up with is remembered apart.
    private static var lowPowerMode: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// The most frames per second the screen shows now, at most 60 in Low Power Mode on iPhone and iPad, which
    /// holds a fast screen there.
    private static func screenMaximum(lowPower: Bool) -> Int {
        let reported = PlaybackWindowControl.displayMaximumFramesPerSecond
        #if os(iOS)
            guard lowPower else {
                return reported
            }
            return min(reported, 60)
        #else
            return reported
        #endif
    }

    /// What the picture was configured with.
    private struct ConfiguredPicture {
        var output: UpscaledOutput
        var upscaler: VideoUpscaler
        var nativeHeight: Int
        var sourceFPS: Int
        var generated120: Bool
        var chosen: Bool
    }
    /// Whether the stream carries the console's 3D audio, and the Takion version that decided it; `nil` for a
    /// stream that never carries it, such as a guest's.
    private var audio3D: StreamAudio3D?
    private var outputRoute: AudioOutputWatcher?
    /// Settles 3D audio by the Takion version the stream agreed.
    private var audio3DSettling: Task<Void, Never>?
    #if os(macOS)
        /// Looks for other apps' windows over a full-screen stream.
        private var coveringWatch: Task<Void, Never>?
    #endif
    #if os(iOS)
        private var backgroundPause: BackgroundVideoPause?
    #endif
    private weak var input: StreamInputSession?

    /// The input of the stream holding the lease, while that input receives controllers.
    ///
    /// - Parameter leases: The stream lease.
    /// - Returns: The input, or `nil` when no stream holds an active lease or its input is not attached.
    static func attachedInput(in leases: StreamLeases) -> StreamInputSession? {
        guard let input = (leases.current?.player as? NativeStreamPlayer)?.input, input.isAttached else {
            return nil
        }
        return input
    }

    /// Creates the player with the bundled colour shader and upscaler weights.
    ///
    /// - Parameter inputs: The app's controller services the player's stream input runs over.
    /// - Throws: `ChiakiModels/StreamFailure/renderer` when the assets or the Metal surface are missing.
    init(inputs: InputServices) throws(StreamFailure) {
        self.inputs = inputs
        guard let shaderURL = ChiakiAssets.url(forResource: "VideoColour", withExtension: "txt"),
              let weightsURL = ChiakiAssets.url(forResource: "FSRCNNX16", withExtension: "bin"),
              let shader = try? String(contentsOf: shaderURL, encoding: .utf8),
              let weights = try? Data(contentsOf: weightsURL),
              let native = CNLiveVideoPlayer(shader: shader, fsrcnnWeights: weights) else {
            throw .renderer
        }
        self.native = native
        native.extendedFeedbackEnabled = true
        // A player that replaces another, as on a reconnect, starts knowing what covers the picture
        native.overlaysOverPicture = Self.pictureCovered
        powerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lowPowerChanged()
            }
        }
    }

    isolated deinit {
        if let powerObserver {
            NotificationCenter.default.removeObserver(powerObserver)
        }
    }

    /// Works frame generation out again when Low Power Mode turns on or off: it changes seldom and on purpose,
    /// unlike how warm the device runs, so following it both ways never switches the rate back and forth.
    private func lowPowerChanged() {
        guard Self.lowPowerMode != configuredLowPower, configuredPicture != nil else {
            return
        }
        // The screen changes its rate with it, and frames it drops meanwhile say nothing
        native.settleFrameGeneration()
        #if !os(iOS)
            // A Mac's screen keeps its rate as Low Power Mode turns off, so there is nothing to wait for
            if !Self.lowPowerMode {
                configureAgain()
                return
            }
        #endif
        guard Self.lowPowerMode else {
            // The screen can still report its slower rate just after Low Power Mode turns off, so it is read once
            // it has changed, for one switch rather than two
            Task { @MainActor [weak self] in
                // Read each second for up to half a minute until it reports a faster rate than the rates were
                // worked out for, whatever configured them meanwhile
                for second in 1 ... 30 {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Self.lowPowerMode else {
                        return
                    }
                    let faster = Self.screenMaximum(lowPower: false) > self.configuredScreenMaximum
                    if faster || (second == 30 && self.configuredLowPower) {
                        self.configureAgain()
                        return
                    }
                }
            }
            return
        }
        // Frames shown at the stream's rate, in this stream or remembered from earlier ones, stay so in Low Power
        // Mode, which only slows the device further, rather than trying frame generation again; a step down to fewer
        // frames between means another rate there
        // The new rates start stepped off, before frame generation is turned on for them, so it never shows
        carriesStepOff = stepDownKey.map {
            max(frameGenerationMemory.stepDown(for: $0), streamStepDowns[$0] ?? 0) >= 2
        } ?? false
        configureAgain()
        carriesStepOff = false
    }

    /// Works the picture last configured out again, for a screen whose fastest rate changed.
    private func configureAgain() {
        guard let picture = configuredPicture else {
            return
        }
        configure(
            output: picture.output,
            upscaler: picture.upscaler,
            nativeHeight: picture.nativeHeight,
            sourceFPS: streamFrameRate ?? picture.sourceFPS,
            generated120: picture.generated120,
            chosen: picture.chosen
        )
    }

    /// Creates the input for this player's stream; the player keeps a weak reference so couch commands reach it.
    ///
    /// - Parameters:
    ///   - configuration: The controls configuration.
    ///   - touchpadSurface: The console's touchpad surface.
    ///   - rawKeyboard: Whether the keyboard can type on the console.
    ///   - microphone: Whether the stream offers a microphone.
    ///   - consoleHaptics: Whether the console's haptics should play.
    ///   - report: Where the input's couch and light events go.
    /// - Returns: The input, not yet started.
    func makeInput(
        configuration: ControlsConfiguration,
        touchpadSurface: TouchpadSurface,
        rawKeyboard: Bool = false,
        microphone: Bool = false,
        consoleHaptics: Bool = true,
        report: @escaping @Sendable (StreamSessionEvent) async -> Void = { _ in
        }
    ) -> StreamInputSession {
        let input = StreamInputSession(
            environment: InputEnvironment(player: native, services: inputs, report: report),
            configuration: configuration,
            options: StreamInputOptions(
                touchpadSurface: touchpadSurface,
                rawKeyboard: rawKeyboard,
                microphone: microphone,
                consoleHaptics: consoleHaptics
            )
        )
        self.input = input
        return input
    }

    /// The view the player renders into.
    var surface: StreamSurface {
        StreamSurface(native.view)
    }

    /// Whether the console refused the last rest mode request.
    var restRefused: Bool {
        native.restRefused
    }

    /// The stream's statistics: the core's, the renderer's and the stream the player asked for.
    var statistics: RenderStatistics {
        Self.statistics(of: native)
    }

    /// A native player's statistics for the stream's health line: ``statistics(of:)`` and the windows over the
    /// picture, which take a query of every window on screen, so they are read only as often as that line.
    ///
    /// - Parameter native: The player.
    /// - Returns: The statistics.
    static func healthStatistics(of native: CNLiveVideoPlayer) -> RenderStatistics {
        var statistics = statistics(of: native)
        statistics.windowsAboveStream = native.windowsAboveStream()
        return statistics
    }

    /// A native player's statistics: the core's, the renderer's and the stream it asked for.
    ///
    /// - Parameter native: The player.
    /// - Returns: The statistics.
    static func statistics(of native: CNLiveVideoPlayer) -> RenderStatistics {
        var statistics = StreamStatisticsReader.statistics(of: native.streamStatistics())
        read(native.surfaceStatistics(), into: &statistics)
        read(native.requestedStream(), into: &statistics)
        statistics.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        statistics.thermalState = switch ProcessInfo.processInfo.thermalState {
        case .nominal:
            "nominal"
        case .fair:
            "fair"
        case .serious:
            "serious"
        case .critical:
            "critical"
        @unknown default:
            "unknown"
        }
        statistics.frameGenerationGenerated = native.generatedFrames?.intValue
        let generation = native.frameGenerationStatistics
        // The counts are read while frame generation is off too, so turning it back on counts only what
        // follows in the stream's health
        statistics.frameGenerationBypassed = generation["bypassed"]?.intValue ?? 0
        statistics.frameGenerationFailures = generation["failures"]?.intValue ?? 0
        statistics.frameGenerationProcessed = generation["processed"]?.intValue ?? 0
        statistics.frameGenerationMicroseconds = generation["processedMicroseconds"]?.intValue ?? 0
        statistics.frameGenerationSlow = generation["slow"]?.intValue ?? 0
        statistics.frameGenerationLate = generation["late"]?.intValue ?? 0
        statistics.frameGenerationStepDowns = generation["stepDowns"]?.intValue ?? 0
        if generation["enabled"]?.boolValue == true {
            statistics.frameGenerationSupported = generation["supported"]?.boolValue ?? false
            statistics.frameGenerationProblem = native.frameGenerationProblem
        }
        return statistics
    }

    /// Settles 3D audio by the Takion version the stream agreed, which negotiation can move from the one asked for,
    /// reading from when the session connects, picture or not, until the core knows it or the player disconnects.
    private func settleAudio3D(_ deliver: @escaping (PlayerSignal?) -> Void) {
        guard audio3D != nil else {
            return
        }
        audio3DSettling?.cancel()
        audio3DSettling = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let asked = self.audio3D else {
                    return
                }
                let statistics = self.statistics
                if statistics.takionVersionKnown {
                    let takion = UInt32(statistics.takionVersion)
                    let agreed = StreamAudio3D(
                        available: PlayBridge.supportsAudio3D(takion: takion),
                        takion: takion
                    )
                    if agreed != asked {
                        self.audio3D = agreed
                        self.applySoundRendering()
                        deliver(.event(.audio3D(agreed)))
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    #if os(macOS)
        /// Looks over a full-screen stream for other apps' windows that stay above it, from its first frame until
        /// the player disconnects, and says which once each.
        private func watchCoveringApps(_ deliver: @escaping (PlayerSignal?) -> Void) {
            guard coveringWatch == nil else {
                return
            }
            coveringWatch = Task { @MainActor [weak self] in
                var watch = CoveringAppWatch()
                while !Task.isCancelled {
                    try? await Task.sleep(for: CoveringAppWatch.interval)
                    guard !Task.isCancelled, let apps = self?.native.appsAboveFullScreen() else {
                        return
                    }
                    if let app = watch.saw(apps, at: ProcessInfo.processInfo.systemUptime) {
                        @Dependency(\.logger) var logger
                        await logger.log(.diagnostic(
                            .playback, .warning,
                            "\(app) has kept a window over the full-screen stream, which can hold the screen "
                                + "at a lower rate"
                        ))
                        deliver(.event(.windowOverPicture(app)))
                    }
                }
            }
        }
    #endif

    /// Delivers every session handler to `receive`, in the order the player fires them.
    ///
    /// - Parameter receive: Called on the main actor for each signal.
    func connect(_ receive: @escaping @MainActor (PlayerSignal) -> Void) {
        let deliver: (PlayerSignal?) -> Void = { signal in
            guard let signal else {
                return
            }
            MainActor.assumeIsolated {
                receive(signal)
            }
        }
        connectSession(deliver)
        connectCloud(deliver)
        settleAudio3D(deliver)
        outputRoute?.stop()
        outputRoute = AudioOutputWatcher { [weak self] in
            self?.applySoundRendering()
        }
        #if os(iOS)
            backgroundPause?.stop()
            backgroundPause = BackgroundVideoPause(native: native)
        #endif
    }

    private func connectSession(_ deliver: @escaping (PlayerSignal?) -> Void) {
        native.firstFramePresentedHandler = { [weak self] in
            deliver(.event(.firstFrame))
            #if os(macOS)
                self?.watchCoveringApps(deliver)
            #endif
        }
        native.displayProhibitedHandler = { prohibited in
            deliver(.event(.displayProhibited(prohibited)))
        }
        native.halfRatePicturesHandler = { [weak self] in
            if let advice = self?.thirtyFrameAdvice {
                deliver(.event(.halfRatePictures(advice)))
            }
        }
        native.connectionWaitingHandler = { waiting in
            deliver(.event(.connectionWaiting(waiting)))
        }
        native.loginPINRequestHandler = { retry in
            deliver(.event(.accessRequested(.loginPIN(retry: retry))))
        }
        native.controllerPasscodeRequestHandler = { pad, retry in
            deliver(UInt8(exactly: pad).map { .event(.accessRequested(.controllerPasscode(
                pad: $0,
                retry: retry
            ))) })
        }
        native.couchEventHandler = { kind, pad, detail in
            deliver(CouchSessionEvent(kind, pad: pad, detail: detail).map { .event(.couch($0)) })
        }
        native.seatRefusedHandler = { refusal in
            let pad = SeatRefusalReader.pad(of: refusal.pointee).map { Int($0) } ?? -1
            let failure = SeatRefusalReader.failure(of: refusal.pointee)
            deliver(CouchSessionEvent(seat: pad, refused: failure).map { .event(.couch($0)) })
        }
        native.lightColorHandler = { pad, rgb in
            deliver(UInt8(exactly: pad).map { .gameLight(pad: $0, color: UInt32(truncatingIfNeeded: rgb)) })
        }
        native.keyboardEventHandler = { kind, text in
            deliver(Self.keyboard(kind, text: text).map { .event(.keyboard($0)) })
        }
        native.startAttemptHandler = { attempt in
            deliver(attempt > 1
                ? .event(.startRetried(attempt: attempt - 1))
                : nil)
        }
        native.reconnectingHandler = { attempt in
            deliver(.event(.reconnecting(attempt: attempt)))
        }
        native.reconnectedHandler = {
            deliver(.event(.reconnected))
        }
        native.connectProgressHandler = { progress in
            deliver(.event(.progress(Self.progress(OperationProgressReader.progress(of: progress.pointee)))))
        }
    }

    private func connectCloud(_ deliver: @escaping (PlayerSignal?) -> Void) {
        native.launchProgressHandler = { progress, playing in
            let step = OperationProgressReader.step(of: progress.pointee, playing: playing)
            let reported = OperationProgressReader.progress(of: progress.pointee)
            deliver(reported.map { .event(.progress(Self.progress($0))) })
            deliver(step.map { .event(.cloudStep($0)) })
        }
        native.playTimeLeftHandler = { minutes, limit in
            deliver(.event(.closing(CloudNoticeReader.closing(minutes: minutes, limit: limit))))
        }
        native.cloudNoticeHandler = { notice in
            deliver(.event(.cloudNotice(CloudNoticeReader.notice(of: notice.pointee))))
        }
        native.recordingBannerHandler = { recording, elapsed in
            deliver(.event(.recording(recording
                    ? CloudRecordingBanner(elapsed: elapsed)
                    : nil)))
        }
        native.captureThumbnailHandler = { identifier, video, jpeg in
            deliver(.event(.captureThumbnail(CloudCaptureThumbnail(
                id: identifier,
                video: video,
                jpeg: jpeg
            ))))
        }
    }

    /// Drops every handler, stops following the audio output device and, on iOS, stops pausing video in the
    /// background.
    func disconnect() {
        audio3DSettling?.cancel()
        audio3DSettling = nil
        #if os(macOS)
            coveringWatch?.cancel()
            coveringWatch = nil
        #endif
        native.firstFramePresentedHandler = nil
        native.displayProhibitedHandler = nil
        native.halfRatePicturesHandler = nil
        native.connectionWaitingHandler = nil
        native.loginPINRequestHandler = nil
        native.controllerPasscodeRequestHandler = nil
        native.couchEventHandler = nil
        native.seatRefusedHandler = nil
        native.lightColorHandler = nil
        native.keyboardEventHandler = nil
        native.startAttemptHandler = nil
        native.reconnectingHandler = nil
        native.reconnectedHandler = nil
        native.connectProgressHandler = nil
        native.launchProgressHandler = nil
        native.playTimeLeftHandler = nil
        native.cloudNoticeHandler = nil
        native.recordingBannerHandler = nil
        native.captureThumbnailHandler = nil
        native.captureUploadedHandler = nil
        native.cloudDatacentersHandler = nil
        native.cloudDatacenterSelectedHandler = nil
        native.kakusanEventHandler = nil
        native.setupProgressHandler = nil
        outputRoute?.stop()
        outputRoute = nil
        #if os(iOS)
            backgroundPause?.stop()
            backgroundPause = nil
        #endif
    }

    /// Ends the stream.
    func stop() {
        native.stop()
    }

    /// Ends the stream and asks the console to enter rest mode.
    func stopWithRest() {
        native.stopWithRest()
    }

    /// Ends the stream for sleep.
    func stopForSleep() {
        native.stopForSleep()
    }

    /// Ends the stream for sleep and asks the console to enter rest mode.
    func stopForSleepWithRest() {
        native.stopForSleepWithRest()
    }

    /// Sends the console's login PIN.
    ///
    /// - Parameter code: The PIN.
    /// - Returns: Whether the console accepted it.
    func submitLoginPIN(_ code: StreamAccessCode) async -> Bool {
        await withCheckedContinuation { continuation in
            native.submitLoginPIN(code.digits) { accepted in
                continuation.resume(returning: accepted)
            }
        }
    }

    /// Sends a couch pad's passcode.
    ///
    /// - Parameters:
    ///   - code: The passcode.
    ///   - pad: The pad.
    /// - Returns: Whether it was sent.
    func submitControllerPasscode(_ code: StreamAccessCode, pad: UInt8) -> Bool {
        native.submitControllerPasscode(code.digits, pad: Int(pad))
    }

    /// Asks the console to show its home screen.
    ///
    /// - Returns: Whether the request was sent.
    func goHome() -> Bool {
        native.goHome()
    }

    /// Sends a change to the console's on-screen keyboard.
    ///
    /// - Parameter command: The change.
    /// - Returns: Whether it was sent.
    func send(_ command: ConsoleKeyboardCommand) -> Bool {
        switch command {
        case .setText(let text):
            native.setKeyboardText(text)
        case .accept(let text):
            native.acceptKeyboardText(text)
        case .reject:
            native.rejectKeyboard()
        }
    }

    /// Chooses an offered cloud datacenter.
    ///
    /// - Parameter name: The datacenter's name.
    /// - Returns: Whether the core took it.
    func selectDatacenter(_ name: String) -> Bool {
        native.selectCloudDatacenter(name)
    }

    #if os(iOS)
        /// Drops a stream's video while the app is in the background and resumes it, with a fresh keyframe, when the
        /// app returns to the foreground. Audio, input and the connection keep running throughout.
        ///
        /// Watching stops on ``stop()`` or when the pause is released, and the video is resumed on ``stop()``.
        @MainActor
        private final class BackgroundVideoPause {
            private let native: CNLiveVideoPlayer
            private var observers: [NSObjectProtocol] = []

            /// Starts following the app's background and foreground changes for one player.
            ///
            /// - Parameter native: The player whose video is dropped while the app is in the background.
            init(native: CNLiveVideoPlayer) {
                self.native = native
                let center = NotificationCenter.default
                observers = [
                    center.addObserver(
                        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.native.videoSuspended = true
                        }
                    },
                    center.addObserver(
                        forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.native.videoSuspended = false
                        }
                    }
                ]
                native.videoSuspended = UIApplication.shared.applicationState == .background
            }

            /// Stops following the app and resumes the video.
            func stop() {
                removeObservers()
                native.videoSuspended = false
            }

            private func removeObservers() {
                for observer in observers {
                    NotificationCenter.default.removeObserver(observer)
                }
                observers = []
            }

            isolated deinit {
                removeObservers()
            }
        }
    #endif
}

extension NativeStreamPlayer {
    /// Sets when decoded frames reach the screen.
    ///
    /// - Parameter timing: The timing V-Sync and frame pacing chose.
    func apply(_ timing: PresentationTiming) {
        native.presentationMode = CNPresentationMode(rawValue: timing.rawValue) ?? .synced
    }

    /// Applies picture and sound settings the stream menu changed.
    ///
    /// - Parameter tuning: The settings.
    func apply(_ tuning: StreamTuningConfiguration) {
        apply(tuning.adjustments, reduceBanding: tuning.reduceBanding)
        if let timing = tuning.presentationTiming {
            apply(timing)
        }
        native.audioVolume = tuning.volume
        if let chatVolume = tuning.chatVolume {
            native.chatVolume = chatVolume
        }
        spatialAudio = tuning.spatialAudio
        applySoundRendering()
        configure(
            output: tuning.upscaledOutput,
            upscaler: tuning.upscaler,
            nativeHeight: tuning.nativeHeight,
            sourceFPS: tuning.sourceFPS,
            // Whether the screen shows a generated rate evenly is worked out in configure, for the stream's own
            // rate, which can differ from the one the tuning was loaded for
            generated120: tuning.presentationFrameRate == .generated120 && !tuning.hdrRequested
                && FrameGenerationSupport.available(height: tuning.nativeHeight),
            chosen: tuning.presentationFrameRate == .generated120
        )
    }

    /// Applies the saved console picture settings for the route and reports the stream it asks for.
    ///
    /// - Parameters:
    ///   - picture: The saved picture settings.
    ///   - ps5: Whether the console is a PS5.
    ///   - route: The picture route the stream uses.
    /// - Returns: The resolution, frame rate and bitrate to ask the console for.
    func configure(for picture: PictureSettings, ps5: Bool,
                   route: PictureSettings.Route) async -> StreamProfile {
        let profile = picture.profile(for: route, ps5: ps5)
        let codec = picture.launchCodec(
            forPS5: ps5,
            route: route,
            displaySupportsHDR: DisplayDynamicRange.supportsHDR
        )
        apply(picture.adjustments, reduceBanding: picture.reduceBanding)
        apply(picture.presentationTiming)
        if !DisplayRefreshRate.showsGeneratedFrames(sourceFPS: 30, height: profile.height) {
            thirtyFrameAdvice = .sharper
        } else if codec == .hevcHDR {
            thirtyFrameAdvice = .sharperAndSmootherWithoutHDR
        } else {
            thirtyFrameAdvice = .sharperAndSmoother
        }
        configure(
            output: profile.upscaledOutput,
            upscaler: picture.upscaler,
            nativeHeight: profile.height,
            sourceFPS: profile.fps,
            generated120: picture.presentationFrameRate == .generated120 && codec != .hevcHDR,
            chosen: picture.presentationFrameRate == .generated120
        )
        @Dependency(\.logger) var logger
        await logger.log(.videoConfigured(
            height: profile.height,
            framesPerSecond: profile.fps,
            megabitsPerSecond: profile.effectiveBitrateMbps,
            codec: codec.title.english,
            dynamicRange: VideoDynamicRange(ps5: ps5, hdrCodec: codec == .hevcHDR)
        ))
        return profile
    }

    /// Sets the picture's output size, upscaler and frame generation.
    ///
    /// - Parameters:
    ///   - output: The upscaled size.
    ///   - upscaler: The upscaler.
    ///   - nativeHeight: The stream's picture height.
    ///   - sourceFPS: The stream's frame rate.
    ///   - generated120: Whether in-between frames are generated, at the fastest rate the screen shows evenly.
    ///   - chosen: Whether frame generation is turned on in the settings, whether or not it can apply here.
    func configure(
        output: UpscaledOutput,
        upscaler: VideoUpscaler,
        nativeHeight: Int,
        sourceFPS: Int = 60,
        generated120: Bool,
        chosen: Bool
    ) {
        let sourceFPS = streamFrameRate ?? sourceFPS
        configuredPicture = ConfiguredPicture(
            output: output,
            upscaler: upscaler,
            nativeHeight: nativeHeight,
            sourceFPS: sourceFPS,
            generated120: generated120,
            chosen: chosen
        )
        let effectiveOutput = output.compatible(with: nativeHeight)
        native.targetOutputHeight = effectiveOutput.height(source: nativeHeight)
        native.sourceFrameRate = sourceFPS
        let upscalerName: String? = if effectiveOutput == .disabled {
            nil
        } else {
            String(describing: upscaler)
        }
        let (rate, key) = configureFrameGeneration(
            sourceFPS: sourceFPS,
            nativeHeight: nativeHeight,
            outputHeight: effectiveOutput.height(source: nativeHeight),
            upscaler: upscalerName
        )
        applyStepDownMemory(for: key, chosen: chosen, generating: generated120 && rate != nil)
        native.frameGenerationEnabled = generated120 && rate != nil
        guard effectiveOutput != .disabled else {
            native.videoUpscaler = .disabled
            return
        }
        switch upscaler {
        case .metalFX:
            native.videoUpscaler = .metalFX
        case .advancedSpatial:
            native.videoUpscaler = .advancedSpatial
        }
    }

    /// Works out the generated rate, the slower one stepping down goes to, and the step down remembered for them.
    ///
    /// - Parameters:
    ///   - sourceFPS: The stream's frame rate.
    ///   - nativeHeight: The stream's picture height.
    ///   - outputHeight: The upscaled output height, or the picture height when not upscaled.
    ///   - upscaler: The upscaler's name, or `nil` when not upscaled.
    /// - Returns: The generated rate, or `nil` when the screen shows none evenly, and what a step down for it is
    ///   remembered under.
    private func configureFrameGeneration(
        sourceFPS: Int,
        nativeHeight: Int,
        outputHeight: Int,
        upscaler: String?
    ) -> (rate: Int?, key: FrameGenerationMemory.Key?) {
        native.sourceFrameRateChanged = { [weak self] frameRate in
            MainActor.assumeIsolated {
                // A stream that turns out at another rate, as a guest stream can, works its rates, fallback and
                // remembered step down out again for the rate it has
                guard let self, let picture = self.configuredPicture, picture.sourceFPS != frameRate else {
                    return
                }
                self.streamFrameRate = frameRate
                self.configure(
                    output: picture.output,
                    upscaler: picture.upscaler,
                    nativeHeight: picture.nativeHeight,
                    sourceFPS: frameRate,
                    generated120: picture.generated120,
                    chosen: picture.chosen
                )
            }
        }
        // Low Power Mode holds a fast screen at 60 Hz, so frames are generated for that from the start, apart from
        // the device at full speed
        let lowPower = Self.lowPowerMode
        let screen = Self.screenMaximum(lowPower: lowPower)
        let rates = PresentationFrameRate.generatedRates(sourceFPS: sourceFPS, displayMaximum: screen)
        configuredLowPower = lowPower
        configuredScreenMaximum = screen
        let rate = rates.last
        native.frameGenerationRate = rate ?? 0
        // Stepping down goes to the next slower rate the screen shows evenly, if there is one
        native.frameGenerationFallbackRate = rates.dropLast().last ?? 0
        let key = rate.map { rate in
            FrameGenerationMemory.Key(
                sourceFPS: sourceFPS,
                rate: rate,
                height: nativeHeight,
                outputHeight: outputHeight,
                upscaler: upscaler,
                fallbackRate: rates.dropLast().last ?? 0,
                lowPower: lowPower
            )
        }
        return (rate, key)
    }

    /// Starts from the step down remembered for the rates, and remembers the ones this stream makes.
    ///
    /// - Parameters:
    ///   - key: What a step down is remembered under, or `nil` when no rate is generated.
    ///   - chosen: Whether frame generation is turned on in the settings.
    ///   - generating: Whether frames are generated, as they are not for HDR or a height the device cannot
    ///     generate.
    private func applyStepDownMemory(for key: FrameGenerationMemory.Key?, chosen: Bool, generating: Bool) {
        if chosen, generatingFrames == false {
            // Turning frame generation on during a stream tries the fastest rate again, even after it proved too
            // slow in earlier streams, as turning it on starts the memory afresh; turned off and on again, it starts
            // where this stream already stepped down to
            if let key, streamStepDowns[key] == nil {
                frameGenerationMemory.forget(key)
            }
            native.rememberedStepDown = key.flatMap { streamStepDowns[$0] } ?? 0
        } else if key != stepDownKey {
            if carriesStepOff, let key {
                streamStepDowns[key] = 2
            }
            // A stream, or a new screen or picture size, starts from what proved too slow for it before, in
            // earlier streams or earlier in this one
            native.rememberedStepDown = key.map {
                max(frameGenerationMemory.stepDown(for: $0), streamStepDowns[$0] ?? 0)
            } ?? 0
        }
        // Only a stream that shows generated frames counts toward two in a row, once they are shown: not a launch
        // that never connects, or rates configured and left before any frame was generated
        if generating, let key, !startedKeys.contains(key) {
            native.frameGenerationStarted = { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.stepDownKey == key, !self.startedKeys.contains(key) else {
                        return
                    }
                    self.startedKeys.append(key)
                    self.frameGenerationMemory.streamStarted(for: key)
                }
            }
        } else {
            native.frameGenerationStarted = nil
        }
        stepDownKey = key
        generatingFrames = chosen
        // A step down is filed under what was configured when it was set up, not what is configured once the
        // report arrives
        let memory = frameGenerationMemory
        native.frameGenerationSteppedDown = key.map { key in
            { [weak self, weak native] stepDown in
                // Only for the stream rate it was set up for: a guest stream can turn out at another rate
                guard native?.sourceFrameRate == key.sourceFPS else {
                    return
                }
                MainActor.assumeIsolated {
                    guard let self else {
                        return
                    }
                    // Stepping down before a generated frame was shown on time still makes this a stream for
                    // these rates
                    if !self.startedKeys.contains(key) {
                        self.startedKeys.append(key)
                        memory.streamStarted(for: key)
                    }
                    self.streamStepDowns[key] = max(self.streamStepDowns[key] ?? 0, stepDown)
                    memory.remember(stepDown, for: key)
                }
            }
        }
    }

    /// Sets brightness, contrast, saturation, gamma, HDR brightness and banding reduction.
    ///
    /// - Parameters:
    ///   - adjustments: The adjustments.
    ///   - reduceBanding: Whether banding is smoothed.
    func apply(_ adjustments: PictureAdjustments, reduceBanding: Bool) {
        native.setPictureBrightness(
            Float(adjustments.brightness),
            contrast: Float(adjustments.contrast),
            saturation: Float(adjustments.saturation),
            gamma: Float(adjustments.gamma),
            hdrReferenceWhite: Float(adjustments.hdrReferenceWhiteNits),
            deband: reduceBanding
        )
    }

    /// Applies the saved sound settings.
    ///
    /// - Parameters:
    ///   - sound: The settings.
    ///   - audio3D: Whether the stream can carry the console's 3D audio at the Takion version it asks for, or `nil`
    ///     when it never can; the version the stream agrees settles it once the session connects.
    ///   - controllerSpeakerAvailable: Whether the stream can carry controller speaker sounds.
    func apply(_ sound: SoundSettings, audio3D: StreamAudio3D?, controllerSpeakerAvailable: Bool = false) {
        native.audioOutputDevice = sound.outputDevice
        native.audioVolume = sound.volume
        native.chatVolume = sound.chatVolume
        native.audioBufferMilliseconds = sound.bufferMilliseconds
        native.requestedAudioChannels = 2
        native.controllerSpeakerEnabled = sound.controllerSpeaker && controllerSpeakerAvailable
        spatialAudio = sound.spatialAudio
        self.audio3D = audio3D
        applySoundRendering()
    }

    /// Switches the stream's sound or picture off.
    ///
    /// - Parameter media: Which media play.
    func apply(_ media: StreamMedia) {
        native.streamAudioDisabled = !media.sound
        native.streamVideoDisabled = !media.picture
    }

    /// Shows a diagnostic overlay on the picture.
    ///
    /// - Parameter mode: The overlay.
    func applyVideoAnalysis(_ mode: StreamVideoAnalysisMode) {
        switch mode {
        case .off:
            native.videoDiagnosticMode = .off
        case .hdrHeatmap:
            native.videoDiagnosticMode = .hdrHeatmap
        case .highlightClipping:
            native.videoDiagnosticMode = .highlightClipping
        }
    }

    /// Tells the player where the statistics show, drawing them into the picture when asked to.
    ///
    /// - Parameter placement: Where they show.
    /// - Returns: Whether they are drawn into the picture; when asked to but not, they show over it instead.
    func applyStatistics(_ placement: StreamStatisticsPlacement) -> Bool {
        switch placement {
        case .hidden:
            native.statisticsOverPicture = false
            native.setStatisticsImage(nil, windowFrame: .null)
            return false
        case .overPicture:
            native.statisticsOverPicture = true
            native.setStatisticsImage(nil, windowFrame: .null)
            return false
        case let .inPicture(image, frame):
            let drawn = native.setStatisticsImage(image, windowFrame: frame)
            native.statisticsOverPicture = !drawn
            return drawn
        }
    }

    private func applySoundRendering() {
        let rendering = spatialAudio.rendering(
            for: AudioOutputs.kind(device: native.audioOutputDevice),
            audio3DAvailable: audio3D?.available ?? false
        )
        native.audio3DEnabled = rendering == .audio3D
        native.audioSpatialEnabled = rendering == .spatial
    }

    private static func keyboard(_ kind: CNKeyboardEvent, text: String) -> ConsoleKeyboardSignal? {
        switch kind {
        case .opened:
            .opened(text)
        case .textChanged:
            .textChanged(text)
        case .remoteClosed:
            .closed
        @unknown default:
            nil
        }
    }

    private static func read(_ surface: CNSurfaceStatistics, into statistics: inout RenderStatistics) {
        statistics.submitted = Int(surface.submitted)
        statistics.completed = Int(surface.completed)
        statistics.rejected = Int(surface.rejected)
        statistics.noDrawable = Int(surface.noDrawable)
        statistics.generatedDrops = Int(surface.generatedDrops)
        statistics.replacedFrames = Int(surface.replacedFrames)
        statistics.idleTicks = Int(surface.idleTicks)
        statistics.refreshTicks = Int(surface.refreshTicks)
        statistics.refreshTickMicroseconds = Int(surface.refreshTickMicroseconds)
        statistics.requestedTickRates = Int(surface.requestedTickRates)
        statistics.deadlineMisses = Int(surface.deadlineMisses)
        statistics.presentTiming.sequence = surface.presentTimingSequence
        statistics.presentTiming.meanMilliseconds = surface.presentMeanMilliseconds
        statistics.presentTiming.p95Milliseconds = surface.presentP95Milliseconds
        statistics.presentTiming.bestMilliseconds = surface.presentBestMilliseconds
        statistics.presentTiming.intervals = [
            Int(surface.presentIntervals8), Int(surface.presentIntervals17),
            Int(surface.presentIntervals25), Int(surface.presentIntervals33)
        ]
        statistics.presentTiming.repeats = Int(surface.presentRepeats)
        statistics.presentTiming.shortestStepMilliseconds = surface.presentShortestStepMilliseconds
        statistics.presentTiming.stages = [
            surface.presentQueuedMilliseconds, surface.presentDispatchMilliseconds,
            surface.presentGPUWaitMilliseconds, surface.presentGPUMilliseconds,
            surface.presentToScreenMilliseconds, surface.presentTargetMilliseconds
        ]
        statistics.presentTiming.firstMotionMeanMilliseconds = surface.presentMotionMeanMilliseconds
        statistics.presentTiming.firstMotionP95Milliseconds = surface.presentMotionP95Milliseconds
        statistics.gpuError = surface.gpuError
        statistics.spatialUpscaling = surface.spatialUpscaling.boolValue
        statistics.advancedSpatial = surface.advancedSpatial.boolValue
        statistics.advancedBudgetFallback = surface.advancedBudgetFallback.boolValue
        statistics.sourceWidth = Int(surface.sourceWidth)
        statistics.sourceHeight = Int(surface.sourceHeight)
        statistics.outputWidth = Int(surface.outputWidth)
        statistics.outputHeight = Int(surface.outputHeight)
        statistics.tenBit = surface.tenBit.boolValue
        statistics.perceptualQuantizer = surface.pq.boolValue
        statistics.bt2020 = surface.bt2020.boolValue
        statistics.layerHDR = surface.layerHDR.boolValue
        statistics.toneMapSource = surface.toneMapSource.rawValue
        statistics.contentPeakNits = surface.contentPeakNits
        statistics.streamHDRMetadata = Int(surface.streamHDRMetadata)
        let words = [surface.seiTypes.0, surface.seiTypes.1, surface.seiTypes.2, surface.seiTypes.3]
        statistics.seiTypes = (0 ..< 256).filter { words[$0 / 64] & (1 << UInt64($0 % 64)) != 0 }
        statistics.referenceWhiteNits = surface.referenceWhiteNits
        statistics.gpuMilliseconds = surface.gpuMilliseconds
        statistics.presentationFrameRate = surface.presentationFrameRate
        statistics.presentation = PresentationTiming(rawValue: surface.presentationMode) ?? .synced
        statistics.statisticsOverPicture = surface.statisticsOverPicture.boolValue
        statistics.windowed = surface.windowed.boolValue
        statistics.displayMaximumFPS = surface.displayMaximumFPS
        statistics.presentTiming.screenMaximumFPS = surface.displayMaximumFPS
        statistics.displayMaximumEDR = surface.displayMaximumEDR
        statistics.toneMapHeadroom = surface.toneMapHeadroom
        statistics.displayPotentialEDR = surface.displayPotentialEDR
        statistics.light = light(of: surface)
    }

    /// The light levels the surface measured, in the stream and on the screen.
    private static func light(of surface: CNSurfaceStatistics) -> StreamLightLevels {
        var light = StreamLightLevels()
        light.measurements = Int(surface.lightMeasurements)
        light.seconds = surface.lightSeconds
        light.peakNits = surface.lightPeakNits
        light.averageNits = surface.lightAverageNits
        light.abovePercent = surface.lightAbovePercent
        light.maxCLL = surface.maxCLL
        light.maxFALL = surface.maxFALL
        light.sessionAbovePercent = surface.sessionAbovePercent
        light.sessionNearWhitePercent = surface.sessionNearWhitePercent
        light.markerNits = surface.markerNits
        light.outputPeak = surface.outputPeak
        light.maxOutput = surface.maxOutput
        light.markerOutput = surface.markerOutput
        light.outputShare = surface.outputShare
        light.maxOutputShare = surface.maxOutputShare
        light.markerFollowsPointer = surface.markerFollowsPointer.boolValue
        light.markerVisible = surface.markerVisible.boolValue
        return light
    }

    private static func read(_ requested: CNRequestedStream, into statistics: inout RenderStatistics) {
        statistics.requestedHeight = requested.height
        statistics.requestedFPS = requested.fps
        statistics.requestedBitrate = requested.bitrate
        statistics.requestedHEVC = requested.hevc.boolValue
        statistics.requestedHDR = requested.hdr.boolValue
        statistics.route = requested.route.rawValue
        statistics.routeConsole = requested.console.rawValue
        statistics.streamSeconds = requested.streamSeconds
    }

    private static func progress(_ progress: OperationProgress) -> StreamProgress {
        StreamProgress(
            queuePosition: progress.queuePosition,
            bandwidth: progress.bandwidth,
            reconnecting: progress.reconnecting,
            detail: progress
        )
    }
}

extension NativeStreamPlayer {
    /// Asks the cloud console to use these PlayStation accessibility settings when the stream starts.
    ///
    /// - Parameter accessibility: The settings with every device default filled in.
    func request(_ accessibility: PlayStationAccessibilitySettings.Resolved) {
        native.cloudScreenReader = accessibility.screenReader
        native.cloudScreenReaderSpeed = accessibility.screenReaderSpeed
        native.cloudScreenReaderVolume = accessibility.screenReaderVolume
        native.cloudTextSize = accessibility.textSize
        native.cloudBoldText = accessibility.boldText
        native.cloudHigherContrast = accessibility.higherContrast
    }
}
