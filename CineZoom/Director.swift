import SwiftUI

/// «Режиссёр»: хранит выбранный приём и его параметры, разыгрывает дубль
/// (выход на старт → запись → пауза → движение → пауза → стоп).
@MainActor
final class Director: ObservableObject {

    enum Phase: Equatable {
        case idle, preparing, holdIn, moving, holdOut
    }

    @Published private(set) var selected: MoveKind = .pushIn
    @Published private var custom: [MoveKind: MoveSettings] = [:]
    @Published var autoTake = true
    @Published var holdBefore: Double = 1.0
    @Published var holdAfter: Double = 1.5
    @Published var showGrid = true
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0

    /// Идёт любое управляемое движение зума (подводка, репетиция, дубль).
    @Published private(set) var isBusy = false
    /// Идёт авто-дубль.
    @Published private(set) var isTakeRunning = false

    private weak var camera: CameraController?
    private let driver = ZoomDriver()
    private var task: Task<Void, Never>? {
        didSet {
            isBusy = task != nil
            if task == nil { isTakeRunning = false }
        }
    }

    func attach(_ camera: CameraController) {
        self.camera = camera
    }

    // MARK: - Параметры приёмов

    func settings(for kind: MoveKind) -> MoveSettings {
        custom[kind] ?? kind.defaults(for: camera?.lenses ?? LensInfo())
    }

    var current: MoveSettings { settings(for: selected) }

    func isCustomized(_ kind: MoveKind) -> Bool { custom[kind] != nil }

    func update(_ transform: (inout MoveSettings) -> Void) {
        var s = current
        transform(&s)
        custom[selected] = s
    }

    func resetSelected() {
        custom[selected] = nil
        previewZoom(current.start)
    }

    func binding<T>(_ keyPath: WritableKeyPath<MoveSettings, T>) -> Binding<T> {
        Binding(
            get: { self.current[keyPath: keyPath] },
            set: { value in self.update { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: - Управление

    func select(_ kind: MoveKind) {
        guard !isBusy else { return }
        selected = kind
        // Сразу показываем стартовый кадр приёма — удобно выстроить композицию.
        if camera?.isRecording == false {
            glide(to: current.start)
        }
    }

    /// Ручной зум (щипок, линейка). Во время движения игнорируется.
    func manualZoom(_ display: Double) {
        guard !isBusy, let camera else { return }
        camera.setZoom(camera.lenses.clamp(display))
    }

    /// Живой предпросмотр кратности из настроек (слайдеры A/B).
    func previewZoom(_ display: Double) {
        guard !isBusy, camera?.isRecording == false else { return }
        camera?.setZoom(display)
    }

    func glide(to display: Double) {
        guard !isBusy else { return }
        task = Task {
            await self.glideTo(display)
            self.finish()
        }
    }

    func recordTapped() {
        guard let camera else { return }
        if camera.isRecording || phase != .idle {
            cancel()
            if camera.isRecording { camera.stopRecording() }
            return
        }
        if isBusy { cancel() } // идёт только подводка зума — прерываем и пишем
        if autoTake {
            task = Task { await self.autoTakeSequence() }
            isTakeRunning = true
        } else {
            camera.startRecording()
        }
    }

    /// «Мотор!» — разыграть движение: репетиция без записи или в ручном режиме во время записи.
    func motorTapped() {
        if isBusy {
            cancel()
            return
        }
        let move = current
        task = Task {
            self.phase = .preparing
            await self.glideTo(move.start)
            guard !Task.isCancelled else { return }
            self.phase = .moving
            await self.run(move.path, trackProgress: true)
            self.finish()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        driver.cancel()
        phase = .idle
        progress = 0
    }

    // MARK: - Сценарий дубля

    private func autoTakeSequence() async {
        guard let camera else { return }
        let move = current

        phase = .preparing
        await glideTo(move.start)
        guard !Task.isCancelled else { return }

        await camera.beginRecording()
        guard !Task.isCancelled else {
            camera.stopRecording()
            return
        }

        // «Ручка» в начале — чтобы на монтаже было за что зацепиться.
        phase = .holdIn
        try? await Task.sleep(for: .seconds(holdBefore))
        guard !Task.isCancelled else { return }

        phase = .moving
        await run(move.path, trackProgress: true)
        guard !Task.isCancelled else { return }

        phase = .holdOut
        try? await Task.sleep(for: .seconds(holdAfter))
        guard !Task.isCancelled else { return }

        camera.stopRecording()
        finish()
    }

    private func glideTo(_ target: Double) async {
        guard let camera else { return }
        let target = camera.lenses.clamp(target)
        let from = max(camera.zoom, 0.01)
        guard abs(log(target / from)) > 0.01 else {
            camera.setZoom(target)
            return
        }
        let duration = min(0.9, 0.35 + abs(log2(target / from)) * 0.2)
        let path = ZoomPath(from: from, to: target, duration: duration, easing: .easeInOut, roundTrip: false)
        await run(path, trackProgress: false)
    }

    private func run(_ path: ZoomPath, trackProgress: Bool) async {
        guard let camera, !Task.isCancelled else { return }
        // Отмена всегда идёт через cancel(), который останавливает драйвер,
        // а драйвер вызывает completion — продолжение не повиснет.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            driver.run(path: path, onFrame: { [weak self] zoom, progress in
                camera.setZoom(zoom)
                if trackProgress { self?.progress = progress }
            }, completion: {
                continuation.resume()
            })
        }
    }

    private func finish() {
        guard !Task.isCancelled else { return }
        task = nil
        phase = .idle
        progress = 0
    }
}
