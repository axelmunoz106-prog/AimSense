import Foundation

/// Cuándo se considera que el juego está al frente y con imagen viva.
enum GameLink {
    static func isFrontmost(framesFresh: Bool) -> Bool {
        guard framesFresh else { return false }
        if let front = FrontmostApp.bundleID, let id = CODM.bundleID { return front == id }
        // Sin dato de SpringBoard o de LaunchServices no se bloquea.
        return true
    }
}
