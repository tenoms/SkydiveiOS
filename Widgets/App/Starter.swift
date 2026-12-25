/// The app that the widgets belong to. A tap on a widget always opens its app, and Skydive would come to the front. This one has no icon
/// and never leaves the background, as its Info.plist says. All it does is to have Skydive start the call from there too.
@main enum Starter {
  static func main() { openApp(url: .start, inBackground: true) }
}
