import SwiftUI

/// A past dive, from the first request to the last result.
struct DiveView: View {
  let dive: Dive
  let onDelete: () -> Void
  @State private var showReplay = false
  @State private var asksToDelete = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        Text(dive.title).font(.system(size: 30, weight: .bold))
        HStack {
          Text(dive.start, format: .dateTime.month().day())
          DiveFacts(dive: dive)
        }
        .font(.footnote).foregroundColor(.words.opacity(0.65))
      }
      .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 26)
      Transcript(dive: dive).padding(.bottom, 40)
    }
    .foregroundColor(.words)
    .background(Color.page.ignoresSafeArea())
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if !dive.pictured.isEmpty { Button { showReplay = true } label: { Image(systemName: "play.fill") }.accessibilityLabel("回放") }
      Button { asksToDelete = true } label: { Image(systemName: "trash") }.accessibilityLabel("删除")
    }
    .confirmationDialog("删除这次记录？", isPresented: $asksToDelete, titleVisibility: .visible) {
      Button("删除", role: .destructive) {
        onDelete()
        dismiss()
      }
    }
    .sheet(isPresented: $showReplay) { Replay(dive: dive, step: dive.pictured[0].id, isPlaying: true) }
  }
}

/// What was said and done, as a conversation: the user on the right, the assistant on the left, its steps as a strip of film.
struct Transcript: View {
  let dive: Dive
  var isLive = false
  @State private var opened: Dive.Entry?

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 20) {
      ForEach(dive.scenes, id: \.first!.id) { scene in
        if scene[0].kind == .step { film(scene) } else { line(scene[0]).padding(.horizontal, 24) }
      }
      .transition(.move(edge: .bottom).combined(with: .opacity))
    }
    .sheet(item: $opened) { Replay(dive: dive, step: $0.id) }
  }

  @ViewBuilder private func line(_ entry: Dive.Entry) -> some View {
    switch entry.kind {
    case .request, .decision:
      Text(entry.text).font(.body.weight(.medium)).foregroundColor(.pane).padding(.horizontal, 16).padding(.vertical, 11)
        .background(Color.words, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.leading, 56).frame(maxWidth: .infinity, alignment: .trailing)
    case .reply: Text(entry.text).font(.title3.weight(.medium)).padding(.trailing, 40)
    case .result: Label(entry.text, systemImage: "checkmark.circle.fill").font(.headline)
    case .failure: Label(entry.text, systemImage: "exclamationmark.circle.fill").font(.subheadline).foregroundColor(.ripcord)
    case .takeover: Text(entry.text).font(.footnote).foregroundColor(.words.opacity(0.6)).frame(maxWidth: .infinity)
    case .stage, .step: Text(entry.text).font(.subheadline).foregroundColor(.words.opacity(0.7))
    }
  }

  private func film(_ steps: [Dive.Entry]) -> some View {
    ScrollViewReader { reader in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 12) {
          ForEach(steps) { step in
            Button { opened = step } label: { frame(step) }.buttonStyle(Pressable()).disabled(!step.hasPicture)
          }
        }
        .padding(.horizontal, 24)
      }
      .onChange(of: steps.count) { _ in if isLive { withAnimation { reader.scrollTo(steps.last?.id) } } }
    }
  }

  private func frame(_ step: Dive.Entry) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if step.hasPicture { Shot(url: dive.picture(of: step), width: 104, touch: step.touch) }
      StepName(step: step).font(.caption.weight(.medium)).foregroundColor(.words.opacity(0.85))
    }
    .frame(width: step.hasPicture ? 104 : nil, alignment: .leading)
  }
}

private struct StepName: View {
  let step: Dive.Entry

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: step.symbol ?? "circle").imageScale(.small)
      Text(step.text).lineLimit(2)
    }
  }
}

/// One picture of the screen, with the place that was touched. It is read and scaled down in the background, so that scrolling never waits for it.
struct Shot: View {
  let url: URL, width: CGFloat
  var touch: CGPoint?
  @State private var picture: UIImage?

  var body: some View {
    let size = picture?.size ?? UIScreen.main.bounds.size, shape = RoundedRectangle(cornerRadius: width * 0.12 * min(1, size.height / size.width), style: .continuous)
    ZStack {
      shape.fill(Color.words.opacity(0.08))
      if let picture { Image(uiImage: picture).resizable() }
      if let touch {
        GeometryReader { area in
          let size = max(10, min(area.size.width, area.size.height) * 0.075)  // the pressed `Fingertip`, true to scale unless that gets too small to see
          Circle().fill(Color.azure.opacity(0.7)).overlay(Circle().strokeBorder(.white, lineWidth: max(1, size / 14))).frame(width: size, height: size)
            .shadow(color: .black.opacity(0.4), radius: size / 10)
            .position(x: touch.x * area.size.width, y: touch.y * area.size.height)
        }
      }
    }
    .aspectRatio(size.width / size.height, contentMode: .fit)
    .clipShape(shape).overlay(shape.strokeBorder(Color.words.opacity(0.2), lineWidth: 0.5)).frame(maxWidth: width)
    .task(id: url) {
      picture = await Task.detached {
        UIImage(contentsOfFile: url.path).flatMap { $0.preparingThumbnail(of: CGSize(width: width * 3, height: width * 3 * $0.size.height / $0.size.width)) }
      }.value
    }
  }
}

/// Goes through the pictures of a dive one by one, by hand or by itself.
struct Replay: View {
  let dive: Dive
  @State var step: String
  @State var isPlaying = false
  private let beat = Timer.publish(every: 1.3, on: .main, in: .common).autoconnect()
  private var steps: [Dive.Entry] { dive.pictured }
  private var index: Int { steps.firstIndex { $0.id == step } ?? 0 }

  var body: some View {
    VStack(spacing: 18) {
      TabView(selection: $step) {
        ForEach(steps) { Shot(url: dive.picture(of: $0), width: UIScreen.main.bounds.width - 88, touch: $0.touch).tag($0.id) }
      }
      .tabViewStyle(.page(indexDisplayMode: .never)).padding(.top, 34)
      VStack(spacing: 4) {
        StepName(step: steps[index]).font(.title3.weight(.semibold))
        Text("第 \(index + 1) 步，共 \(steps.count) 步").font(.footnote).monospacedDigit().foregroundColor(.words.opacity(0.6))
      }
      .padding(.horizontal, 24).transaction { $0.animation = nil }
      HStack(spacing: 18) {
        Button(action: toggle) { Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44) }
          .accessibilityLabel(isPlaying ? "暂停" : "播放")
        if steps.count > 1 {
          Slider(value: Binding { Double(index) } set: { move(to: Int($0.rounded())) }, in: 0...Double(steps.count - 1)) { if $0 { isPlaying = false } }
        }
      }
      .padding(.horizontal, 24).padding(.bottom, 20)
    }
    .foregroundColor(.words).tint(.words)
    .background(Color.page.ignoresSafeArea())
    .onChange(of: step) { _ in if !isPlaying { UISelectionFeedbackGenerator().selectionChanged() } }
    .onReceive(beat) { _ in
      guard isPlaying else { return }
      if index + 1 < steps.count { withAnimation { step = steps[index + 1].id } } else { isPlaying = false }
    }
  }

  private func toggle() {
    if !isPlaying, index + 1 == steps.count { step = steps[0].id }
    isPlaying.toggle()
  }

  private func move(to i: Int) { if i != index { step = steps[i].id } }
}
