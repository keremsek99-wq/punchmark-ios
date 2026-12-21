import SwiftUI
import UIKit
import AVFoundation
import Speech
import Combine

/// Preserve the current input verbatim. Overlong transcripts must be edited explicitly.
struct DictationDraft {
    let addition: String
    let available: Int
    let combined: String?

    init(note: String, transcript: String, limit: Int) {
        let fragment = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = note.last.map { $0.isWhitespace ? "" : " " } ?? ""
        let remaining = max(0, limit) - note.count - separator.count
        addition = fragment
        available = max(0, remaining)
        combined = !fragment.isEmpty && fragment.count <= remaining ? note + separator + fragment : nil
    }
}

struct DictationButton: View {
    @Binding var text: String
    let limit: Int
    @State private var presented = false

    var body: some View {
        Button("Dictate", systemImage: "mic") { presented = true }
            .buttonStyle(.borderless)
            .disabled(DictationDraft(note: text, transcript: "", limit: limit).available == 0)
            .sheet(isPresented: $presented) {
                DictationSheet(text: $text, limit: limit)
            }
    }
}

@MainActor
private struct DictationSheet: View {
    @Binding var text: String
    let limit: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var mic = FieldMicrophone()

    private var draft: DictationDraft {
        DictationDraft(note: text, transcript: mic.transcript, limit: limit)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Language", selection: $mic.localeID) {
                        ForEach(FieldMicrophone.languages, id: \.self) { id in
                            Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                        }
                    }
                    .disabled(mic.phase != .ready)
                    switch mic.phase {
                    case .requesting:
                        ProgressView("Checking permissions…")
                    case .listening:
                        Button("Stop listening", systemImage: "stop.circle.fill") { mic.stop() }
                            .foregroundStyle(.red)
                    case .finishing:
                        ProgressView("Finishing transcription…")
                    case .ready:
                        Button("Start listening", systemImage: "mic.fill") { mic.start() }
                    case .review:
                        Button("Discard take and try again", role: .destructive) { mic.discard() }
                    }
                    if let message = mic.message {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("On-device recognition only. A take lasts up to 50 seconds. No audio file is saved.")
                }
                Section {
                    if mic.phase == .review {
                        TextField("Review your words", text: $mic.transcript, axis: .vertical)
                            .lineLimit(3...12)
                    } else {
                        Text(mic.transcript.isEmpty ? "Your words will appear here." : mic.transcript)
                            .foregroundStyle(mic.transcript.isEmpty ? Color.secondary : Color.primary)
                    }
                    if draft.addition.count > draft.available {
                        Text("Shorten the take by \(draft.addition.count - draft.available) characters.")
                            .foregroundStyle(.red).font(.callout)
                    }
                } header: {
                    Text("New text · \(draft.addition.count) / \(draft.available)")
                } footer: {
                    Text("Insert adds this text to the end of your note. Cancel discards the take.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Dictate note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { mic.discard(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert") {
                        guard mic.phase == .review, let value = draft.combined else { return }
                        text = value
                        mic.discard()
                        dismiss()
                    }.disabled(mic.phase != .review || draft.combined == nil)
                }
            }
        }
        .onDisappear { mic.discard() }
        .onChange(of: scene) { _, phase in
            if phase == .background || (phase == .inactive && mic.phase == .listening) {
                mic.interrupt()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                mic.interrupt()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { note in
            if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                mic.interrupt()
            }
        }
    }
}

@MainActor
private final class FieldMicrophone: ObservableObject {
    enum Phase { case ready, requesting, listening, finishing, review }
    static let languages = Array(Set(["en_US", Locale.current.identifier])).sorted()
    private static weak var owner: FieldMicrophone?
    @Published var localeID = Locale.current.identifier
    @Published var transcript = ""
    @Published private(set) var phase: Phase = .ready
    @Published private(set) var message: String?
    private var take: UUID?
    private var audio: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var timeout: Task<Void, Never>?
    private var ownsSession = false

    func start() {
        guard phase == .ready else { return }
        guard Self.owner == nil else {
            message = "Finish the other dictation first."
            return
        }
        guard ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"].allSatisfy({
            (Bundle.main.object(forInfoDictionaryKey: $0) as? String)?.isEmpty == false
        }) else {
            message = "Dictation is not configured in this build. Type the note instead."
            return
        }
        guard let speech = SFSpeechRecognizer(locale: Locale(identifier: localeID)),
              speech.supportsOnDeviceRecognition else {
            message = "Offline recognition is unavailable for this language on this device. Try another language or type the note."
            return
        }
        let token = UUID()
        Self.owner = self
        take = token
        phase = .requesting
        message = nil
        Task { [weak self] in
            let access = await Self.speechAccess()
            guard let self, self.take == token else { return }
            guard access else {
                self.finish("Allow Speech Recognition in Settings → Privacy & Security, or type the note.")
                return
            }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard self.take == token else { return }
            guard allowed else {
                self.finish("Allow Microphone in Settings → Privacy & Security, or type the note.")
                return
            }
            guard UIApplication.shared.applicationState == .active else {
                self.finish("Tap Start listening again when ready.")
                return
            }
            do { try self.record(speech, token: token) }
            catch { self.finish("The microphone could not start. Check the audio input and try again.") }
        }
    }

    nonisolated private static func speechAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    // AVAudioEngine delivers buffers on an audio thread, outside the UI actor.
    nonisolated private static func attach(_ node: AVAudioInputNode, request: SFSpeechAudioBufferRecognitionRequest) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            request.append(buffer)
        }
    }

    private func record(_ speech: SFSpeechRecognizer, token: UUID) throws {
        guard speech.supportsOnDeviceRecognition, speech.isAvailable else {
            finish("Offline recognition is unavailable. Try again later or type the note.")
            return
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        ownsSession = true
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard session.isInputAvailable, format.sampleRate > 0, format.channelCount > 0 else {
            finish("No microphone input is available.")
            return
        }
        let stream = SFSpeechAudioBufferRecognitionRequest()
        stream.requiresOnDeviceRecognition = true
        stream.shouldReportPartialResults = true
        stream.taskHint = .dictation
        request = stream
        recognizer = speech
        speech.queue = .main
        recognition = speech.recognitionTask(with: stream) { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let complete = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, self.take == token else { return }
                if let words, !words.isEmpty { self.transcript = words }
                if complete { self.finish() }
                else if failed { self.finish("Recognition stopped. Review any captured words or try again.") }
            }
        }
        Self.attach(input, request: stream)
        audio = engine
        engine.prepare()
        try engine.start()
        phase = .listening
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(50)) } catch { return }
            if self?.take == token { self?.stop() }
        }
    }

    func stop() {
        guard phase == .listening, let token = take else { return }
        phase = .finishing
        silence()
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if self?.take == token { self?.finish("Check the last words before inserting.") }
        }
    }

    func interrupt() {
        guard take != nil else { return }
        finish("Dictation was interrupted. Review any captured words or try again.")
    }

    func discard() {
        transcript = ""
        finish()
        message = nil
    }

    private func silence() {
        if let audio {
            audio.stop()
            audio.inputNode.removeTap(onBus: 0)
            request?.endAudio()
            self.audio = nil
        }
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }

    private func finish(_ reason: String? = nil) {
        take = nil
        timeout?.cancel()
        timeout = nil
        silence()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        if Self.owner === self { Self.owner = nil }
        phase = transcript.isEmpty ? .ready : .review
        message = reason ?? (transcript.isEmpty ? "No speech detected. Try again." : nil)
    }
}
