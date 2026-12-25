import SwiftUI

/// The account in use and what is left of it, on the sky.
struct AccountLabel: View {
  let account: Account, quota: Quota?

  var body: some View {
    HStack(spacing: 10) {
      AccountBadge(account: account, quota: quota)
      VStack(alignment: .leading, spacing: 1) {
        let window = account.isExpired ? nil : quota?.tightest
        Text(account.isExpired ? "登录已过期" : window?.text ?? "").font(.footnote.weight(.semibold))
        if let reset = window?.reset { Text(reset).font(.caption).opacity(0.8) }
      }
      .monospacedDigit()
    }
  }
}

/// The initial of an account, in a ring that shows how much of its plan is left.
struct AccountBadge: View {
  let account: Account, quota: Quota?

  var body: some View {
    let left = account.isExpired ? 0 : quota?.tightest.left ?? 0, isLow = account.isExpired || quota?.tightest.isLow == true
    let colour = isLow ? AnyShapeStyle(Color.ripcord) : AnyShapeStyle(.foreground)
    Text(account.name.prefix(1).uppercased()).font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32)
      .background(Circle().stroke(colour, lineWidth: 2.5).opacity(isLow ? 0.45 : 0.22))
      .overlay(Circle().trim(from: 0, to: left).stroke(colour, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)))
  }
}
