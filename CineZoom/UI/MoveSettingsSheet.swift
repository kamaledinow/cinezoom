import SwiftUI

struct MoveSettingsSheet: View {
    @ObservedObject var director: Director
    @ObservedObject var camera: CameraController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let kind = director.selected
        let move = director.current
        NavigationStack {
            Form {
                Section {
                    Text(kind.about)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Label(kind.title, systemImage: kind.symbol)
                }

                Section {
                    ZoomSliderRow(title: "Старт (A)",
                                  value: director.binding(\.start),
                                  lenses: camera.lenses,
                                  currentZoom: camera.zoom,
                                  onPreview: { director.previewZoom($0) })
                    ZoomSliderRow(title: "Финиш (B)",
                                  value: director.binding(\.end),
                                  lenses: camera.lenses,
                                  currentZoom: camera.zoom,
                                  onPreview: { director.previewZoom($0) })
                    Toggle("Туда и обратно", isOn: director.binding(\.roundTrip))
                } header: {
                    Text("Траектория зума")
                } footer: {
                    Text("Двигайте слайдер — камера сразу покажет кадр. Засечки 0.5× / 1× / 3× — это физические объективы: на них картинка самая чистая.")
                }

                Section {
                    DurationRow(value: director.binding(\.duration))
                    Picker("Кривая", selection: director.binding(\.easing)) {
                        ForEach(Easing.allCases) { easing in
                            Text(easing.title).tag(easing)
                        }
                    }
                    EasingCurveView(easing: move.easing, roundTrip: move.roundTrip)
                        .padding(.vertical, 4)
                } header: {
                    Text("Темп")
                }

                Section {
                    Toggle("Авто-дубль", isOn: $director.autoTake)
                    if director.autoTake {
                        Stepper(value: $director.holdBefore, in: 0...5, step: 0.5) {
                            Text("Пауза до движения: \(formatSeconds(director.holdBefore))")
                        }
                        Stepper(value: $director.holdAfter, in: 0...5, step: 0.5) {
                            Text("Пауза после: \(formatSeconds(director.holdAfter))")
                        }
                    }
                } header: {
                    Text("Дубль")
                } footer: {
                    Text(director.autoTake
                         ? "Кнопка записи разыгрывает дубль целиком: выход на старт → запись → пауза → движение → пауза → стоп. Паузы дают «ручки» для монтажа."
                         : "Ручной режим: кнопка записи только пишет, а движение запускается кнопкой «Мотор» в нужный момент.")
                }

                if director.isCustomized(kind) {
                    Section {
                        Button("Вернуть пресет «\(kind.title)»", role: .destructive) {
                            director.resetSelected()
                        }
                    }
                }
            }
            .navigationTitle("Параметры приёма")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
    }
}

private struct ZoomSliderRow: View {
    let title: String
    @Binding var value: Double
    let lenses: LensInfo
    let currentZoom: Double
    var onPreview: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(formatZoom(value))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.yellow)
            }
            Slider(
                value: Binding(
                    get: { log(value) },
                    set: { newValue in
                        value = exp(newValue)
                        onPreview(value)
                    }
                ),
                in: log(lenses.minDisplay)...log(max(lenses.maxDisplay, lenses.minDisplay * 1.0001))
            )
            .tint(.yellow)
            HStack(spacing: 8) {
                ForEach(lenses.lensStops, id: \.self) { stop in
                    Button(formatZoom(stop)) {
                        value = stop
                        onPreview(stop)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Spacer()
                Button("Как сейчас") {
                    value = lenses.clamp(currentZoom)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.yellow)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DurationRow: View {
    @Binding var value: Double
    private let range = 0.2...30.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Длительность")
                Spacer()
                Text(formatSeconds(value))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.yellow)
            }
            Slider(
                value: Binding(
                    get: { log(value) },
                    set: { value = (exp($0) * 10).rounded() / 10 }
                ),
                in: log(range.lowerBound)...log(range.upperBound)
            )
            .tint(.yellow)
        }
        .padding(.vertical, 4)
    }
}
