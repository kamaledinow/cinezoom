import SwiftUI

struct CameraScreen: View {
    @StateObject private var camera = CameraController()
    @StateObject private var director = Director()
    @State private var showSettings = false
    @State private var focusPoint: CGPoint?
    @State private var focusID = 0
    @State private var pinchBase: Double?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch camera.status {
            case .unauthorized:
                PermissionView()
            case .failed(let message):
                MessageView(symbol: "exclamationmark.triangle", text: message)
            case .starting, .running:
                cameraUI
            }
        }
        .onAppear {
            director.attach(camera)
            camera.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .background {
                director.cancel()
                camera.stop()
            } else if newPhase == .active && oldPhase == .background {
                camera.start()
            }
        }
        .onChange(of: camera.toast) { _, toast in
            guard toast != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                camera.toast = nil
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: camera.isRecording)
        .sheet(isPresented: $showSettings) {
            MoveSettingsSheet(director: director, camera: camera)
        }
    }

    // MARK: - Экран камеры

    private var cameraUI: some View {
        let move = director.current
        return ZStack {
            // Превью строго в пропорции кадра 9:16 — сетка и рамки совпадают с тем, что пишется.
            ZStack {
                CameraPreview(previewLayer: camera.previewLayer)
                if director.showGrid { GridOverlay() }
                if let focusPoint {
                    FocusMarker()
                        .id(focusID)
                        .position(focusPoint)
                }
                if director.phase == .moving, let hint = director.selected.operatorHint {
                    DollyGuide(progress: director.progress, hint: hint)
                }
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                camera.focus(atLayerPoint: location)
                focusPoint = location
                focusID += 1
                let id = focusID
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    if focusID == id { focusPoint = nil }
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if pinchBase == nil { pinchBase = camera.zoom }
                        director.manualZoom((pinchBase ?? 1) * Double(value.magnification))
                    }
                    .onEnded { _ in pinchBase = nil }
            )
            .frame(maxHeight: .infinity, alignment: .top)

            VStack(spacing: 0) {
                topBar
                VStack(spacing: 8) {
                    PhaseBadge(phase: director.phase, move: director.selected, progress: director.progress)
                    if let toast = camera.toast {
                        Text(toast)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.top, 8)
                .animation(.easeInOut(duration: 0.2), value: director.phase)
                .animation(.easeInOut(duration: 0.2), value: camera.toast)
                Spacer()
                bottomPanel(move: move)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach([24, 25, 30], id: \.self) { fps in
                    Button {
                        camera.setFrameRate(fps)
                    } label: {
                        if fps == camera.frameRate {
                            Label("\(fps) к/с", systemImage: "checkmark")
                        } else {
                            Text("\(fps) к/с")
                        }
                    }
                }
            } label: {
                chip("\(camera.frameRate) к/с", systemImage: "film")
            }
            .disabled(camera.isRecording)

            Button {
                camera.setExposureLocked(!camera.isExposureLocked)
            } label: {
                chip("AE/AF", systemImage: camera.isExposureLocked ? "lock.fill" : "lock.open",
                     highlighted: camera.isExposureLocked)
            }

            Button {
                director.showGrid.toggle()
            } label: {
                chip(nil, systemImage: "grid", highlighted: director.showGrid)
            }

            Spacer()

            if let startedAt = camera.recordingStartedAt {
                RecordingTimer(startedAt: startedAt)
            } else if !camera.stabilizationName.isEmpty {
                chip(camera.stabilizationName, systemImage: "gyroscope")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private func bottomPanel(move: MoveSettings) -> some View {
        VStack(spacing: 10) {
            Button {
                showSettings = true
            } label: {
                HStack(spacing: 6) {
                    Text(move.summary)
                        .font(.footnote.weight(.semibold).monospacedDigit())
                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .disabled(director.isBusy)

            ZoomRuler(
                lenses: camera.lenses,
                zoom: camera.zoom,
                start: move.start,
                end: move.end,
                isInteractive: !director.isBusy,
                onScrub: { director.manualZoom($0) },
                onLens: { director.glide(to: $0) }
            )
            .padding(.horizontal, 8)

            MoveCarousel(selected: director.selected, isEnabled: !director.isBusy && !camera.isRecording) {
                director.select($0)
            }

            HStack {
                RoundIconButton(systemName: "slider.horizontal.3", caption: "Параметры") {
                    showSettings = true
                }
                .disabled(director.isBusy)

                Spacer()

                RecordButton(isRecording: camera.isRecording,
                             isArmed: director.isTakeRunning) {
                    director.recordTapped()
                }

                Spacer()

                let moving = director.isBusy && director.phase != .idle
                RoundIconButton(systemName: moving ? "stop.fill" : "play.fill",
                                caption: camera.isRecording ? "Мотор!" : "Репетиция",
                                tint: moving ? .red : .yellow) {
                    director.motorTapped()
                }
                .disabled(director.autoTake && camera.isRecording)
                .opacity(director.autoTake && camera.isRecording ? 0.4 : 1)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 6)
        }
        .padding(.top, 14)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.75), .black.opacity(0.9)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func chip(_ text: String?, systemImage: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
            if let text { Text(text) }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(highlighted ? Color.black : Color.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(highlighted ? Color.yellow : Color.black.opacity(0.5)))
    }
}

private struct PermissionView: View {
    var body: some View {
        VStack(spacing: 16) {
            MessageView(symbol: "video.slash",
                        text: "Нужен доступ к камере, чтобы снимать. Разрешите его в Настройках.")
            Button("Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.yellow)
            .foregroundStyle(.black)
        }
    }
}

private struct MessageView: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(.yellow)
            Text(text)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
        }
        .padding(32)
    }
}
