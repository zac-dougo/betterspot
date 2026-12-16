import SwiftUI

struct PlaybackProgress: View {
    let now: NowPlaying
    let seek: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var scrubbing: Double?
    @State private var hovering = false

    var body: some View {
        // Interpolate just this view. No SDK polling or workspace-wide timer.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: now.paused || now.duration <= 0)) { timeline in
            let duration = max(0, now.duration)
            let elapsed = now.elapsed(at: timeline.date)
            let value = min(Double(duration), max(0, scrubbing ?? Double(elapsed)))
            let fraction = value / Double(max(1, duration))
            HStack(spacing: 8) {
                Text(timeLabel(Int(value))).frame(minWidth: 32, alignment: .trailing)
                GeometryReader { geometry in
                    let width = max(1, geometry.size.width - 10)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.26)).frame(height: 4)
                        Capsule().fill(hovering || scrubbing != nil ? highlight : Color.primary.opacity(0.85))
                            .frame(height: 4).scaleEffect(x: fraction, anchor: .leading)
                        if hovering || scrubbing != nil {
                            Circle().fill(Color.primary).frame(width: 10, height: 10).offset(x: width * fraction - 5)
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .allowsHitTesting(false)
                    // The native slider handles clicks, drag tracking and keyboard adjustments.
                    Slider(value: Binding(get: { value }, set: { scrubbing = $0 }),
                           in: 0...Double(max(1, duration))) { editing in
                        if !editing, let position = scrubbing {
                            seek(Int(position.rounded()))
                            scrubbing = nil
                        }
                    }
                    .opacity(0.02)
                    .frame(height: 18)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue("\(timeLabel(Int(value))) of \(timeLabel(duration))")
                    .disabled(duration <= 0)
                }.frame(height: 18).onHover { hovering = $0 }
                Text(timeLabel(duration)).frame(minWidth: 32, alignment: .leading)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.primary.opacity(0.68))
        }
    }

    private var highlight: Color {
        colorScheme == .dark ? .seafoam : .accentColor
    }

    private func timeLabel(_ milliseconds: Int) -> String {
        String(format: "%d:%02d", milliseconds / 60_000, (milliseconds / 1_000) % 60)
    }
}
