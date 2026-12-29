import Foundation
import CoreGraphics
import UIKit
import Darwin

/// Mueve la mira de verdad: inyecta dedos en el sistema con las funciones
/// privadas de IOHID (las mismas que usan los auto-clickers de iOS). En cada
/// frame con objetivo arrastra unos puntos hacia el enemigo, que es lo que gira
/// la cámara en CODM. Usa API privada: vale para instalaciones hechas a mano,
/// no para la App Store.
final class TouchInjector {
    static let shared = TouchInjector()

    /// Se consiguió enlazar con IOHID (si no, no hay forma de mover nada).
    private(set) var available = false

    // Funciones privadas, resueltas con dlsym para no enlazar cabeceras.
    private typealias ClientCreateFn = @convention(c) (CFAllocator?) -> OpaquePointer?
    private typealias DispatchFn = @convention(c) (OpaquePointer?, OpaquePointer?) -> Void
    private typealias DigitizerFn = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32,
                                                    UInt32, UInt32, Double, Double, Double, Double,
                                                    Double, Bool, Bool, UInt32) -> OpaquePointer?
    private typealias FingerFn = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32,
                                                 UInt32, Double, Double, Double, Double, Double,
                                                 Bool, Bool, UInt32) -> OpaquePointer?
    private typealias AppendFn = @convention(c) (OpaquePointer?, OpaquePointer?, UInt32) -> Void
    private typealias SetFloatFn = @convention(c) (OpaquePointer?, UInt32, Double) -> Void
    private typealias SetIntFn = @convention(c) (OpaquePointer?, UInt32, Int64) -> Void
    private typealias SenderFn = @convention(c) (OpaquePointer?, UInt64) -> Void

    // Campos de IOHIDEvent que se marcan igual que en un toque real.
    private let fIsBuiltIn: UInt32 = 4
    private let fDisplayIntegrated: UInt32 = (11 << 16) + 25
    private let fMajorRadius: UInt32 = (11 << 16) + 20
    private let senderID: UInt64 = 0x8000000817319375

    // Máscaras de dedo (IOHIDDigitizerEventMask).
    private let mTouch: UInt32 = 1 << 1
    private let mPosition: UInt32 = 1 << 2
    private let mIdentity: UInt32 = 1 << 5
    private let mAttribute: UInt32 = 1 << 6

    private var client: OpaquePointer?
    private var createDigitizer: DigitizerFn?
    private var createFinger: FingerFn?
    private var append: AppendFn?
    private var setFloat: SetFloatFn?
    private var setInt: SetIntFn?
    private var setSender: SenderFn?
    private var dispatchFn: DispatchFn?

    private let queue = DispatchQueue(label: "com.tudominio.aimsense.touch", qos: .userInteractive)
    private let lock = NSLock()
    private var busy = false
    private var pending: (dx: Double, dy: Double)?
    private var _count = 0
    private var orientation: UIDeviceOrientation = .landscapeLeft

    /// Toques inyectados desde el arranque, para la interfaz y el registro.
    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return _count
    }

    private init() {
        let path = "/System/Library/PrivateFrameworks/IOKit.framework/IOKit"
        guard let h = dlopen(path, RTLD_NOW),
              let pCreate = dlsym(h, "IOHIDEventSystemClientCreate"),
              let pDispatch = dlsym(h, "IOHIDEventSystemClientDispatchEvent"),
              let pDigitizer = dlsym(h, "IOHIDEventCreateDigitizerEvent"),
              let pFinger = dlsym(h, "IOHIDEventCreateDigitizerFingerEvent"),
              let pAppend = dlsym(h, "IOHIDEventAppendEvent") else {
            Log.e("toque", "IOHID no disponible")
            return
        }
        createDigitizer = unsafeBitCast(pDigitizer, to: DigitizerFn.self)
        createFinger = unsafeBitCast(pFinger, to: FingerFn.self)
        append = unsafeBitCast(pAppend, to: AppendFn.self)
        dispatchFn = unsafeBitCast(pDispatch, to: DispatchFn.self)
        setFloat = dlsym(h, "IOHIDEventSetFloatValue").map { unsafeBitCast($0, to: SetFloatFn.self) }
        setInt = dlsym(h, "IOHIDEventSetIntegerValue").map { unsafeBitCast($0, to: SetIntFn.self) }
        setSender = dlsym(h, "IOHIDEventSetSenderID").map { unsafeBitCast($0, to: SenderFn.self) }

        let create = unsafeBitCast(pCreate, to: ClientCreateFn.self)
        client = create(nil)
        available = client != nil
        if available {
            Log.i("toque", "IOHID listo")
        } else {
            Log.e("toque", "IOHIDEventSystemClientCreate falló")
        }
    }

    /// Pide un arrastre de (dxPt, dyPt) puntos en el sentido de la imagen del
    /// juego. Si ya hay uno en marcha se queda solo el último: nunca se acumulan
    /// gestos atrasados.
    func drag(dxPt: Double, dyPt: Double) {
        guard available else { return }
        lock.lock()
        pending = (dxPt, dyPt)
        let go = !busy
        if go { busy = true }
        lock.unlock()
        guard go else { return }
        queue.async { [weak self] in self?.drain() }
    }

    /// Descarta lo pendiente (al desarmar o salir de partida).
    func cancel() {
        lock.lock()
        pending = nil
        lock.unlock()
    }

    /// Arrastre de prueba hacia abajo, para ver que los toques llegan.
    func probe() {
        drag(dxPt: 0, dyPt: 90)
    }

    private func drain() {
        while true {
            lock.lock()
            guard let p = pending else {
                busy = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()
            swipe(dxPt: p.dx, dyPt: p.dy)
            usleep(6000)
        }
    }

    private func refreshOrientation() {
        let o = UIDevice.current.orientation
        if o == .landscapeLeft || o == .landscapeRight { orientation = o }
    }

    /// Un gesto completo: apoya el dedo, lo mueve en tres pasos y lo levanta.
    /// El arrastre se pasa a coordenadas normalizadas del panel, que siguen la
    /// orientación física (retrato) aunque el juego esté en horizontal.
    private func swipe(dxPt: Double, dyPt: Double) {
        refreshOrientation()
        let s = Settings.shared
        let size = UIScreen.main.bounds.size
        let w = max(Double(size.width), 1)
        let h = max(Double(size.height), 1)
        let dx = dxPt * (s.invertAimX ? -1 : 1)
        let dy = dyPt * (s.invertAimY ? -1 : 1)

        let dnx: Double, dny: Double
        switch orientation {
        case .landscapeRight:
            // juego → derecha = -eje y del panel; juego → abajo = +eje x
            dnx = dy / w
            dny = -dx / h
        case .portrait, .portraitUpsideDown:
            dnx = dx / w
            dny = dy / h
        default:
            // landscapeLeft: juego → derecha = +eje y del panel; abajo = -eje x
            dnx = -dy / w
            dny = dx / h
        }

        // Un arrastre mínimo para que el juego no lo lea como un toque seco.
        let mag = hypot(dnx, dny)
        if mag < 0.004 {
            let f = mag > 0 ? 0.004 / mag : 0
            let fx = dnx * f
            let fy = mag > 0 ? dny * f : 0.004
            emit(ax: s.anchorX, ay: s.anchorY, bx: s.anchorX + fx, by: s.anchorY + fy)
            return
        }
        emit(ax: s.anchorX, ay: s.anchorY, bx: s.anchorX + dnx, by: s.anchorY + dny)
    }

    private func emit(ax: Double, ay: Double, bx: Double, by: Double) {
        let clamp: (Double) -> Double = { min(max($0, 0.03), 0.97) }
        let sx = clamp(ax), sy = clamp(ay)
        let ex = clamp(bx), ey = clamp(by)
        guard abs(ex - sx) > 0.0005 || abs(ey - sy) > 0.0005 else { return }

        guard send(.down, sx, sy) else { return }
        for i in 1...3 {
            let t = Double(i) / 3
            usleep(4000)
            _ = send(.move, sx + (ex - sx) * t, sy + (ey - sy) * t)
        }
        usleep(4000)
        _ = send(.up, ex, ey)

        lock.lock()
        _count += 1
        lock.unlock()
    }

    private enum Phase { case down, move, up }

    private func send(_ phase: Phase, _ nx: Double, _ ny: Double) -> Bool {
        guard let client, let createDigitizer, let createFinger, let append,
              let dispatchFn else { return false }
        let flags: UInt32
        let button: UInt32
        let touch: Bool
        switch phase {
        case .down:
            flags = mAttribute | mTouch | mIdentity; button = 1; touch = true
        case .move:
            flags = mPosition | mAttribute; button = 1; touch = true
        case .up:
            flags = mAttribute | mTouch | mIdentity; button = 0; touch = false
        }
        let tc = mach_absolute_time()
        guard let parent = createDigitizer(nil, tc, 3, 0, 0, flags, 0,
                                           nx, ny, 0, 0, 0, touch, touch, 0) else { return false }
        guard let child = createFinger(nil, tc, 2, 2, flags, button,
                                       nx, ny, 0, 0.4, 0, touch, touch, 0) else {
            release(parent)
            return false
        }
        setInt?(parent, fIsBuiltIn, 0)
        setInt?(parent, fDisplayIntegrated, 1)
        setFloat?(child, fMajorRadius, 0.5)
        setSender?(parent, senderID)
        append(parent, child, 0)
        dispatchFn(client, parent)
        release(parent)
        return true
    }

    private func release(_ p: OpaquePointer) {
        Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(p)).release()
    }
}
