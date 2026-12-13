import SwiftUI

/// Speech mode's switch in the session's navigation bar, beside Talk: a
/// speaker, filled in the accent colour while on, with waves moving while it
/// reads. Off by default, remembered for this session on this iPhone.
///
/// Switching it on the first time without the voice model asks whether to
/// download it (575 MB), as Read aloud does; meanwhile, and if declined, the
/// iPhone's own voice reads.
struct SpeechModeToolbarButton: View {
    let model: SessionDetailViewModel
    let serverID: UUID

    @State private var askDownload = false
    private var center: SpeechModeCenter { SpeechModeCenter.shared }
    private var models: ModelPackStore { VoiceModelStore.shared }

    var body: some View {
        let isOn = center.isOn(server: serverID, conversation: model.conversationID)
        SpeechModeSymbol(isOn: isOn, isSpeaking: isOn && center.isSpeaking(model)) {
            tap(isOn: isOn)
        }
        .alert("Download the voice?", isPresented: $askDownload) {
            Button("Download 575 MB") {
                models.start()
                turnOn()
            }
            Button("Use the System Voice") { turnOn() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Speech mode sounds best with the on-device Hebrew and English voice (BlueTTS), a one-time 575 MB download. Until it is ready the iPhone’s own voice reads. You can manage it in Settings › Voice.")
        }
    }

    private func tap(isOn: Bool) {
        if isOn {
            center.setOn(false, model: model, server: serverID)
            return
        }
        let modelBusy: Bool = {
            switch models.state {
            case .ready, .downloading, .verifying: return true
            default: return false
            }
        }()
        if !modelBusy, !VoicePrefs.askedDownload {
            VoicePrefs.askedDownload = true
            askDownload = true
            return
        }
        turnOn()
    }

    private func turnOn() {
        center.setOn(true, model: model, server: serverID)
    }
}

/// The speaker itself (the screenshots draw it without a session).
struct SpeechModeSymbol: View {
    let isOn: Bool
    var isSpeaking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "speaker.wave.2.fill" : "speaker.slash")
                .foregroundStyle(isOn ? Theme.accent : Theme.textSecondary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.variableColor.iterative, isActive: isSpeaking)
        }
        .accessibilityLabel(Text("Speech mode"))
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .accessibilityHint(Text("While on, this session’s replies are read aloud as they arrive, also with the screen locked."))
    }
}

/// Ties the session screen to speech mode: the screen on screen is the
/// session speech mode follows (until it goes, in the foreground), and what
/// the screen shows and sends reaches it. A modifier of its own, so the
/// screen's long modifier chain gains one call.
struct SpeechModeSessionBinding: ViewModifier {
    let model: SessionDetailViewModel
    let serverID: UUID

    private var center: SpeechModeCenter { SpeechModeCenter.shared }

    private var screen: SpeechModeScreen {
        SpeechModeScreen(loaded: model.phase == .loaded, current: model.freshness == .current,
                         inFlight: model.isInFlight, serverRunning: model.summary?.status == .inProgress,
                         suspended: model.isSuspended)
    }

    private var outgoing: SpeechModeSendDetector.Outgoing {
        SpeechModeSendDetector.Outgoing(
            prompts: Set(model.pendingUserTurns.map(\.id)),
            intoTurn: Set(model.insertedNotes.map(\.id.uuidString)),
            queued: Set(model.queuedMessages.map(\.id.uuidString)))
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                center.bind(model: model, server: serverID)
                center.observeScreen(screen, model: model)
                center.outgoing(outgoing, model: model)
            }
            .onDisappear { center.unbind(model: model) }
            .onChange(of: model.conversationID) { _, _ in center.bind(model: model, server: serverID) }
            .onChange(of: screen, initial: true) { _, state in center.observeScreen(state, model: model) }
            .onChange(of: outgoing, initial: true) { _, sent in center.outgoing(sent, model: model) }
            .onChange(of: model.summary?.trimmedTitle) { _, title in center.setTitle(title, model: model) }
            .onChange(of: DictationController.shared.phase == .recording, initial: true) { _, recording in
                center.setDictating(recording)
            }
    }
}
