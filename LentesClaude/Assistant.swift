import Foundation
import Observation

/// Une todo: escuchar, tomar la foto, preguntar a Claude y leer la respuesta.
@MainActor
@Observable
final class Assistant {
  enum Phase {
    case idle, listening, thinking, speaking
  }

  private(set) var phase: Phase = .idle
  private(set) var question = ""
  private(set) var answer = ""
  private(set) var photo: Data?
  var errorMessage: String?
  var hasKey = KeyStore.load() != nil

  @ObservationIgnored private let glasses: Glasses
  @ObservationIgnored private let voice = VoiceInput()
  @ObservationIgnored private let speaker = Speaker()
  @ObservationIgnored private var history: [Exchange] = []
  @ObservationIgnored private var task: Task<Void, Never>?

  /// Cada foto del historial se vuelve a cobrar en cada pregunta.
  private static let maxHistory = 4

  init(glasses: Glasses) {
    self.glasses = glasses
  }

  /// El botón principal: pregunta, termina de escuchar o interrumpe, según el momento.
  func buttonTapped() {
    switch phase {
    case .idle: ask()
    case .listening: voice.finish()
    case .thinking, .speaking: cancel()
    }
  }

  func cancel() {
    task?.cancel()
    voice.cancel()
    speaker.stop()
  }

  func newConversation() {
    cancel()
    history = []
    question = ""
    answer = ""
    photo = nil
  }

  private func ask() {
    guard task == nil else { return }
    question = ""
    answer = ""
    photo = nil
    phase = .listening
    task = Task {
      do {
        try await run()
      } catch is CancellationError {
        // La persona interrumpió.
      } catch let error as URLError where error.code == .cancelled {
        // Igual, durante la descarga.
      } catch {
        speaker.stop()
        errorMessage = error.localizedDescription
      }
      GlassesAudio.deactivate()
      phase = .idle
      task = nil
    }
  }

  private func run() async throws {
    guard let key = KeyStore.load() else { throw ClaudeError.missingKey }
    let language = VoiceInput.preferredLanguage

    let heard = try await voice.listen(language: language) { [weak self] in self?.question = $0 }
    try Task.checkCancellation()
    guard !heard.isEmpty else { return }
    question = heard

    phase = .thinking
    let photo = await glasses.takePhoto()
    try Task.checkCancellation()
    self.photo = photo

    var splitter = SentenceSplitter()
    let stream = ClaudeClient.stream(apiKey: key, history: history, question: heard, photo: photo)
    for try await text in stream {
      try Task.checkCancellation()
      answer += text
      for sentence in splitter.push(text) {
        phase = .speaking
        speaker.speak(sentence, language: language)
      }
    }
    try Task.checkCancellation()
    if let rest = splitter.flush() {
      phase = .speaking
      speaker.speak(rest, language: language)
    }
    if !answer.isEmpty {
      history.append(Exchange(question: heard, photo: photo, answer: answer))
      history = Array(history.suffix(Self.maxHistory))
    }
    await speaker.waitUntilDone()
  }
}
