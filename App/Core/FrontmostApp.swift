import Foundation
import Darwin
import UIKit

/// Monitor de estado de SpringBoard: qué app está al frente.
/// SpringBoardServices se resuelve en tiempo de ejecución (sin símbolos privados
/// en tiempo de compilación). En el simulador no existe y devuelve nil.
enum FrontmostApp {
    private typealias PortFn = @convention(c) () -> mach_port_t
    private typealias FrontFn = @convention(c) (mach_port_t, UnsafeMutablePointer<CChar>) -> Int32

    private static let handle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW)
    private static let portSym = handle.flatMap { dlsym($0, "SBSSpringBoardServerPort") }
    private static let frontSym = handle.flatMap { dlsym($0, "SBFrontmostApplicationDisplayIdentifier") }
    private static var logged = false

    /// Bundle ID de la app que SpringBoard tiene al frente, o nil si no lo dice.
    static var bundleID: String? {
        guard let p = portSym, let f = frontSym else {
            if !logged { logged = true; Log.w("sb", "SpringBoardServices sin símbolos") }
            return nil
        }
        let port = unsafeBitCast(p, to: PortFn.self)()
        var buf = [CChar](repeating: 0, count: 512)
        let rc = unsafeBitCast(f, to: FrontFn.self)(port, &buf)
        guard rc == 0 else {
            if !logged { logged = true; Log.w("sb", "SpringBoard no responde (rc \(rc))") }
            return nil
        }
        let s = String(cString: buf)
        if !logged {
            logged = true
            Log.i("sb", s.isEmpty ? "SpringBoard sin app al frente" : "al frente: \(s)")
        }
        return s.isEmpty ? nil : s
    }

    /// Si CODM es la app que está al frente (falso si no se sabe cuál es CODM).
    static var isCODM: Bool {
        guard let id = CODM.bundleID else { return false }
        return bundleID == id
    }
}
