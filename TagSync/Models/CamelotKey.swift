import SwiftUI

/// Represents a key in Camelot wheel notation (e.g. "8A", "8B").
/// A = minor, B = major. Numbers 1–12.
struct CamelotKey: Equatable {
    let number: Int     // 1–12
    let letter: String  // "A" or "B"

    /// Parse a Camelot string like "8A", "12B". Returns nil if unrecognised.
    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let last = String(s.last ?? "X").uppercased()
        guard last == "A" || last == "B" else { return nil }
        guard let num = Int(s.dropLast()), (1...12).contains(num) else { return nil }
        number = num
        letter = last
    }

    var display: String { "\(number)\(letter)" }

    // MARK: – Compatibility with the playing track

    enum Compatibility {
        case perfect        // same key (green)
        case compatible     // ±1 number same letter, or same number A↔B (yellow)
        case energyBoost    // +5 semitones = +7 positions same letter (orange)
        case none

        var color: Color {
            switch self {
            case .perfect:     return .green
            case .compatible:  return Color(red: 1, green: 0.75, blue: 0)
            case .energyBoost: return .orange
            case .none:        return .clear
            }
        }

        var isHighlighted: Bool { self != .none }
    }

    func compatibility(with other: CamelotKey) -> Compatibility {
        if self == other { return .perfect }

        // Relative major/minor: same number, opposite letter
        if number == other.number { return .compatible }

        let diff = ((other.number - number) + 12) % 12

        // Adjacent on the wheel (±1), same letter
        if letter == other.letter && (diff == 1 || diff == 11) { return .compatible }

        // Energy boost: +7 semitones = move +7 positions clockwise (same letter)
        if letter == other.letter && diff == 7 { return .energyBoost }

        return .none
    }
}

// MARK: – Camelot wheel label view

struct CamelotBadge: View {
    let keyString: String
    var compatibility: CamelotKey.Compatibility = .none
    var isCurrentKey: Bool = false

    var body: some View {
        Text(keyString.isEmpty ? "?" : keyString)
            .font(.caption2.monospacedDigit().bold())
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(background)
            .foregroundColor(foreground)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private var background: Color {
        if isCurrentKey { return .accentColor }
        switch compatibility {
        case .perfect:     return .green
        case .compatible:  return Color(red: 1, green: 0.75, blue: 0)
        case .energyBoost: return .orange
        case .none:        return Color(.systemGray5)
        }
    }

    private var foreground: Color {
        if isCurrentKey { return .white }
        switch compatibility {
        case .none: return .secondary
        default:    return .black
        }
    }
}
