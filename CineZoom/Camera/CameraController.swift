import AVFoundation
import Photos
import UIKit

/// Владеет AVCaptureSession, камерой и записью.
///
/// Зум делается через `videoZoomFactor` самого устройства. На iPhone с несколькими
/// объективами берётся виртуальная камера (тройная / двойная), и она сама переключает
/// физические модули на своих точках (0.5× → 1× → 3×/5×). Между точками кадр
/// кадрируется из полного сенсора ещё до сжатия, поэтому качество заметно выше,
/// чем у зума уже записанного видео.
final class CameraController: NSObject, ObservableObject {

    enum Status: Equatable {
        case starting
        case running
        case unauthorized
        case failed(String)
    }

    enum CameraError: LocalizedError {
        case noCamera, cannotAddInput, cannotAddOutput

        var errorDescription: String? {
            switch self {
            case .noCamera: return "Камера недоступна. В симуляторе камеры нет — запустите на iPhone."
            case .cannotAddInput: return "Не удалось подключить камеру."
            case .cannotAddOutput: return "Не удалось настроить запись видео."
            }
        }
    }

    @Published private(set) var status: Status = .starting
    @Published private(set) var lenses = LensInfo()
    /// Текущая кратность в привычной шкале (0.5×, 1×, 3×…).
    @Published private(set) var zoom: Double = 1
    @Published private(set) var isRecording = false
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var frameRate: Int = 24
    @Published private(set) var isExposureLocked = false
    @Published private(set) var stabilizationName = ""
    @Published var toast: String?

    let previewLayer: AVCaptureVideoPreviewLayer

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "cinezoom.session")
    private let movieOutput = AVCaptureMovieFileOutput()
    private var isConfigured = false

    /// Читается и пишется только на главном потоке.
    private var device: AVCaptureDevice?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var zoomObservation: NSKeyValueObservation?
    private var recordingStartHandler: (() -> Void)?

    override init() {
        previewLayer = AVCaptureVideoPreviewLayer()
        super.init()
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
    }

    // MARK: - Запуск

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            requestMicrophoneThenRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    self?.requestMicrophoneThenRun()
                } else {
                    self?.setStatus(.unauthorized)
                }
            }
        default:
            setStatus(.unauthorized)
        }
    }

    func stop() {
        sessionQueue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func requestMicrophoneThenRun() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in self?.configureAndRun() }
        } else {
            configureAndRun()
        }
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            var newDevice: AVCaptureDevice?
            if !self.isConfigured {
                do {
                    newDevice = try self.configureSession()
                    self.isConfigured = true
                } catch {
                    self.setStatus(.failed(error.localizedDescription))
                    return
                }
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            if let newDevice {
                // Частоту кадров и зум ставим после старта сессии:
                // пресет сессии при запуске может их сбросить.
                let lenses = LensInfo(device: newDevice)
                self.prepare(newDevice, lenses: lenses)
                DispatchQueue.main.async { self.didConfigure(newDevice, lenses: lenses) }
            }
            self.setStatus(.running)
        }
    }

    /// Выполняется на sessionQueue.
    private func configureSession() throws -> AVCaptureDevice {
        guard let device = Self.bestBackCamera() else { throw CameraError.noCamera }

        session.beginConfiguration()
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
            session.addInput(input)

            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micInput) {
                session.addInput(micInput)
            }

            guard session.canAddOutput(movieOutput) else { throw CameraError.cannotAddOutput }
            session.addOutput(movieOutput)

            if session.canSetSessionPreset(.hd4K3840x2160) {
                session.sessionPreset = .hd4K3840x2160
            } else if session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            }
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()

        if let connection = movieOutput.connection(with: .video) {
            if connection.isVideoStabilizationSupported {
                let mode = Self.bestStabilization(for: device.activeFormat)
                connection.preferredVideoStabilizationMode = mode
                let name = Self.name(of: mode)
                DispatchQueue.main.async { self.stabilizationName = name }
            }
            if movieOutput.availableVideoCodecTypes.contains(.hevc) {
                movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
            }
        }
        return device
    }

    /// Выполняется на sessionQueue после startRunning.
    private func prepare(_ device: AVCaptureDevice, lenses: LensInfo) {
        do {
            try device.lockForConfiguration()
            _ = Self.apply(frameRate: 24, to: device)
            if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = true }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.videoZoomFactor = lenses.factor(forDisplay: 1)
            device.unlockForConfiguration()
        } catch {
            // Камера работает и с настройками по умолчанию.
        }
    }

    /// Главный поток.
    private func didConfigure(_ device: AVCaptureDevice, lenses: LensInfo) {
        self.device = device
        self.lenses = lenses
        let frameSeconds = device.activeVideoMinFrameDuration.seconds
        if frameSeconds.isFinite && frameSeconds > 0 {
            self.frameRate = Int((1 / frameSeconds).rounded())
        }

        zoomObservation = device.observe(\.videoZoomFactor, options: [.initial, .new]) { [weak self] device, _ in
            let factor = device.videoZoomFactor
            DispatchQueue.main.async {
                guard let self else { return }
                self.zoom = self.lenses.display(forFactor: factor)
            }
        }

        // Ориентация: интерфейс всегда портретный, а видео пишется по горизонту —
        // повернули телефон боком, получили горизонтальный ролик.
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                                  options: [.initial, .new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                guard let connection = self?.previewLayer.connection,
                      connection.isVideoRotationAngleSupported(angle) else { return }
                connection.videoRotationAngle = angle
            }
        }
    }

    // MARK: - Зум

    /// Мгновенно выставить кратность (0.5×, 1×, 3×…). Вызывать с главного потока.
    func setZoom(_ display: Double) {
        guard let device else { return }
        let factor = lenses.factor(forDisplay: display)
        do {
            try device.lockForConfiguration()
            if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
            device.videoZoomFactor = factor
            device.unlockForConfiguration()
        } catch {
            // Пропускаем кадр — следующий тик драйвера выставит зум снова.
        }
    }

    // MARK: - Частота кадров и экспозиция

    func setFrameRate(_ fps: Int) {
        guard let device, !isRecording else { return }
        let relock = isExposureLocked
        sessionQueue.async {
            var ok = false
            do {
                try device.lockForConfiguration()
                ok = Self.apply(frameRate: fps, to: device)
                device.unlockForConfiguration()
            } catch {}
            DispatchQueue.main.async {
                if ok {
                    self.frameRate = fps
                    if relock { self.setExposureLocked(true) }
                } else {
                    self.showToast("\(fps) к/с на этой камере недоступно")
                }
            }
        }
    }

    /// Замок AE/AF. Экспозиция фиксируется по «правилу 180°»: выдержка 1/(2×fps),
    /// ISO пересчитывается так, чтобы яркость кадра не изменилась.
    /// Во время наезда при смене объектива экспозиция и фокус не «дышат».
    func setExposureLocked(_ locked: Bool) {
        guard let device else { return }
        let fps = frameRate
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if locked {
                    if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
                    if device.isExposureModeSupported(.custom) {
                        let format = device.activeFormat
                        var shutter = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
                        if shutter < format.minExposureDuration { shutter = format.minExposureDuration }
                        if shutter > format.maxExposureDuration { shutter = format.maxExposureDuration }
                        let current = device.exposureDuration.seconds
                        var iso = device.iso
                        if current > 0 && shutter.seconds > 0 {
                            iso = device.iso * Float(current / shutter.seconds)
                        }
                        iso = min(max(iso, format.minISO), format.maxISO)
                        device.setExposureModeCustom(duration: shutter, iso: iso, completionHandler: nil)
                    } else if device.isExposureModeSupported(.locked) {
                        device.exposureMode = .locked
                    }
                } else {
                    if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                }
            } catch {
                return
            }
            DispatchQueue.main.async { self.isExposureLocked = locked }
        }
    }

    /// Тап по превью: фокус (и экспозиция, если она не заблокирована) в точку.
    func focus(atLayerPoint point: CGPoint) {
        guard let device else { return }
        let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        let locked = isExposureLocked
        sessionQueue.async {
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    let mode: AVCaptureDevice.FocusMode = locked ? .autoFocus : .continuousAutoFocus
                    if device.isFocusModeSupported(mode) { device.focusMode = mode }
                }
                if !locked, device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    // MARK: - Запись

    func startRecording(onStarted: (() -> Void)? = nil) {
        guard device != nil, !movieOutput.isRecording else {
            onStarted?()
            return
        }
        recordingStartHandler = onStarted
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture
        sessionQueue.async {
            if let angle,
               let connection = self.movieOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("CineZoom-\(UUID().uuidString)")
                .appendingPathExtension("mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    /// Ждёт, пока запись реально начнётся (первый кадр уходит в файл).
    func beginRecording() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            startRecording { continuation.resume() }
        }
    }

    func stopRecording() {
        sessionQueue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    private func fireStartHandler() {
        let handler = recordingStartHandler
        recordingStartHandler = nil
        handler?()
    }

    private func saveToPhotos(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                self?.showToast("Нет доступа к «Фото» — дубль не сохранён")
                try? FileManager.default.removeItem(at: url)
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }, completionHandler: { success, error in
                if success {
                    self?.showToast("Дубль сохранён в «Фото»")
                } else {
                    self?.showToast("Не удалось сохранить: \(error?.localizedDescription ?? "ошибка")")
                    try? FileManager.default.removeItem(at: url)
                }
            })
        }
    }

    // MARK: - Помощники

    private func setStatus(_ status: Status) {
        DispatchQueue.main.async { self.status = status }
    }

    func showToast(_ text: String) {
        DispatchQueue.main.async { self.toast = text }
    }

    private static func bestBackCamera() -> AVCaptureDevice? {
        // Виртуальные камеры — чтобы зум шёл через все физические объективы.
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,      // 0.5× + 1× + 2.5×/3×/5×
            .builtInDualWideCamera,    // 0.5× + 1×
            .builtInDualCamera,        // 1× + 2×
            .builtInWideAngleCamera
        ]
        for type in types {
            if let device = AVCaptureDevice.default(type, for: .video, position: .back) {
                return device
            }
        }
        return nil
    }

    private static func bestStabilization(for format: AVCaptureDevice.Format) -> AVCaptureVideoStabilizationMode {
        let preferred: [AVCaptureVideoStabilizationMode] = [.cinematicExtended, .cinematic, .standard]
        return preferred.first(where: { format.isVideoStabilizationModeSupported($0) }) ?? .auto
    }

    private static func name(of mode: AVCaptureVideoStabilizationMode) -> String {
        switch mode {
        case .cinematicExtended: return "Кино+"
        case .cinematic: return "Кино"
        case .standard: return "Стандарт"
        default: return "Авто"
        }
    }

    /// Вызывать при захваченном lockForConfiguration.
    private static func apply(frameRate fps: Int, to device: AVCaptureDevice) -> Bool {
        let supported = device.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate
        }
        guard supported else { return false }
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        return true
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraController: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput,
                    didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.isRecording = true
            self.recordingStartedAt = Date()
            self.fireStartHandler()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: Error?) {
        var success = true
        if let error {
            // Запись могла завершиться «с ошибкой», но файл при этом целый
            // (например, кончилось место или пришёл звонок).
            success = ((error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
        }
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordingStartedAt = nil
            // Если запись так и не стартовала — не оставляем ожидающих висеть.
            self.fireStartHandler()
        }
        if success {
            saveToPhotos(outputFileURL)
        } else {
            try? FileManager.default.removeItem(at: outputFileURL)
            showToast("Запись прервалась")
        }
    }
}
