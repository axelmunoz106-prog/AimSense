import Foundation

/// Cuándo se considera que el juego está al frente y con imagen viva.
enum GameLink {
    static func isFrontmost(framesFresh: Bool) -> Bool {
        guard framesFresh else { return false }
        if let front = FrontmostApp.bundleID { return front == CODM.bundleID }
        // En el simulador SpringBoard no da dato: no se bloquea.
        return true
    }
}
