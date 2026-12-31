import Foundation

enum ClaudeClient {
  /// Envía la pregunta y entrega el texto conforme llega.
  static func stream(
    apiKey: String, history: [Exchange], question: String, photo: Data?
  ) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let request = try ClaudeProtocol.request(
            apiKey: apiKey, history: history, question: question, photo: photo)
          let (bytes, response) = try await URLSession.shared.bytes(for: request)

          let status = (response as? HTTPURLResponse)?.statusCode ?? 0
          guard status == 200 else {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            throw ClaudeProtocol.error(status: status, body: body)
          }

          for try await line in bytes.lines {
            switch try ClaudeProtocol.event(fromLine: line) {
            case .text(let text): continuation.yield(text)
            case .done:
              continuation.finish()
              return
            case nil: break
            }
          }
          throw ClaudeError.interrupted
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
