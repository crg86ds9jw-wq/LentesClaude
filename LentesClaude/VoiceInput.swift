import AVFoundation
import Speech

enum VoiceInputError: LocalizedError {
  case microphoneDenied
  case speechDenied
  case unavailable
  case badFormat

  var errorDescription: String? {
    switch self {
    case .microphoneDenied: return "Permite el micrófono en Ajustes > Lentes Claude."
    case .speechDenied: return "Permite el reconocimiento de voz en Ajustes > Lentes Claude."
    case .unavailable: return "El reconocimiento de voz no está disponible en este momento."
    case .badFormat: return "El micrófono de los lentes no entregó audio. Intenta de nuevo."
    }
  }
}

/// Escucha una pregunta por el micrófono de los lentes y la convierte en texto.
@MainActor
final class VoiceInput {
  private static let silenceAfterSpeech = Duration.milliseconds(1600)
  private static let silenceBeforeSpeech = Duration.seconds(8)

  /// El español del iPhone si Apple lo reconoce; si no (por ejemplo, es-AR), el de México.
  static var preferredLanguage: String {
    let supported = SFSpeechRecognizer.supportedLocales().map {
      $0.identifier.replacingOccurrences(of: "_", with: "-")
    }
    return Locale.preferredLanguages.first { $0.hasPrefix("es-") && supported.contains($0) }
      ?? "es-MX"
  }

  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var recognition: SFSpeechRecognitionTask?
  private var silenceTimer: Task<Void, Never>?
  private var continuation: CheckedContinuation<String, Error>?
  private var transcript = ""
  private var onPartial: ((String) -> Void)?
  // Distingue los avisos tardíos de una escucha que ya terminó.
  private var listenID = 0

  /// Termina sola tras un silencio. Devuelve texto vacío si nadie habló.
  func listen(language: String, onPartial: @escaping (String) -> Void) async throws -> String {
    guard await AVAudioApplication.requestRecordPermission() else {
      throw VoiceInputError.microphoneDenied
    }
    guard await Self.requestSpeechPermission() else { throw VoiceInputError.speechDenied }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
      recognizer.isAvailable
    else { throw VoiceInputError.unavailable }

    _ = try await GlassesAudio.activate()
    try Task.checkCancellation()

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.addsPunctuation = true
    // Si el iPhone tiene el idioma descargado, el audio no sale del teléfono.
    request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

    // Un motor nuevo cada vez: el formato cambia con la ruta de audio.
    let engine = AVAudioEngine()
    try Self.installTap(on: engine, feeding: request)

    listenID += 1
    let id = listenID
    transcript = ""
    self.onPartial = onPartial
    self.engine = engine
    self.request = request

    return try await withCheckedThrowingContinuation { continuation in
      self.continuation = continuation
      recognition = Self.recognize(request, with: recognizer) { [weak self] text, isFinal, error in
        Task { @MainActor in self?.receive(text, isFinal: isFinal, error: error, id: id) }
      }
      do {
        engine.prepare()
        try engine.start()
        restartSilenceTimer(Self.silenceBeforeSpeech)
      } catch {
        end(.failure(error))
      }
    }
  }

  /// Da la pregunta por terminada con lo que se haya oído.
  func finish() {
    end(.success(transcript))
  }

  func cancel() {
    end(.failure(CancellationError()))
  }

  private func receive(_ text: String?, isFinal: Bool, error: Error?, id: Int) {
    guard id == listenID, continuation != nil else { return }
    if let text, !text.isEmpty, text != transcript {
      transcript = text
      onPartial?(text)
      restartSilenceTimer(Self.silenceAfterSpeech)
    }
    if let error, transcript.isEmpty {
      // 1110 es "no se oyó voz": no es una falla.
      let isNoSpeech = (error as NSError).code == 1110
      end(isNoSpeech ? .success("") : .failure(error))
    } else if isFinal || error != nil {
      finish()
    }
  }

  private func restartSilenceTimer(_ delay: Duration) {
    silenceTimer?.cancel()
    silenceTimer = Task { [weak self] in
      try? await Task.sleep(for: delay)
      if !Task.isCancelled { self?.finish() }
    }
  }

  private func end(_ result: Result<String, Error>) {
    guard let continuation else { return }
    self.continuation = nil
    silenceTimer?.cancel()
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    request?.endAudio()
    recognition?.cancel()
    engine = nil
    request = nil
    recognition = nil
    onPartial = nil
    continuation.resume(with: result)
  }

  // Estos bloques corren en hilos del sistema, por eso se crean fuera del actor principal.

  nonisolated private static func requestSpeechPermission() async -> Bool {
    await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
    }
  }

  nonisolated private static func installTap(
    on engine: AVAudioEngine, feeding request: SFSpeechAudioBufferRecognitionRequest
  ) throws {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceInputError.badFormat }
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
  }

  nonisolated private static func recognize(
    _ request: SFSpeechAudioBufferRecognitionRequest,
    with recognizer: SFSpeechRecognizer,
    onUpdate: @escaping @Sendable (String?, Bool, Error?) -> Void
  ) -> SFSpeechRecognitionTask {
    recognizer.recognitionTask(with: request) { result, error in
      onUpdate(result?.bestTranscription.formattedString, result?.isFinal ?? false, error)
    }
  }
}
