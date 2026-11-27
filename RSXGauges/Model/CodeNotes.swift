import Combine
import Foundation

/// Free-text notes per trouble code ("replaced gas cap 11/26"), saved on device.
final class CodeNotes: ObservableObject {
    @Published private(set) var notes: [String: String] {
        didSet { defaults.set(notes, forKey: Self.key) }
    }

    private let defaults: UserDefaults
    private static let key = "codeNotes.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notes = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func note(for code: String) -> String { notes[code] ?? "" }

    func setNote(_ text: String, for code: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[code] = trimmed.isEmpty ? nil : text
    }
}
