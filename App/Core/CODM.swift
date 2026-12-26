import UIKit
import ObjectiveC

/// Único punto en el que AimSense toca a CODM: pedir a LaunchServices que lo
/// abra, como si pulsaras su icono. No hay socket, ni hook, ni sesión: un
/// evento, una vez, al armar.
enum CODM {
    static let bundleID = "com.activision.callofduty.shooter"

    /// Si CODM está instalado, según LaunchServices.
    static var isInstalled: Bool {
        guard let ws = workspace() else { return false }
        if let v = bool(ws, "applicationIsInstalled:", bundleID as NSString) { return v }

        // Respaldo: recorrer la lista de apps instaladas.
        let sel = NSSelectorFromString("allInstalledApplications")
        guard let m = class_getInstanceMethod(type(of: ws), sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        let apps = fn(ws, sel)?.takeUnretainedValue() as? [NSObject] ?? []
        return apps.contains { ($0.value(forKey: "bundleIdentifier") as? String) == bundleID }
    }

    /// Pide a LaunchServices que lance CODM. Se llama una vez, al armar.
    @discardableResult
    static func open() -> Bool {
        guard let ws = workspace() else { return false }
        return bool(ws, "openApplicationWithBundleID:", bundleID as NSString) ?? false
    }

    // MARK: - LaunchServices (API privada, se llama en tiempo de ejecución)

    private static func workspace() -> AnyObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") else { return nil }
        let sel = NSSelectorFromString("defaultWorkspace")
        guard let m = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(cls, sel)?.takeUnretainedValue()
    }

    private static func bool(_ ws: AnyObject, _ name: String, _ arg: NSString?) -> Bool? {
        let sel = NSSelectorFromString(name)
        guard let m = class_getInstanceMethod(type(of: ws), sel) else { return nil }
        if let arg = arg {
            typealias Fn = @convention(c) (AnyObject, Selector, NSString) -> Bool
            let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            return fn(ws, sel, arg)
        }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(ws, sel)
    }
}
