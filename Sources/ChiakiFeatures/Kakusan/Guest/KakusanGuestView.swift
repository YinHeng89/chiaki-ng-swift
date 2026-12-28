import ChiakiModels
import ComposableArchitecture
import MenuFocus
import PlatformUI
import SwiftUI

/// The guest's screen: the joining card, then the shared stream.
struct KakusanGuestView: View {
    @Environment(\.menuNavigator) private var navigator
    @Environment(\.streamStopTrace) private var stopTrace
    /// The focus of the stream chrome's own button.
    enum ChromeFocus: Hashable {
        /// The back button.
        case back
    }

    /// The guest.
    @Bindable var store: StoreOf<KakusanGuestFeature>
    /// The voice chat on this device, which the stream menu's Voice chat panel controls while it joins or is live.
    var voiceChat: StreamVoiceChat?
    @MenuFocusState private var chromeFocus: ChromeFocus?
    /// Whether the on-screen gamepad or touchpad shows over the picture.
    @State private var gamepadCovers = false
    @Environment(\.streamChromeVisibleCorners) private var chromeCorners

    var body: some View {
        ZStack {
            if case .streaming(_, let stream) = store.join.phase {
                streaming(stream)
            } else {
                StreamLoadingBackdrop(background: .ambient)
                KakusanModal(
                    width: 580,
                    dims: false,
                    controls: store.controls,
                    move: { store.send(.view(.moved($0))) },
                    activate: { store.send(.view(.controlActivated($0))) },
                    back: { store.send(.view(.backPressed)) },
                    content: {
                        KakusanGuestCard(store: store)
                    }
                )
            }
            if let remember = store.scope(state: \.remember, action: \.remember.presented) {
                KakusanRememberCard(store: remember, title: .kakusanRememberHostTitle)
            }
        }
        .overlay(alignment: .topLeading) {
            if returnsToLibrary {
                StreamChromeBackButton(
                    title: .kakusanGuestBackToLibrary,
                    focus: $chromeFocus,
                    focusValue: .back,
                    move: { _ in
                    },
                    action: {
                        store.send(.view(.backPressed))
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(StreamNavigationMirror(active: store.controllerNavigationActive))
        .appConfirmation(leaveConfirmation) {
            store.send(.view(.leaveConfirmed))
        } cancel: {
            store.send(.view(.leaveDismissed))
        }
    }

    private var returnsToLibrary: Bool {
        switch store.join.phase {
        case .entering, .ended:
            store.remember == nil
        default:
            false
        }
    }

    private var leaveConfirmation: AppConfirmation? {
        guard store.leavePrompt == .confirming else {
            return nil
        }
        return AppConfirmation(
            title: .kakusanGuestLeaveConfirm,
            systemImage: "person.badge.minus",
            confirmTitle: .kakusanGuestLeave,
            tone: .destructive
        )
    }

    @ViewBuilder
    private func streaming(_ stream: KakusanGuestStream) -> some View {
        let playing = KakusanGuestFeature.playing(stream.video)
        ZStack {
            Color.black
            StreamSurfaceView(surface: store.surface, videoFit: VideoFit())
            if !playing {
                StreamLoadingView(status: .kakusanGuestWaitingForVideo, activeStep: 3, stepCount: 4) {
                    stopTrace.record(.console, "the guest connecting screen's cancel")
                    store.send(.leave)
                }
            }
        }
        // The gamepad, the chrome and an open menu make the system composite every frame, which drops generated frames for
        // reasons that say nothing of the device
        .onPreferenceChange(PictureCoveredKey.self) { covered in
            Task { @MainActor in
                gamepadCovers = covered
            }
        }
        .onChange(
            of: playing &&
                (gamepadCovers || !chromeCorners.isEmpty || store.streamMenu?.navigation.isActive == true),
            initial: true
        ) {
            _, covered in
            store.send(.view(.pictureCovered(covered)))
        }
        .onDisappear {
            store.send(.view(.pictureCovered(false)))
        }
        .overlay {
            if playing, let menu = store.scope(state: \.streamMenu, action: \.streamMenu) {
                StreamMenuOverlay(store: menu, stopTitle: .kakusanGuestLeaveGame, voiceChat: voiceChat)
                StreamExitConfirmationOverlay(
                    store: menu,
                    stream: .console,
                    leaveTitle: .kakusanGuestLeaveGame
                )
            }
        }
        .onMenuExitCommand {
            guard !(navigator?.inputGate.isBlocking ?? false) else {
                return
            }
            if !PlaybackWindowControl.leaveFullScreen() {
                requestLeave("Escape")
            }
        }
    }

    private func requestLeave(_ source: String) {
        stopTrace.record(.console, source)
        guard store.streamMenu != nil else {
            store.send(.leave)
            return
        }
        store.send(.streamMenu(.requestExit(source)))
    }
}
