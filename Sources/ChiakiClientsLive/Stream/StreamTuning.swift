import enum ChiakiBridge.chiaki_bridge
import enum ChiakiBridge.libchiaking
import ChiakiClients
import ChiakiCoreBridge
import ChiakiModels
import ChiakiPersistence
import Dependencies
import Foundation
import PlatformUI

/// Reads and writes the account's stored console, cloud and sound settings for the stream menu's tuning.
enum StreamTuning {
    /// Reads the saved picture and sound settings for a stream context into a tuning configuration.
    ///
    /// - Parameter context: The kind of stream.
    /// - Returns: The configuration.
    /// - Throws: The error the settings storage throws.
    static func load(_ context: StreamTuningContext) async throws -> StreamTuningConfiguration {
        @Dependency(\.accountService) var accountService
        let sound = (try? await accountService.storage().settings.value(SettingKeys.sound)) ??
            SoundSettings()
        switch context {
        case let .console(route, ps5):
            let value = try await accountService.storage().settings.value(SettingKeys.picture)
            let profile = value.profile(for: route, ps5: ps5)
            let generationAvailable = await Self.generatesFrames(fps: profile.fps, height: profile.height)
            return StreamTuningConfiguration(
                presentationFrameRate: value.presentationFrameRate,
                generatedFrameRate: value.generatedFrameRate,
                upscaledOutput: profile.upscaledOutput,
                vsync: Self.vsync(value.vsync),
                framePacing: value.framePacing,
                upscaler: value.upscaler,
                nativeHeight: profile.height,
                sourceFPS: profile.fps,
                frameGenerationAvailable: generationAvailable,
                hdrRequested: value.launchCodec(
                    forPS5: ps5,
                    route: route,
                    displaySupportsHDR: await DisplayDynamicRange.supportsHDR
                ) == .hevcHDR,
                videoFit: value.videoFit,
                adjustments: value.adjustments,
                reduceBanding: value.reduceBanding,
                volume: sound.volume,
                spatialAudio: sound.spatialAudio,
                audio3DAvailable: Self.audio3DAvailable(context),
                launch: .console(value, route: route, ps5: ps5),
                launchOptions: .console(ps5: ps5)
            )
        case .cloud(let service):
            return try await cloud(service, sound: sound, context: context)
        case .guest:
            return StreamTuningConfiguration(
                volume: sound.volume,
                spatialAudio: sound.spatialAudio,
                audio3DAvailable: Self.audio3DAvailable(context)
            )
        }
    }

    /// Reads the saved cloud picture settings for a service into a tuning configuration.
    ///
    /// - Parameters:
    ///   - service: The cloud service.
    ///   - sound: The saved sound settings.
    ///   - context: The kind of stream.
    /// - Returns: The configuration.
    /// - Throws: The error the settings storage throws.
    private static func cloud(
        _ service: String,
        sound: SoundSettings,
        context: StreamTuningContext
    ) async throws -> StreamTuningConfiguration {
        @Dependency(\.accountService) var accountService
        let value = try await accountService.storage().settings.value(SettingKeys.cloudPicture)
        let height = value.height(for: service)
        let generationAvailable = await Self.generatesFrames(fps: 60, height: height)
        return StreamTuningConfiguration(
            presentationFrameRate: value.presentationFrameRate,
            generatedFrameRate: value.generatedFrameRate,
            upscaledOutput: value.output(for: service),
            vsync: Self.vsync(value.vsync),
            framePacing: value.framePacing,
            upscaler: value.upscaler,
            nativeHeight: height,
            frameGenerationAvailable: generationAvailable,
            videoFit: value.videoFit,
            adjustments: value.adjustments,
            reduceBanding: value.reduceBanding,
            volume: sound.volume,
            chatVolume: service == "pscloud"
                ? nil
                : sound.chatVolume,
            spatialAudio: sound.spatialAudio,
            audio3DAvailable: Self.audio3DAvailable(context),
            launch: .cloud(value, service: service),
            launchOptions: .cloud(service)
        )
    }

    /// Writes a tuning configuration back to the sound settings and the context's picture settings.
    ///
    /// - Parameters:
    ///   - context: The kind of stream.
    ///   - configuration: The tuning to save.
    /// - Throws: The error the settings storage throws.
    static func save(
        _ context: StreamTuningContext,
        _ configuration: StreamTuningConfiguration
    ) async throws {
        @Dependency(\.accountService) var accountService
        if let saved = try? await accountService.storage().settings.value(SettingKeys.sound),
           let sound = Self.sound(saved, tunedBy: configuration) {
            try await accountService.storage().settings.save(sound, for: SettingKeys.sound)
        }
        switch context {
        case let .console(route, ps5):
            var value = try await accountService.storage().settings.value(SettingKeys.picture)
            value = configuration.launch.applied(to: value, route: route, ps5: ps5)
            value.presentationFrameRate = configuration.presentationFrameRate
            value.generatedFrameRate = configuration.generatedFrameRate
            value[route].upscaledOutput = configuration.upscaledOutput
            value.upscaler = configuration.upscaler
            Self.applyTiming(configuration, vsync: &value.vsync, framePacing: &value.framePacing)
            value.videoFit = configuration.videoFit
            value.adjustments = configuration.adjustments
            value.reduceBanding = configuration.reduceBanding
            try await accountService.storage().settings.save(
                value.normalized(),
                for: SettingKeys.picture
            )
        case .cloud(let service):
            var value = try await accountService.storage().settings.value(SettingKeys.cloudPicture)
            value = configuration.launch.applied(to: value, service: service)
            value.presentationFrameRate = configuration.presentationFrameRate
            value.generatedFrameRate = configuration.generatedFrameRate
            if service == "pscloud" {
                value.upscaledOutput = configuration.upscaledOutput
            } else {
                value.psNowUpscaledOutput = configuration.upscaledOutput
            }
            value.upscaler = configuration.upscaler
            Self.applyTiming(configuration, vsync: &value.vsync, framePacing: &value.framePacing)
            value.videoFit = configuration.videoFit
            value.adjustments = configuration.adjustments
            value.reduceBanding = configuration.reduceBanding
            try await accountService.storage().settings.save(
                value.normalized(),
                for: SettingKeys.cloudPicture
            )
        case .guest:
            break
        }
    }

    /// The V-Sync setting the menu offers: a Mac's, while iPhone and iPad always wait for the refresh.
    ///
    /// - Parameter saved: The saved V-Sync setting.
    /// - Returns: The setting on a Mac, else `nil`.
    static func vsync(_ saved: Bool) -> Bool? {
        #if os(macOS)
            saved
        #else
            nil
        #endif
    }

    /// Writes the menu's V-Sync and frame delivery back to saved picture settings, leaving those it does not
    /// offer as they are.
    ///
    /// - Parameters:
    ///   - configuration: The tuning to save.
    ///   - vsync: The saved V-Sync setting.
    ///   - framePacing: The saved frame delivery setting.
    static func applyTiming(
        _ configuration: StreamTuningConfiguration,
        vsync: inout Bool,
        framePacing: inout Bool
    ) {
        if let chosen = configuration.vsync {
            vsync = chosen
        }
        if let chosen = configuration.framePacing {
            framePacing = chosen
        }
    }

    /// Whether frame generation is offered for a stream: this device can generate its frames and the screen
    /// can show twice its frame rate.
    ///
    /// - Parameters:
    ///   - fps: The stream's frame rate.
    ///   - height: The stream's height in pixels.
    /// - Returns: `true` when frames can be generated and shown.
    static func generatesFrames(fps: Int, height: Int) async -> Bool {
        await DisplayRefreshRate.showsGeneratedFrames(sourceFPS: fps, height: height)
    }

    /// Whether the core plays the console's 3D audio for a kind of stream at this build's Takion version, until the
    /// running stream says what it carries at the version it uses.
    ///
    /// - Parameter context: The kind of stream.
    /// - Returns: `false` for a guest and below Takion 15.
    static func audio3DAvailable(_ context: StreamTuningContext) -> Bool {
        context.soundTarget.map {
            PlayBridge.supportsAudio3D(takion: PlayBridge.builtProtocolVersion($0.takionTarget))
        } ?? false
    }

    /// Applies a tuning configuration's volume, party chat volume and spatial audio to saved sound settings.
    /// - Parameters:
    ///   - saved: The sound settings currently stored.
    ///   - configuration: The tuning whose sound values to apply.
    /// - Returns: The normalized settings to store, or `nil` when nothing would change.
    static func sound(_ saved: SoundSettings, tunedBy configuration: StreamTuningConfiguration)

        -> SoundSettings? {
        var sound = saved
        sound.volume = configuration.volume
        if let chatVolume = configuration.chatVolume {
            sound.chatVolume = chatVolume
        }
        sound.spatialAudio = configuration.spatialAudio
        let normalized = sound.normalized()
        guard normalized != saved else {
            return nil
        }
        return normalized
    }
}
