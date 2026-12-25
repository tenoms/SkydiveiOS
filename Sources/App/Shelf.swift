import Foundation

/// The widgets. They belong to an app of their own inside this one (see Starter.swift), so WidgetCenter does not reach them from here.
enum Shelf {
  private static let app = Bundle.main.bundleURL.appendingPathComponent("Widgets.app").resolvingSymlinksInPath(), id = "io.github.tenoms.skydive-ios.widgets", widget = id + ".extension"
  private static let tools = systemClass("CHSToolSupportService", in: "ChronoServices", as: Tools.Type.self)?.init()

  /// Goes the way of the developer tools, which is at once. What an app asks for in the background may be put off by a quarter of an hour.
  static func refresh() { tools?.reloadTimelinesOfKind("start", containedIn: id, reason: "Skydive") { if let error = $0 { appLog.error("小组件没能更新：\(error, privacy: .public)") } } }

  /// TrollStore only tells the system of the app it installs. This does the same for the one inside, after an update or when the system has forgotten it.
  static func setUp() {
    let known = systemClass("LSApplicationProxy", in: "CoreServices", as: Proxy.Type.self)?.applicationProxyForIdentifier(id), installed = try? app.appendingPathComponent("Starter").resourceValues(forKeys: [.creationDateKey]).creationDate
    guard let installed, known?.bundleURL?.resolvingSymlinksInPath() != app || known?.registeredDate ?? .distantPast < installed else { return }
    var ids = [pid_t](repeating: 0, count: 4096), name = [CChar](repeating: 0, count: 64)
    let count = Int(proc_listallpids(&ids, 16384))
    for id in ids.prefix(count) where proc_name(id, &name, 64) > 0 && String(cString: name) == "SkydiveWidgets" { kill(id, SIGKILL) }  // or the old ones go on
    let home = systemClass("MCMPluginKitPluginDataContainer", in: "MobileContainerManager", as: Container.Type.self)?.containerWithIdentifier(widget, createIfNecessary: true, existed: nil, error: nil)?.url.path ?? ""
    let isDone = systemClass("LSApplicationWorkspace", in: "CoreServices", as: Workspace.Type.self)?.defaultWorkspace().registerApplicationDictionary([
      "ApplicationType": "System", "CFBundleIdentifier": id, "Path": app.path, "_LSBundlePlugins": [widget: [
        "ApplicationType": "PluginKitPlugin", "CFBundleIdentifier": widget, "Path": app.path + "/PlugIns/Widgets.appex", "PluginOwnerBundleID": id,
        "Entitlements": ["com.apple.chrono.open-urls-direct": true],
        "IsContainerized": true, "Container": home, "EnvironmentVariables": ["HOME": home, "CFFIXED_USER_HOME": home, "TMPDIR": home + "/tmp"],
      ] as Message],
    ])
    appLog.notice("小组件登记\(isDone == true ? "完成" : "失败", privacy: .public)")
  }
}

@objc private protocol Tools {
  init()
  func reloadTimelinesOfKind(_ kind: String, containedIn id: String, reason: String, completion: @escaping (Error?) -> Void)
}
@objc private protocol Proxy {
  static func applicationProxyForIdentifier(_ id: String) -> Self?
  var bundleURL: URL? { get }
  var registeredDate: Date? { get }
}
@objc private protocol Container {
  static func containerWithIdentifier(_ id: String, createIfNecessary: Bool, existed: UnsafeMutablePointer<ObjCBool>?, error: NSErrorPointer) -> Self?
  var url: URL { get }
}
@objc private protocol Workspace {
  static func defaultWorkspace() -> Self
  func registerApplicationDictionary(_ app: Message) -> Bool
}
