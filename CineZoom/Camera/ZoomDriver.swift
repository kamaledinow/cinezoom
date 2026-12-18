import QuartzCore

/// Покадрово ведёт зум по траектории, синхронно с обновлением экрана.
/// Каждый кадр выставляет `videoZoomFactor` у камеры — то есть зумит
/// сам сенсор/объектив, а не готовую картинку.
@MainActor
final class ZoomDriver: NSObject {
    private var link: CADisplayLink?
    private var path: ZoomPath?
    private var startTime: CFTimeInterval = 0
    private var onFrame: ((Double, Double) -> Void)?
    private var completion: (() -> Void)?

    var isRunning: Bool { link != nil }

    /// - onFrame: (кратность в display-шкале, прогресс 0...1)
    /// - completion: вызывается ровно один раз — по завершении или при отмене.
    func run(path: ZoomPath,
             onFrame: @escaping (Double, Double) -> Void,
             completion: @escaping () -> Void) {
        cancel()
        self.path = path
        self.onFrame = onFrame
        self.completion = completion
        startTime = CACurrentMediaTime()

        onFrame(path.zoom(at: 0), 0)

        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func cancel() {
        finish()
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let path else { return }
        let elapsed = link.targetTimestamp - startTime
        let progress = path.duration <= 0 ? 1 : min(elapsed / path.duration, 1)
        onFrame?(path.zoom(at: progress), progress)
        if progress >= 1 {
            finish()
        }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        path = nil
        onFrame = nil
        let done = completion
        completion = nil
        done?()
    }
}
