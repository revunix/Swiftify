import Foundation

/// A failure inside the PlayPlay engine.
nonisolated struct PlayPlayError: Error, LocalizedError, Equatable, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}
