import Foundation

// MARK: - Кривые скорости

enum Easing: String, CaseIterable, Identifiable {
    case linear, easeIn, easeOut, easeInOut, gentle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linear: return "Ровно"
        case .easeIn: return "Разгон"
        case .easeOut: return "Торможение"
        case .easeInOut: return "Плавно"
        case .gentle: return "Мягко"
        }
    }

    func apply(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        switch self {
        case .linear:
            return t
        case .easeIn:
            return t * t * t
        case .easeOut:
            let u = 1 - t
            return 1 - u * u * u
        case .easeInOut:
            return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        case .gentle:
            return -(cos(Double.pi * t) - 1) / 2
        }
    }
}

// MARK: - Траектория зума

struct ZoomPath {
    var from: Double
    var to: Double
    var duration: Double
    var easing: Easing
    var roundTrip: Bool

    /// Интерполяция идёт в логарифмической шкале: путь 1×→2× по ощущениям
    /// равен пути 2×→4×, поэтому скорость наезда воспринимается равномерной
    /// и не «ускоряется» к концу, как при линейном изменении кратности.
    func zoom(at progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        let q = roundTrip ? (p < 0.5 ? p * 2 : (1 - p) * 2) : p
        let e = easing.apply(q)
        let a = log(max(from, 0.01))
        let b = log(max(to, 0.01))
        return exp(a + (b - a) * e)
    }
}

// MARK: - Операторские приёмы

struct MoveSettings: Equatable {
    var start: Double
    var end: Double
    var duration: Double
    var easing: Easing
    var roundTrip: Bool

    var path: ZoomPath {
        ZoomPath(from: start, to: end, duration: duration, easing: easing, roundTrip: roundTrip)
    }

    var summary: String {
        let arrow = roundTrip ? "⇄" : "→"
        return "\(formatZoom(start)) \(arrow) \(formatZoom(end)) · \(formatSeconds(duration)) · \(easing.title.lowercased())"
    }
}

enum MoveKind: String, CaseIterable, Identifiable {
    case pushIn, pullOut, creep, crash, reveal, dollyZoom, pulse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pushIn: return "Наезд"
        case .pullOut: return "Отъезд"
        case .creep: return "Крип"
        case .crash: return "Крэш-зум"
        case .reveal: return "Раскрытие"
        case .dollyZoom: return "Вертиго"
        case .pulse: return "Пульс"
        }
    }

    var symbol: String {
        switch self {
        case .pushIn: return "arrow.up.left.and.arrow.down.right"
        case .pullOut: return "arrow.down.right.and.arrow.up.left"
        case .creep: return "tortoise"
        case .crash: return "bolt"
        case .reveal: return "binoculars"
        case .dollyZoom: return "figure.walk"
        case .pulse: return "waveform.path.ecg"
        }
    }

    var about: String {
        switch self {
        case .pushIn:
            return "Плавное приближение к объекту. Концентрирует внимание и усиливает эмоцию — классика для важной реплики или появления героя."
        case .pullOut:
            return "Камера «отходит» и раскрывает окружение. Работает на финал сцены, ощущение одиночества или масштаба."
        case .creep:
            return "Очень медленный, почти незаметный наезд. Зритель не видит движения, но чувствует нарастающее напряжение. Любимый приём триллеров."
        case .crash:
            return "Резкий рывок к объекту за доли секунды. Для шока, комедии или акцента на детали."
        case .reveal:
            return "Начинаем на теле с детали и уходим на сверхширокий: зритель вдруг понимает, где мы находимся."
        case .dollyZoom:
            return "Эффект Хичкока. Зум уходит на широкий угол, а вы в это время идёте к объекту. Объект остаётся того же размера, а пространство за ним «плывёт». Держите объект в жёлтой рамке."
        case .pulse:
            return "Короткий толчок вперёд и возврат. Акцент на бит музыки, удар или реакцию."
        }
    }

    /// Подсказка оператору во время движения (если приём требует физически двигаться).
    var operatorHint: String? {
        switch self {
        case .dollyZoom: return "Идите к объекту в ритме зума и держите его в рамке"
        default: return nil
        }
    }

    func defaults(for lenses: LensInfo) -> MoveSettings {
        let widest = lenses.lensStops.first ?? 1
        let tele = max(lenses.lensStops.last ?? 1, 3)
        var s: MoveSettings
        switch self {
        case .pushIn:
            s = MoveSettings(start: 1, end: 2.5, duration: 4, easing: .easeInOut, roundTrip: false)
        case .pullOut:
            s = MoveSettings(start: 2.5, end: 1, duration: 4, easing: .easeInOut, roundTrip: false)
        case .creep:
            s = MoveSettings(start: 1, end: 1.4, duration: 12, easing: .linear, roundTrip: false)
        case .crash:
            s = MoveSettings(start: 1, end: tele, duration: 0.35, easing: .easeIn, roundTrip: false)
        case .reveal:
            s = MoveSettings(start: tele, end: widest, duration: 6, easing: .easeOut, roundTrip: false)
        case .dollyZoom:
            s = MoveSettings(start: 2.5, end: 1, duration: 5, easing: .linear, roundTrip: false)
        case .pulse:
            s = MoveSettings(start: 1, end: 1.5, duration: 1.0, easing: .easeInOut, roundTrip: true)
        }
        s.start = lenses.clamp(s.start)
        s.end = lenses.clamp(s.end)
        return s
    }
}

func formatSeconds(_ value: Double) -> String {
    value < 10 ? String(format: "%.1f с", value) : String(format: "%.0f с", value)
}
