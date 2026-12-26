import UIKit
import ObjectiveC
import Darwin

/// Único punto en el que AimSense toca a CODM: pedir a LaunchServices que lo
/// abra, como si pulsaras su icono. No hay socket, ni hook, ni sesión: un
/// evento, una vez, al armar.
enum CODM {
    /// Bundle IDs conocidos de CODM (global, Garena, Tencent).
    private static let known = [
        "com.activision.callofduty.shooter",
        "com.garena.game.codm",
        "com.tencent.tmgp.cod"
    ]

    private static var cached: String?
    private static var probed = false

    /// Bundle ID de CODM instalado (nil si LaunchServices no lo encuentra).
    static var bundleID: String? {
        if probed { return cached }
        probed = true
        loadFrameworks()

        let ids = installedIDs()
        for k in known where ids.contains(k) {
            cached = k
            Log.i("codm", "encontrado \(k)")
            return cached
        }
        if let any = ids.first(where: { $0.lowercased().contains("callofduty") }) {
            cached = any
            Log.i("codm", "encontrado por nombre \(any)")
            return cached
        }
        Log.w("codm", "sin lista de LaunchServices (\(ids.count) apps): se probará al abrir")
        return nil
    }

    static var isInstalled: Bool { bundleID != nil }

    /// Pide a LaunchServices que lance CODM. Se llama una vez, al armar.
    @discardableResult
    static func open() -> Bool {
        guard let ws = workspace() else {
            Log.w("codm", "open: sin LaunchServices")
            return false
        }
        // Si no se pudo detectar, se prueban los conocidos: abrir el que exista.
        var ids = known
        if let id = bundleID { ids = [id] + known.filter { $0 != id } }
        for id in ids {
            let ok = bool(ws, "openApplicationWithBundleID:", id as NSString) ?? false
            Log.i("codm", "abrir \(id): \(ok ? "ok" : "falló")")
            if ok {
                // Si abrió, existe: se da por encontrado aunque la lista venga vacía.
                cached = id
                probed = true
                Log.i("codm", "instalado: \(id)")
                return true
            }
        }
        // Último recurso: los esquemas URL que declara el CODM real en su
        // Info.plist (cod:// y codm://): LaunchServices lo abre igual que su icono.
        for scheme in ["cod://", "codm://"] {
            guard let url = URL(string: scheme) else { continue }
            if openURL(ws, url) {
                Log.i("codm", "abierto por esquema \(scheme)")
                return true
            }
        }
        return false
    }

    /// Vuelve a mirar si está instalado (por si lo instalan con la app abierta).
    static func refresh() {
        probed = false
        cached = nil
    }

    // MARK: - LaunchServices (API privada, en tiempo de ejecución)

    /// LSApplicationWorkspace vive en marcos que pueden no estar cargados todavía
    /// en nuestro proceso: se abren a mano antes de buscarlo.
    private static func loadFrameworks() {
        for path in [
            "/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
            "/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
            "/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices"
        ] {
            dlopen(path, RTLD_NOW)
        }
    }

    private static func workspace() -> AnyObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") else { return nil }
        let sel = NSSelectorFromString("defaultWorkspace")
        guard let m = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(cls, sel)?.takeUnretainedValue()
    }

    private static func installedIDs() -> Set<String> {
        guard let ws = workspace() else { return [] }
        var out = Set<String>()

        let sel = NSSelectorFromString("allInstalledApplications")
        if let m = class_getInstanceMethod(type(of: ws), sel) {
            typealias Fn = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
            let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
            if let arr = fn(ws, sel)?.takeUnretainedValue() as? [NSObject] {
                let bid = NSSelectorFromString("bundleIdentifier")
                for a in arr where a.responds(to: bid) {
                    if let id = a.value(forKey: "bundleIdentifier") as? String { out.insert(id) }
                }
            }
        }
        // Si no hay lista, al menos se prueban los conocidos uno a uno.
        if out.isEmpty {
            for id in known where bool(ws, "applicationIsInstalled:", id as NSString) == true {
                out.insert(id)
            }
        }
        return out
    }

    private static func openURL(_ ws: AnyObject, _ url: URL) -> Bool {
        let sel = NSSelectorFromString("openURL:")
        guard let m = class_getInstanceMethod(type(of: ws), sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, NSURL) -> Bool
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(ws, sel, url as NSURL)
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
