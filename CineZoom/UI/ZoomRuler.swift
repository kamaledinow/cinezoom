import SwiftUI

/// Логарифмическая шкала зума: текущая кратность, отрезок A→B выбранного приёма
/// и кнопки физических объективов (0.5×, 1×, 3×…).
struct ZoomRuler: View {
    let lenses: LensInfo
    let zoom: Double
    let start: Double
    let end: Double
    let isInteractive: Bool
    var onScrub: (Double) -> Void
    var onLens: (Double) -> Void

    private let inset: CGFloat = 22
    private let trackY: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                // Дорожка
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: width - inset * 2, height: 4)
                    .position(x: width / 2, y: trackY)

                // Отрезок A → B
                let xa = x(start, width), xb = x(end, width)
                Capsule()
                    .fill(Color.yellow.opacity(0.55))
                    .frame(width: max(abs(xb - xa), 4), height: 4)
                    .position(x: (xa + xb) / 2, y: trackY)
                pin("A", at: xa)
                pin("B", at: xb)

                // Засечки объективов
                ForEach(lenses.lensStops, id: \.self) { stop in
                    Rectangle()
                        .fill(Color.white.opacity(0.6))
                        .frame(width: 1, height: 10)
                        .position(x: x(stop, width), y: trackY)
                }

                // Текущая кратность
                Text(formatZoom(zoom))
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.yellow)
                    .fixedSize()
                    .position(x: x(zoom, width), y: trackY - 20)
                Circle()
                    .fill(Color.yellow)
                    .frame(width: 13, height: 13)
                    .shadow(radius: 2)
                    .position(x: x(zoom, width), y: trackY)

                // Кнопки объективов
                ForEach(lenses.lensStops, id: \.self) { stop in
                    let active = lenses.lensStop(for: zoom) == stop
                    Button { onLens(stop) } label: {
                        Text(formatZoom(stop, suffix: active))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(active ? Color.yellow : Color.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    .disabled(!isInteractive)
                    .position(x: x(stop, width), y: trackY + 34)
                }

                // Зона перетаскивания (только над дорожкой, чтобы не мешать кнопкам)
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: width, height: trackY + 14)
                    .position(x: width / 2, y: (trackY + 14) / 2)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("ruler"))
                            .onChanged { value in
                                guard isInteractive else { return }
                                onScrub(displayZoom(atX: value.location.x, width: width))
                            }
                    )
            }
            .coordinateSpace(.named("ruler"))
        }
        .frame(height: 84)
    }

    private func pin(_ label: String, at xPos: CGFloat) -> some View {
        Text(label)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.black)
            .frame(width: 14, height: 14)
            .background(Circle().fill(Color.yellow))
            .position(x: xPos, y: trackY + 13)
    }

    private var logMin: Double { log(lenses.minDisplay) }
    private var logMax: Double { log(max(lenses.maxDisplay, lenses.minDisplay * 1.0001)) }

    private func x(_ value: Double, _ width: CGFloat) -> CGFloat {
        let v = log(min(max(value, lenses.minDisplay), lenses.maxDisplay))
        let t = (v - logMin) / (logMax - logMin)
        return inset + (width - inset * 2) * CGFloat(t)
    }

    private func displayZoom(atX xPos: CGFloat, width: CGFloat) -> Double {
        let t = Double((xPos - inset) / max(width - inset * 2, 1))
        let clamped = min(max(t, 0), 1)
        return exp(logMin + (logMax - logMin) * clamped)
    }
}
