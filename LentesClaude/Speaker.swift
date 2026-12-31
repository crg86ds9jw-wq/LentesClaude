import AVFoundation

/// Lee frases en voz alta por la ruta de audio activa (los lentes).
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
  private let synthesizer = AVSpeechSynthesizer()
  private var pending: Set<ObjectIdentifier> = []
  private var waiter: CheckedContinuation<Void, Never>?

  override init() {
    super.init()
    synthesizer.delegate = self
  }

  func speak(_ text: String, language: String) {
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: language)
    pending.insert(ObjectIdentifier(utterance))
    synthesizer.speak(utterance)
  }

  /// Espera a que termine todo lo encolado.
  func waitUntilDone() async {
    guard !pending.isEmpty else { return }
    await withCheckedContinuation { waiter = $0 }
  }

  func stop() {
    synthesizer.stopSpeaking(at: .immediate)
    pending.removeAll()
    resumeWaiter()
  }

  private func completed(_ id: ObjectIdentifier) {
    pending.remove(id)
    if pending.isEmpty { resumeWaiter() }
  }

  private func resumeWaiter() {
    waiter?.resume()
    waiter = nil
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    let id = ObjectIdentifier(utterance)
    Task { @MainActor in self.completed(id) }
  }

  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    let id = ObjectIdentifier(utterance)
    Task { @MainActor in self.completed(id) }
  }
}
