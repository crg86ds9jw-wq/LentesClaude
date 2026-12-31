import MWDATCamera
import MWDATCore
import Observation
import UIKit

/// Registro, sesión y cámara de los lentes mediante el SDK de Meta.
@MainActor
@Observable
final class Glasses {
  private(set) var registration: RegistrationState
  private(set) var sessionState: DeviceSessionState = .idle
  private(set) var streamState: StreamState = .stopped
  private(set) var preview: UIImage?
  private(set) var needsGlassesAppUpdate = false
  private(set) var needsFirmwareUpdate = false
  var errorMessage: String?

  var isRegistered: Bool { registration == .registered }
  var isCameraReady: Bool { streamState == .streaming }
  var hasSession: Bool { session != nil }

  private var session: DeviceSession?
  @ObservationIgnored private let wearables: any WearablesInterface
  @ObservationIgnored private let selector: AutoDeviceSelector
  @ObservationIgnored private var camera: MWDATCamera.Camera?
  @ObservationIgnored private let sessionTokens = ListenerTokenBag()
  @ObservationIgnored private let streamTokens = ListenerTokenBag()
  @ObservationIgnored private var photoContinuation: CheckedContinuation<Data?, Never>?
  @ObservationIgnored private var photoTimeout: Task<Void, Never>?

  init(wearables: any WearablesInterface, initialError: String?) {
    self.wearables = wearables
    selector = AutoDeviceSelector(wearables: wearables)
    registration = wearables.registrationState
    errorMessage = initialError
    Task { [weak self] in
      for await state in wearables.registrationStateStream() {
        self?.registration = state
      }
    }
  }

  // MARK: - Registro en Meta AI

  func register() async {
    do {
      try await wearables.startRegistration()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func unregister() async {
    do {
      try await wearables.startUnregistration()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func handle(_ url: URL) async {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    guard items?.contains(where: { $0.name == "metaWearablesAction" }) == true else { return }
    do {
      _ = try await wearables.handleUrl(url)
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func openUpdate() async {
    do {
      if needsFirmwareUpdate {
        try await wearables.openFirmwareUpdate()
      } else {
        try await wearables.openDATGlassesAppUpdate()
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  // MARK: - Sesión

  func start() {
    guard session == nil else { return }
    needsGlassesAppUpdate = false
    needsFirmwareUpdate = wearables.devices.contains {
      wearables.deviceForIdentifier($0)?.compatibility() == .deviceUpdateRequired
    }
    guard !needsFirmwareUpdate else {
      errorMessage = "Tus lentes necesitan una actualización antes de usar la app."
      return
    }
    do throws(DeviceSessionError) {
      let session = try wearables.createSession(deviceSelector: selector)
      self.session = session
      // Se escucha antes de arrancar para no perder el primer cambio de estado.
      session.statePublisher.listen { [weak self] state in
        Task { @MainActor in self?.sessionChanged(to: state, in: session) }
      }.store(in: sessionTokens)
      session.errorPublisher.listen { [weak self] error in
        Task { @MainActor in self?.sessionFailed(error) }
      }.store(in: sessionTokens)
      sessionState = .starting
      try session.start()
    } catch {
      sessionFailed(error)
      clearSession()
    }
  }

  func stop() {
    guard let session else { return }
    sessionState = .stopping
    session.stop()
  }

  /// Al salir de la app se cierra la sesión. Se respeta la ida a Meta AI para dar el
  /// permiso de cámara, que ocurre cuando la cámara todavía no arranca.
  func appDidEnterBackground() {
    if camera != nil { stop() }
  }

  private func sessionChanged(to state: DeviceSessionState, in changed: DeviceSession) {
    guard changed === session else { return }
    sessionState = state
    switch state {
    case .started:
      Task { await startCamera(in: changed) }
    case .stopped:
      clearSession()
    default:
      break
    }
  }

  private func sessionFailed(_ error: DeviceSessionError) {
    // Este caso es solo un aviso; la sesión funciona.
    if error == .dwaOutOfStuRange { return }
    if error == .datAppOnTheGlassesUpdateRequired { needsGlassesAppUpdate = true }
    errorMessage = error.localizedDescription
  }

  private func clearSession() {
    clearCamera()
    sessionTokens.clear()
    session = nil
    sessionState = .idle
  }

  // MARK: - Cámara

  private func startCamera(in session: DeviceSession) async {
    guard camera == nil else { return }
    do {
      if try await wearables.checkPermissionStatus(.camera) != .granted {
        // Abre Meta AI y regresa con la respuesta.
        guard try await wearables.requestPermission(.camera) == .granted else {
          errorMessage = "Sin permiso de cámara. Puedes preguntar, pero sin foto."
          return
        }
      }
      guard session === self.session, session.state == .started, camera == nil else { return }

      let config = StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 15)
      guard let camera = try session.addCamera(config: config) else {
        errorMessage = "No se pudo abrir la cámara de los lentes."
        return
      }
      self.camera = camera
      observe(camera)
      camera.stream.start()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func observe(_ camera: MWDATCamera.Camera) {
    let stream = camera.stream
    stream.statePublisher.listen { [weak self] state in
      Task { @MainActor in self?.streamChanged(to: state, in: camera) }
    }.store(in: streamTokens)
    stream.errorPublisher.listen { [weak self] error in
      Task { @MainActor in self?.streamFailed(error) }
    }.store(in: streamTokens)
    stream.videoFramePublisher.listen { [weak self] frame in
      guard let image = frame.makeUIImage() else { return }
      Task { @MainActor in
        guard let self, self.camera === camera else { return }
        self.preview = image
      }
    }.store(in: streamTokens)
    stream.photoDataPublisher.listen { [weak self] photo in
      Task { @MainActor in self?.finishPhoto(photo.data) }
    }.store(in: streamTokens)
  }

  private func streamChanged(to state: StreamState, in changed: MWDATCamera.Camera) {
    guard changed === camera else { return }
    streamState = state
    if state == .stopped { clearCamera() }
  }

  private func streamFailed(_ error: StreamError) {
    if error == .photoCaptureFailed {
      finishPhoto(nil)
    } else if error == .localNetworkPermissionDenied {
      errorMessage = "Activa Red local para esta app en Ajustes: el video de los lentes llega por Wi-Fi."
    } else {
      errorMessage = error.localizedDescription
    }
  }

  private func clearCamera() {
    finishPhoto(nil)
    streamTokens.clear()
    let old = camera
    camera = nil
    old?.stop()
    streamState = .stopped
    preview = nil
  }

  // MARK: - Foto

  /// Toma una foto lista para enviar. Si la captura falla, usa el último cuadro del video.
  func takePhoto() async -> Data? {
    guard isCameraReady, let camera, photoContinuation == nil else { return nil }
    let lastFrame = preview
    let captured: Data? = await withCheckedContinuation { continuation in
      photoContinuation = continuation
      guard camera.stream.capturePhoto(format: .jpeg) else {
        finishPhoto(nil)
        return
      }
      photoTimeout = Task { [weak self] in
        try? await Task.sleep(for: .seconds(6))
        if !Task.isCancelled { self?.finishPhoto(nil) }
      }
    }
    let image = captured.flatMap(UIImage.init(data:)) ?? lastFrame
    return image.flatMap(Self.jpegForClaude)
  }

  private func finishPhoto(_ data: Data?) {
    photoTimeout?.cancel()
    photoTimeout = nil
    photoContinuation?.resume(returning: data)
    photoContinuation = nil
  }

  /// Reduce la foto: 1568 px bastan para leer textos y bajan el costo y la espera.
  private static func jpegForClaude(_ image: UIImage) -> Data? {
    let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    let ratio = min(1, 1568 / max(pixels.width, pixels.height))
    let size = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
  }
}
