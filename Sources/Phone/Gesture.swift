/// What fingers do on a phone and no mouse can. The raw values are the names the assistant is given for them.
enum Gesture: String, CaseIterable {
  case back, previousApp = "previous_app", swipeLeft = "swipe_left", swipeRight = "swipe_right", swipeUp = "swipe_up", swipeDown = "swipe_down"
  case zoomIn = "zoom_in", zoomOut = "zoom_out"

  var deed: (text: String, symbol: String) {
    switch self {
    case .back: return ("返回", "chevron.backward")
    case .previousApp: return ("切到上一个 App", "arrow.left.arrow.right")
    case .swipeLeft: return ("向左滑", "hand.point.left.fill")
    case .swipeRight: return ("向右滑", "hand.point.right.fill")
    case .swipeUp: return ("向上滑", "hand.point.up.left.fill")
    case .swipeDown: return ("向下滑", "hand.point.down.fill")
    case .zoomIn: return ("放大", "plus.magnifyingglass")
    case .zoomOut: return ("缩小", "minus.magnifyingglass")
    }
  }
}
