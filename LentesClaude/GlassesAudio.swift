import AVFoundation

enum GlassesAudioError: LocalizedError {
  case notConnected

  var errorDescription: String? {
    "No encuentro el micrófono de los lentes. Póntelos y revisa que estén conectados en Ajustes > Bluetooth."
  }
}

/// Ruta de audio de los lentes. Su micrófono y sus bocinas llegan por Bluetooth HFP,
/// como si fueran un manos libres.
enum GlassesAudio {
  /// Activa la ruta y devuelve el nombre del micrófono. Nunca usa el del iPhone.
  static func activate() async throws -> String {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP])
    try session.setActive(true)

    guard let input = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP })
    else { throw GlassesAudioError.notConnected }
    try session.setPreferredInput(input)

    // El enlace Bluetooth puede tardar un poco en cambiar.
    for _ in 0..<20 {
      if session.currentRoute.inputs.contains(where: { $0.portType == .bluetoothHFP }) {
        return input.portName
      }
      try await Task.sleep(for: .milliseconds(100))
    }
    throw GlassesAudioError.notConnected
  }

  static func deactivate() {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
