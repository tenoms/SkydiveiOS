import Foundation

/// Has SpringBoard do what only it can. It answers within a tenth of a second and over any app, where a gesture would take longer and might miss.
/// AssistiveTouch asks it the same way.
enum SpringBoard {
  private static let server = systemClass("AXSpringBoardServer", in: "AccessibilityUtilities", as: Server.Type.self)?.server()

  static func go(to place: Destination, on screen: PhoneScreen) {
    switch place {
    case .home where server?.isAppSwitcherVisible() == true: HID.flickUp(on: screen)
    case .home where server?.isShowingHomescreen() == true: HID.pressHome()  // leaves a folder or the App Library
    case .home:  // the fastest way out of an app, as the button waits for a second press
      if server?.isSpotlightVisible() == true { server?.toggleSpotlight() }
      open("com.apple.springboard")
    case .switcher: server?.openAppSwitcher()
    case .search: server?.revealSpotlight()
    case .controls: _ = server?.showControlCenter(true)
    case .notifications: server?.toggleNotificationCenter()
    }
  }

  /// Nothing opens while Notification Center covers the screen, so that goes first.
  static func open(_ app: String) {
    if openApp(app) { return }
    server?.toggleNotificationCenter()
    openApp(app)
  }

  /// Finds an app by the name below its icon, or by a part of it. The shortest name is the closest.
  static func app(named name: String) -> String? {
    let all = systemClass("LSApplicationWorkspace", in: "CoreServices", as: Workspace.Type.self)?.defaultWorkspace().allInstalledApplications() ?? []
    return all.map { unsafeBitCast($0, to: App.self) }.filter { !$0.appTags.contains("hidden") && $0.localizedName().localizedCaseInsensitiveContains(name) }
      .min { $0.localizedName().count < $1.localizedName().count }?.bundleIdentifier
  }
}

@objc private protocol Server {
  static func server() -> Self
  func isAppSwitcherVisible() -> Bool
  func isShowingHomescreen() -> Bool
  func isSpotlightVisible() -> Bool
  func openAppSwitcher()
  func revealSpotlight()
  func toggleSpotlight()
  func showControlCenter(_ shown: Bool) -> Bool
  func toggleNotificationCenter()
}
@objc private protocol Workspace {
  static func defaultWorkspace() -> Self
  func allInstalledApplications() -> [AnyObject]
}
@objc private protocol App {
  var bundleIdentifier: String { get }
  var appTags: [String] { get }
  func localizedName() -> String
}
