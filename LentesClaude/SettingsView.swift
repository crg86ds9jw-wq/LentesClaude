import SwiftUI

struct SettingsView: View {
  let glasses: Glasses
  let assistant: Assistant
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var keychainFailed = false

  private var cleanKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          SecureField("sk-ant-…", text: $key)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Button("Guardar clave") {
            if KeyStore.save(cleanKey) {
              key = ""
              assistant.hasKey = true
              dismiss()
            } else {
              keychainFailed = true
            }
          }
          .disabled(cleanKey.isEmpty)
          if assistant.hasKey {
            Button("Borrar clave", role: .destructive) {
              if KeyStore.delete() { assistant.hasKey = false } else { keychainFailed = true }
            }
          }
        } header: {
          Text("Clave de API de Anthropic")
        } footer: {
          Text(
            assistant.hasKey
              ? "Hay una clave guardada en el llavero de este iPhone."
              : "Se guarda en el llavero de este iPhone y solo se envía a api.anthropic.com.")
        }

        if glasses.isRegistered {
          Section("Lentes") {
            Button("Desvincular lentes", role: .destructive) {
              Task { await glasses.unregister() }
            }
          }
        }
      }
      .navigationTitle("Ajustes")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Listo") { dismiss() }
        }
      }
      .alert("No se pudo actualizar el llavero", isPresented: $keychainFailed) {
        Button("Aceptar", role: .cancel) {}
      }
    }
  }
}
