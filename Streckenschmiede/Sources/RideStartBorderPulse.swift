import SwiftUI

/// A short orange highlight makes one complete lap every second, only
/// while the existing ride button is actionable. It never intercepts input.
struct RideStartBorderPulse: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active {
            if reduceMotion {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.orange.opacity(0.75), lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous).inset(by: 1)
                    let head = min(1.0, phase / 0.80)
                    let tail = head - 0.13
                    let opacity = phase < 0.80 ? 1.0 : max(0, 1 - (phase - 0.80) / 0.12)
                    ZStack {
                        shape.trim(from: max(0, tail), to: head)
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        if tail < 0 {
                            shape.trim(from: 1 + tail, to: 1)
                                .stroke(Color.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        }
                    }
                    .shadow(color: .orange.opacity(0.9), radius: 5)
                    .opacity(opacity)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
