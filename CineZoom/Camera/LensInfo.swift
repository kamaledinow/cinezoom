import AVFoundation

/// Описание объективов текущей камеры и перевод между двумя шкалами зума:
/// - `factor` — то, что понимает AVFoundation (`videoZoomFactor`). У виртуальной
///   тройной камеры 1.0 — это сверхширик.
/// - `display` — привычные пользователю кратности, как в «Камере»: 0.5×, 1×, 3×, 5×.
struct LensInfo: Equatable {
    var minFactor: CGFloat = 1
    var maxFactor: CGFloat = 1
    /// display = factor * displayScale
    var displayScale: CGFloat = 1
    /// Кратности (в display-шкале), на которых работает «родной» физический модуль.
    var lensStops: [Double] = [1]

    init() {}

    init(device: AVCaptureDevice) {
        // Точки, где виртуальная камера переключается на следующий физический модуль.
        let switchOvers = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let startsWithUltraWide = device.constituentDevices.first?.deviceType == .builtInUltraWideCamera
        let scale: CGFloat = (startsWithUltraWide && !switchOvers.isEmpty) ? 1 / switchOvers[0] : 1

        displayScale = scale
        lensStops = ([CGFloat(1)] + switchOvers).map { Double($0 * scale) }
        minFactor = device.minAvailableVideoZoomFactor

        // Даём уйти в «цифру» не дальше 2× от самого длинного объектива:
        // дальше картинка разваливается и перестаёт быть кинематографичной.
        let longestLens = lensStops.last ?? 1
        let maxDisplay = max(longestLens * 2, 4)
        maxFactor = max(minFactor, min(device.maxAvailableVideoZoomFactor, CGFloat(maxDisplay) / scale))
    }

    var minDisplay: Double { Double(minFactor * displayScale) }
    var maxDisplay: Double { Double(maxFactor * displayScale) }

    func clamp(_ display: Double) -> Double {
        min(max(display, minDisplay), maxDisplay)
    }

    func factor(forDisplay display: Double) -> CGFloat {
        min(max(CGFloat(display) / displayScale, minFactor), maxFactor)
    }

    func display(forFactor factor: CGFloat) -> Double {
        Double(factor * displayScale)
    }

    /// Какой физический модуль «родной» для данной кратности (последний, чей стоп <= zoom).
    func lensStop(for display: Double) -> Double {
        lensStops.last(where: { $0 <= display + 0.001 }) ?? (lensStops.first ?? 1)
    }
}

/// "0.5×", "1×", "2.4×"
func formatZoom(_ value: Double, suffix: Bool = true) -> String {
    let rounded = value.rounded()
    let text = abs(rounded - value) < 0.05 ? String(Int(rounded)) : String(format: "%.1f", value)
    return suffix ? text + "×" : text
}
