import SwiftUI

@MainActor
enum VibeBarHookLightPalette {
    static let fallbackBlue = Color(red: 32 / 255, green: 80 / 255, blue: 1)

    static func isAnimated(state: VibeBarState, reduceMotion: Bool) -> Bool {
        guard !reduceMotion, !state.hookPresentationIsMulti, state.hookSingleStateValue != nil else { return false }
        let mode = state.hookLightMode ?? 5
        return mode != 0 && mode != 6
    }

    static func colors(state: VibeBarState, at time: TimeInterval) -> [Color] {
        if state.hookPresentationIsMulti {
            return state.hookTaskStates.flatMap { task -> [Color] in
                let color: Color
                switch task {
                case .running: color = .blue
                case .waiting: color = .yellow
                case .done: color = .red
                case nil: color = .white.opacity(0.12)
                }
                return Array(repeating: color, count: 2)
            }
        }
        guard state.hookSingleStateValue != nil else {
            return Array(repeating: .white.opacity(0.12), count: 8)
        }
        let mode = state.hookLightMode ?? 5
        let base = fallbackBlue
        switch mode {
        case 1:
            let position = movingPosition(at: time, period: 2.4)
            return (0..<8).map { index in
                let brightness = max(0, 1 - abs(Double(index) - position) * 0.75)
                return base.opacity(0.12 + brightness * 0.82)
            }
        case 2:
            let position = movingPosition(at: time, period: 2.4)
            return (0..<8).map { index in
                let brightness = max(0, 1 - abs(Double(index) - position) * 0.7)
                let hue = (Double(index) / 8 + time * 0.25).truncatingRemainder(dividingBy: 1)
                return Color(hue: hue, saturation: 1, brightness: 0.15 + brightness * 0.85)
            }
        case 3, 4:
            let speed = mode == 3 ? 0.4 : 0.14
            return (0..<8).map { index in
                Color(hue: (Double(index) / 8 + time * speed).truncatingRemainder(dividingBy: 1),
                      saturation: 1, brightness: 0.9)
            }
        case 5:
            let breath = (sin(time * Double.pi * 0.9) + 1) / 2
            return Array(repeating: base.opacity(0.12 + breath * 0.78), count: 8)
        case 6:
            return (0..<8).map { index in
                let distance = abs(Double(index) - 3.5) / 3.5
                return base.opacity(0.2 + (1 - distance) * 0.65)
            }
        case 7:
            let phase = time.truncatingRemainder(dividingBy: 1.6) / 1.6
            let radius = phase * 3.5 * 1.8
            return (0..<8).map { index in
                let distance = abs(Double(index) - 3.5)
                let wave = max(0, 1 - abs(distance - radius) * 0.8)
                return base.opacity(0.1 + wave * 0.85)
            }
        case 8:
            let phase = time.truncatingRemainder(dividingBy: 1.8) / 1.8
            let position = phase * 11 - 1.5
            return (0..<8).map { index in
                let distance = Double(index) - position
                let tail = distance >= 0 ? 0 : max(0, 1 + distance * 0.25)
                let head = distance >= 0 && distance < 1.5 ? max(0, 1 - distance * 0.65) : 0
                return base.opacity(0.08 + max(tail, head) * 0.88)
            }
        case 9:
            let position = movingPosition(at: time, period: 2)
            return (0..<8).map { index in
                let distance = abs(Double(index) - position)
                let brightness = distance < 1.5 ? 1 - distance * 0.3 : 0
                return base.opacity(0.08 + max(0, brightness) * 0.88)
            }
        case 10:
            let pulse = (sin(time * Double.pi * 2.5) + 1) / 2
            return (0..<8).map { index in
                let distance = abs(Double(index) - 3.5) / 3.5
                let intensity = pulse * max(0, 1 - distance * 0.8)
                return base.opacity(0.08 + intensity * 0.88)
            }
        case 11:
            let brightness = sin(time * Double.pi * 4) > 0 ? 0.9 : 0.1
            return Array(repeating: Color(red: 1, green: 0.6, blue: 0).opacity(brightness), count: 8)
        case 12:
            let green = Color(red: 0.1, green: 0.85, blue: 0.3)
            let position = time.truncatingRemainder(dividingBy: 2) / 2 * 10 - 1
            return (0..<8).map { index in
                green.opacity(Double(index) <= position ? 0.96 : 0.08)
            }
        case 13:
            let blue = Color(red: 0.2, green: 0.5, blue: 1)
            return (0..<8).map { index in
                let wave = (sin(time * Double.pi * 0.8 + Double(index) * 0.6) + 1) / 2
                return blue.opacity(0.15 + wave * 0.75)
            }
        case 14:
            let red = Color(red: 1, green: 0.15, blue: 0.1)
            let pulse = (sin(time * Double.pi * 0.5) + 1) / 2
            return Array(repeating: red.opacity(0.1 + pulse * 0.6), count: 8)
        case 15:
            let green = Color(red: 0.1, green: 0.85, blue: 0.3)
            let position = time.truncatingRemainder(dividingBy: 3) / 3 * 8
            return (0..<8).map { index in
                green.opacity(Double(index) < position ? 0.85 : 0.08)
            }
        case 16:
            let amber = Color(red: 1, green: 0.75, blue: 0.2)
            let breath = (sin(time * Double.pi * 1.2) + 1) / 2
            let centerBlink = sin(time * Double.pi * 3) > 0 ? 1.0 : 0.4
            return (0..<8).map { index in
                let distance = abs(Double(index) - 3.5) / 3.5
                let intensity = distance < 0.2 ? centerBlink : breath * (1 - distance * 0.5)
                return amber.opacity(0.1 + intensity * 0.8)
            }
        default:
            return Array(repeating: .white.opacity(0.12), count: 8)
        }
    }

    private static func movingPosition(at time: TimeInterval, period: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return phase < 0.5 ? phase * 14 : (1 - (phase - 0.5) * 2) * 7
    }
}
