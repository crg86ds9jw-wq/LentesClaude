import Foundation

// Formato de la API de Claude, sin red ni interfaz.

/// Una pregunta ya contestada. Solo se guardan intercambios completos.
struct Exchange {
  let question: String
  let photo: Data?
  let answer: String
}

enum ClaudeError: LocalizedError, Equatable {
  case missingKey
  case refused
  case interrupted
  case api(status: Int?, type: String, message: String)

  var errorDescription: String? {
    switch self {
    case .missingKey:
      return "Falta tu clave de API. Agrégala en Ajustes."
    case .refused:
      return "Claude no pudo responder a esta pregunta."
    case .interrupted:
      return "La respuesta se cortó. Revisa la conexión e intenta de nuevo."
    case .api(let status, let type, let message):
      switch type {
      case "authentication_error":
        return "La clave de API no es válida. Revísala en Ajustes."
      case "rate_limit_error":
        return "Llegaste al límite de uso de la API. Espera un momento."
      case "overloaded_error":
        return "La API de Claude está saturada. Intenta de nuevo en un momento."
      default:
        return "Error de la API\(status.map { " (\($0))" } ?? ""): \(message)"
      }
    }
  }
}

enum ClaudeEvent: Equatable {
  case text(String)
  case done
}

enum ClaudeProtocol {
  static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
  static let model = "claude-opus-5-6"

  static let systemPrompt = """
    Eres un asistente de voz en unos lentes con cámara. La foto adjunta muestra lo que la \
    persona tiene enfrente en ese momento, y tu respuesta se lee en voz alta.

    Responde en el idioma de la pregunta, en una a tres frases salvo que pidan más detalle. \
    Escribe solo texto hablado: sin Markdown, listas, emojis ni direcciones web. No describas \
    la foto si no hace falta para contestar. Si algo no se distingue bien o no hay foto, \
    dilo en lugar de adivinar.

    La pregunta viene de un reconocedor de voz y puede traer palabras mal transcritas; \
    interpreta la intención.
    """

  static func request(
    apiKey: String, history: [Exchange], question: String, photo: Data?
  ) throws -> URLRequest {
    var request = URLRequest(url: endpoint, timeoutInterval: 60)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "content-type")
    request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
    request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    // Si un filtro de seguridad rechaza la pregunta, la API reintenta con otro modelo.
    request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")

    var messages: [[String: Any]] = []
    for exchange in history {
      messages.append(userMessage(exchange.question, photo: exchange.photo))
      messages.append(["role": "assistant", "content": exchange.answer])
    }
    messages.append(userMessage(question, photo: photo))

    let body: [String: Any] = [
      "model": model,
      "max_tokens": 16000,
      "stream": true,
      "fallbacks": "default",
      // Esfuerzo bajo: en una conversación por voz importa más la rapidez.
      "output_config": ["effort": "low"],
      "system": systemPrompt,
      "messages": messages,
    ]
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  private static func userMessage(_ text: String, photo: Data?) -> [String: Any] {
    var content: [[String: Any]] = []
    if let photo {
      content.append([
        "type": "image",
        "source": [
          "type": "base64", "media_type": "image/jpeg", "data": photo.base64EncodedString(),
        ],
      ])
    }
    content.append(["type": "text", "text": text])
    return ["role": "user", "content": content]
  }

  /// Interpreta una línea del stream SSE. Devuelve `nil` si no trae nada útil.
  static func event(fromLine line: String) throws -> ClaudeEvent? {
    guard line.hasPrefix("data:"),
      let json = object(Data(line.dropFirst(5).utf8)),
      let type = json["type"] as? String
    else { return nil }

    switch type {
    case "content_block_delta":
      guard let delta = json["delta"] as? [String: Any],
        delta["type"] as? String == "text_delta",
        let text = delta["text"] as? String
      else { return nil }
      return .text(text)
    case "message_delta":
      let delta = json["delta"] as? [String: Any]
      if delta?["stop_reason"] as? String == "refusal" { throw ClaudeError.refused }
      return nil
    case "message_stop":
      return .done
    case "error":
      throw error(from: json, status: nil)
    default:
      return nil
    }
  }

  static func error(status: Int, body: Data) -> ClaudeError {
    error(from: object(body) ?? [:], status: status)
  }

  private static func error(from json: [String: Any], status: Int?) -> ClaudeError {
    let detail = json["error"] as? [String: Any]
    return .api(
      status: status,
      type: detail?["type"] as? String ?? "unknown",
      message: detail?["message"] as? String ?? "respuesta inesperada")
  }

  private static func object(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}

/// Junta los fragmentos del stream en frases, para empezar a hablar antes de que termine.
struct SentenceSplitter {
  private var buffer = ""

  mutating func push(_ text: String) -> [String] {
    buffer += text
    var sentences: [String] = []
    var start = buffer.startIndex
    var index = buffer.startIndex
    while index < buffer.endIndex {
      let next = buffer.index(after: index)
      // Exige un espacio después del signo para no partir "3.5".
      if next < buffer.endIndex, ".!?…\n".contains(buffer[index]), buffer[next].isWhitespace {
        append(buffer[start...index], to: &sentences)
        start = next
      }
      index = next
    }
    buffer = String(buffer[start...])
    return sentences
  }

  mutating func flush() -> String? {
    var rest: [String] = []
    append(buffer[...], to: &rest)
    buffer = ""
    return rest.first
  }

  private func append(_ text: Substring, to sentences: inout [String]) {
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !clean.isEmpty { sentences.append(clean) }
  }
}
