import MWDATCore
import SwiftUI

@main
struct LentesClaudeApp: App {
  @State private var glasses: Glasses
  @State private var assistant: Assistant

  init() {
    var configurationError: String?
    do {
      try Wearables.configure()
    } catch {
      configurationError = error.localizedDescription
    }
    let glasses = Glasses(wearables: Wearables.shared, initialError: configurationError)
    _glasses = State(initialValue: glasses)
    _assistant = State(initialValue: Assistant(glasses: glasses))
  }

  var body: some Scene {
    WindowGroup {
      ContentView(glasses: glasses, assistant: assistant)
        // Meta AI vuelve a la app por este URL al registrar o dar permisos.
        .onOpenURL { url in
          Task { await glasses.handle(url) }
        }
    }
  }
}
