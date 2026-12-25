import Network
import SwiftUI

/// A UIKit app without scenes: only then can SpringBoard host the overlay above other apps.
@main final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  private let network = NWPathMonitor()

  static func main() {
    if Outpost.isHere { Outpost.run() }
    _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Self.self))
  }

  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    DispatchQueue.global().async(execute: Shelf.setUp)
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = HomeController()
    window?.makeKeyAndVisible()
    network.pathUpdateHandler = { _ in MainActor.assumeIsolated { if !Session.shared.isAway { Session.shared.refreshQuotas() } } }  // OpenAI may have come within reach, or out of it
    network.start(queue: .main)
    return true
  }

  /// Comes from the starter, after a tap on a widget.
  func application(_ application: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any]) -> Bool {
    Session.shared.toggle()
    return true
  }
}
