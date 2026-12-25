/// Where the assistant can take the phone in one step, from any app. The raw values are the names it is given for them.
enum Destination: String, CaseIterable {
  case home = "home_screen", switcher = "app_switcher", search, controls = "control_center", notifications = "notification_center"

  /// Also takes the names it knows from the Mac.
  init?(named name: String) {
    let others: [String: Self] = ["home": .home, "cmd+h": .home, "show_desktop": .home, "cmd+tab": .switcher, "mission_control": .switcher, "cmd+space": .search, "spotlight": .search]
    guard let place = Self(rawValue: name.lowercased()) ?? others[name.lowercased()] else { return nil }
    self = place
  }

  var deed: (text: String, symbol: String) {
    switch self {
    case .home: return ("回到桌面", "house.fill")
    case .switcher: return ("打开多任务", "square.stack.fill")
    case .search: return ("打开搜索", "magnifyingglass")
    case .controls: return ("打开控制中心", "switch.2")
    case .notifications: return ("打开通知中心", "bell.fill")
    }
  }
}
