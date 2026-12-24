import Network

/// Joins the app to a call that runs on its own. Messages go both ways, and each side learns at once when the other is gone.
@MainActor final class Line {
  private static let path = "/tmp/io.github.tenoms.skydive-ios"
  private let connection: NWConnection, onEnd: () -> Void
  private(set) var isFree = true  // to take the next message

  /// Waits for the app to call.
  static func listen(_ answer: @escaping @Sendable (NWConnection) -> Void) throws -> NWListener {
    unlink(path)
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .unix(path: path)
    let listener = try NWListener(using: parameters)
    listener.newConnectionHandler = answer
    listener.start(queue: .main)
    return listener
  }

  /// Takes a call, or makes one.
  init<Incoming: Decodable>(_ connection: NWConnection? = nil, onMessage: @escaping (Incoming) -> Void, onEnd: @escaping () -> Void) {
    (self.connection, self.onEnd) = (connection ?? NWConnection(to: .unix(path: Self.path), using: .tcp), onEnd)
    self.connection.stateUpdateHandler = { [weak self] state in
      if case .waiting = state { MainActor.assumeIsolated { self?.onEnd() } }  // nobody is there
    }
    self.connection.start(queue: .main)
    receive(onMessage)
  }

  deinit { connection.cancel() }

  /// Each message follows its length.
  func send(_ message: some Encodable) {
    guard let body = try? JSONEncoder().encode(message) else { return }
    isFree = false
    connection.send(content: withUnsafeBytes(of: body.count) { Data($0) } + body, completion: .contentProcessed { [weak self] _ in
      MainActor.assumeIsolated { self?.isFree = true }
    })
  }

  private func receive<Incoming: Decodable>(_ onMessage: @escaping (Incoming) -> Void) {
    read(MemoryLayout<Int>.size) { [weak self] length in
      self?.read(length.withUnsafeBytes { $0.loadUnaligned(as: Int.self) }) { body in
        if let message = try? JSONDecoder().decode(Incoming.self, from: body) { onMessage(message) }
        self?.receive(onMessage)
      }
    }
  }

  private func read(_ count: Int, _ then: @escaping (Data) -> Void) {
    connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, _ in
      MainActor.assumeIsolated { if let data, data.count == count { then(data) } else { self?.onEnd() } }
    }
  }
}
