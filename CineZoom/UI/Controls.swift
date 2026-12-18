import SwiftUI

struct MoveCarousel: View {
    let selected: MoveKind
    let isEnabled: Bool
    var onSelect: (MoveKind) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MoveKind.allCases) { kind in
                        let isSelected = kind == selected
                        Button { onSelect(kind) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: kind.symbol)
                                    .font(.system(size: 17, weight: .semibold))
                                Text(kind.title)
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .frame(width: 78, height: 54)
                            .foregroundStyle(isSelected ? Color.black : Color.white)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(isSelected ? Color.yellow : Color.white.opacity(0.1))
                            )
                        }
                        .id(kind)
                    }
                }
                .padding(.horizontal, 16)
            }
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
            .onChange(of: selected) { _, kind in
                withAnimation { proxy.scrollTo(kind, anchor: .center) }
            }
        }
    }
}

struct RecordButton: View {
    let isRecording: Bool
    let isArmed: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 4)
                    .frame(width: 78, height: 78)
                RoundedRectangle(cornerRadius: isRecording || isArmed ? 8 : 31)
                    .fill(Color.red)
                    .frame(width: isRecording || isArmed ? 30 : 62, height: isRecording || isArmed ? 30 : 62)
            }
        }
        .animation(.spring(duration: 0.25), value: isRecording || isArmed)
        .accessibilityLabel(isRecording ? "Остановить запись" : "Записать дубль")
    }
}

struct RoundIconButton: View {
    let systemName: String
    let caption: String
    var tint: Color = .white
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                Text(caption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }
}

struct PhaseBadge: View {
    let phase: Director.Phase
    let move: MoveKind
    let progress: Double

    var body: some View {
        if let text {
            Text(text)
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(.black)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.yellow))
                .transition(.opacity)
        }
    }

    private var text: String? {
        switch phase {
        case .idle: return nil
        case .preparing: return "Выход на старт"
        case .holdIn: return "Держим кадр…"
        case .moving: return "\(move.title) · \(Int(progress * 100))%"
        case .holdOut: return "Финальный кадр…"
        }
    }
}

struct RecordingTimer: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(startedAt)))
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.black.opacity(0.5)))
        }
    }
}

struct EasingCurveView: View {
    let easing: Easing
    let roundTrip: Bool

    var body: some View {
        Canvas { context, size in
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: size.height))
            grid.addLine(to: CGPoint(x: size.width, y: size.height))
            context.stroke(grid, with: .color(Color.gray.opacity(0.4)), lineWidth: 1)

            var path = Path()
            let steps = 80
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let q = roundTrip ? (t < 0.5 ? t * 2 : (1 - t) * 2) : t
                let y = easing.apply(q)
                let point = CGPoint(x: CGFloat(t) * size.width, y: CGFloat(1 - y) * (size.height - 4) + 2)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(.yellow), lineWidth: 2.5)
        }
        .frame(height: 70)
        .accessibilityHidden(true)
    }
}
