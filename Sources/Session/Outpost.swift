import Network
import UIKit

/// A call in a process of its own. Swiping the app away ends only the app, and the next time it is opened it finds the call again.
@MainActor final class Outpost {
  /// What the app is told. The voice changes all the time, the rest only now and then.
  struct Report: Codable { let process: pid_t, now: Session.Now?, sound: Ear.Sound }

  static let isHere = CommandLine.arguments.last == "call"
  let session = Session()
  private let onEnd: () -> Void
  private var listener: NWListener?, line: Line?, told: Session.Now?, clock: Timer?

  /// Starts the process from the app. It needs a group of its own, as the system clears away the whole group of an app.
  static func launch() -> Bool {
    var attributes: posix_spawnattr_t?, process: pid_t = 0
    let arguments = [strdup(Bundle.main.executablePath), strdup("call"), nil]
    posix_spawnattr_init(&attributes)
    posix_spawnattr_setpgroup(&attributes, 0)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
    signal(SIGCHLD, SIG_IGN)  // nobody waits for it to end
    defer {
      posix_spawnattr_destroy(&attributes)
      arguments.forEach { free($0) }
    }
    return posix_spawn(&process, arguments[0], nil, &attributes, arguments, environ) == 0
  }

  /// What the process does. There is no app for UIKit to be opened with, so it is set up by hand, as in Lessica's TrollSpeed.
  static func run() -> Never {
    for (framework, function) in [("GraphicsServices", "GSInitialize"), ("BackBoardServices", "BKSDisplayServicesStart"),
                                  ("UIKitCore", "UIApplicationInitialize"), ("UIKitCore", "UIApplicationInstantiateSingleton")] {
      systemFunction(function, in: framework, as: (@convention(c) (AnyClass) -> Void).self)?(UIApplication.self)  // only the last one looks at the class
    }
    let outpost = Outpost { exit(0) }
    withExtendedLifetime(outpost) { RunLoop.main.run() }
    exit(0)
  }

  init(onEnd: @escaping () -> Void) {
    self.onEnd = onEnd
    listener = try? Line.listen { [weak self] connection in MainActor.assumeIsolated { self?.answer(connection) } }
    after(6) { [weak self] in if let self, self.clock == nil { onEnd() } }  // the app gave up on it
  }

  /// The line is open while the app is in front, or sees to the call for a widget or a shortcut. The call waits for it, so that the app always learns why one fails.
  private func answer(_ connection: NWConnection) {
    told = nil
    line = Line(connection, onMessage: { [weak self] in self?.session.carryOut($0) }, onEnd: { [weak self] in
      self?.line = nil
      self?.session.isAway = true
    })
    guard clock == nil else { return }
    session.start()
    clock = .scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
  }

  private func tick() {
    if !session.active, listener != nil {
      listener?.cancel()  // the next call may begin right away
      listener = nil
      retire()
    }
    guard let line, line.isFree else { return }
    line.send(Report(process: getpid(), now: session.now == told ? nil : session.now, sound: session.ear.sound))
    told = session.now
  }

  /// Leaves once everything has been sent and said.
  private func retire() { after(1) { self.session.speaker.isSpeaking ? self.retire() : self.onEnd() } }
}
