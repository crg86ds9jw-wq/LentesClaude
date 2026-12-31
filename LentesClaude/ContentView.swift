import SwiftUI

struct ContentView: View {
  @Bindable var glasses: Glasses
  @Bindable var assistant: Assistant
  @Environment(\.scenePhase) private var scenePhase
  @State private var showSettings = false

  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        cameraView
        conversation
        controls
      }
      .padding()
      .navigationTitle("Lentes Claude")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Nueva conversación", systemImage: "square.and.pencil") {
            assistant.newConversation()
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Ajustes", systemImage: "gearshape") { showSettings = true }
        }
      }
      .sheet(isPresented: $showSettings) {
        SettingsView(glasses: glasses, assistant: assistant)
      }
    }
    .alert("Algo salió mal", isPresented: hasError) {
      Button("Aceptar", role: .cancel) {}
    } message: {
      Text(assistant.errorMessage ?? glasses.errorMessage ?? "")
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background {
        assistant.cancel()
        glasses.appDidEnterBackground()
      }
    }
    .onChange(of: glasses.hasSession, initial: true) { _, active in
      // Sin esto la pantalla se bloquea y la sesión se cierra.
      UIApplication.shared.isIdleTimerDisabled = active
    }
  }

  private var hasError: Binding<Bool> {
    Binding {
      assistant.errorMessage != nil || glasses.errorMessage != nil
    } set: { shown in
      if !shown {
        assistant.errorMessage = nil
        glasses.errorMessage = nil
      }
    }
  }

  private var cameraView: some View {
    RoundedRectangle(cornerRadius: 20)
      .fill(.quaternary)
      .overlay {
        if let image = glasses.preview {
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .accessibilityLabel("Vista de la cámara de los lentes")
        } else {
          Label(cameraStatus, systemImage: "eyeglasses")
            .foregroundStyle(.secondary)
            .padding()
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 20))
  }

  private var cameraStatus: String {
    if !glasses.isRegistered { return "Lentes sin vincular" }
    if !glasses.hasSession { return "Cámara apagada" }
    if glasses.sessionState == .stopping { return "Cerrando…" }
    if glasses.sessionState == .paused || glasses.streamState == .paused { return "En pausa" }
    if glasses.sessionState == .started && glasses.streamState == .stopped {
      return "Lentes conectados, cámara sin iniciar"
    }
    return "Conectando con los lentes…"
  }

  private var conversation: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if !assistant.question.isEmpty {
          HStack(alignment: .top) {
            if let data = assistant.photo, let image = UIImage(data: data) {
              Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Foto enviada")
            }
            Text(assistant.question).foregroundStyle(.secondary)
          }
        }
        if !assistant.answer.isEmpty {
          Text(assistant.answer).font(.title3).textSelection(.enabled)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxHeight: 220)
  }

  @ViewBuilder
  private var controls: some View {
    if !assistant.hasKey {
      bigButton("Agregar clave de API", icon: "key") { showSettings = true }
    } else if !glasses.isRegistered {
      bigButton("Vincular lentes", icon: "link") { Task { await glasses.register() } }
        .disabled(glasses.registration != .available)
    } else {
      if glasses.needsFirmwareUpdate || glasses.needsGlassesAppUpdate {
        Button("Actualizar lentes en Meta AI") { Task { await glasses.openUpdate() } }
      }
      bigButton(askTitle, icon: askIcon) { assistant.buttonTapped() }
      Button(glasses.hasSession ? "Apagar cámara" : "Encender cámara") {
        glasses.hasSession ? glasses.stop() : glasses.start()
      }
      .disabled(glasses.sessionState == .stopping)
    }
  }

  private var askTitle: String {
    switch assistant.phase {
    case .idle: return glasses.isCameraReady ? "Preguntar" : "Preguntar sin foto"
    case .listening: return "Escuchando… toca para enviar"
    case .thinking: return "Pensando… toca para cancelar"
    case .speaking: return "Detener"
    }
  }

  private var askIcon: String {
    switch assistant.phase {
    case .idle: return "mic.fill"
    case .listening: return "waveform"
    case .thinking: return "ellipsis"
    case .speaking: return "stop.fill"
    }
  }

  private func bigButton(
    _ title: String, icon: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.headline)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }
    .buttonStyle(.borderedProminent)
  }
}
