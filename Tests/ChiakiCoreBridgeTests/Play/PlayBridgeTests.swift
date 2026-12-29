import enum ChiakiBridge.chiaki_bridge
import enum ChiakiBridge.libchiaking
import ChiakiCoreBridge
import ChiakiModels
import Testing

@Test func modelConstantsMatchTheBridge() {
    #expect(InternetConnectionSettings.portGuessRange == PlayBridge.portGuessRange)
    #expect(InternetConnectionSettings.defaultPortGuessCount == PlayBridge.defaultPortGuesses)
    #expect(SoundSettings.bufferRange == PlayBridge.audioBufferRange)
    #expect(SoundSettings.defaultBufferMilliseconds == PlayBridge.defaultAudioBufferMilliseconds)
}

@Test func only3DAudioFromTakion15OnWhichTheBuildGivesPS5AndPS5Cloud() {
    let built = SoundTarget.allCases.filter {
        PlayBridge.supportsAudio3D(takion: PlayBridge.takionVersion($0.takionTarget, chosen: 0))
    }
    #expect(built == [.ps5, .psCloud])
    #expect(!PlayBridge.supportsAudio3D(takion: 12))
    #expect(PlayBridge.supportsAudio3D(takion: 15))
    #expect(PlayBridge.takionVersion(.localPS5, chosen: 12) == 12)
}

@Test func aConsolesOwnTakionChoiceWinsOverItsTargets() {
    var developer = DeveloperSettings()
    developer[.localPS5] = 19
    #expect(developer.takionVersion(for: .localPS5) == 19)
    #expect(developer.takionVersion(for: .localPS5, console: 12) == 12)
    #expect(DeveloperSettings().takionVersion(for: .localPS5) == DeveloperSettings.automaticTakionVersion)
}

@Test func everyTakionTargetHasABuiltVersionAnswer() {
    for target in TakionTarget.allCases {
        _ = PlayBridge.builtProtocolVersion(target)
    }
}
