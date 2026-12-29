import Foundation
import CoreGraphics
import UIKit
import Darwin

/// Mueve la mira de verdad. Dos vías, la primera que funcione:
///  1. AimTouch: un dylib inyectado en CODM escucha en 127.0.0.1:8765 y
///     sintetiza toques dentro del propio juego (siempre llegan).
///  2. IOHID: si no hay dylib, se inyectan dedos en el sistema con las
///     funciones privadas de IOHID (solo si el iOS deja; a veces los descarta).
final class TouchInjector {
    static let shared = TouchInjector()

    enum Backend: String {
        case none = "sin vía"
        case dylib = "AimTouch en CODM"
        case iohid = "IOHID"
    }

    /// Se consiguió enlazar con IOHID (si no, esa vía no existe).
    private(set) var iohidReady = false
    /// Hay conexión viva con el dylib de CODM.
    private(set) var dylibConnected = false

    var backend: Backend {
        if dylibConnected { return .dylib }
        return iohidReady ? .iohid : .none
    }

    // MARK: - Funciones privadas de IOHID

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
    private var orientation: UIDeviceOrientation = .landscapeLeft

    // MARK: - Enlace con el dylib de CODM

    private let netQ = DispatchQueue(label: "com.tudominio.aimsense.touch.net", qos: .userInteractive)
    private var fd: Int32 = -1
    private var holding = false
    private var lastSent: CFAbsoluteTime = 0
    private var liftWork: DispatchWorkItem?
    private var lastTry: CFAbsoluteTime = 0

    private var _count = 0
    /// Toques inyectados desde el arranque, para la interfaz y el registro.
    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return _count
    }

    private init() {
        // IOKit está en Frameworks (no en PrivateFrameworks) y no viene cargado
        // en el proceso: se abre a mano. Si el sistema ya lo tiene cargado,
        // RTLD_DEFAULT también encuentra los símbolos.
        var h: UnsafeMutableRawPointer? = nil
        for path in ["/System/Library/Frameworks/IOKit.framework/IOKit",
                     "/System/Library/PrivateFrameworks/IOKit.framework/IOKit"] {
            h = dlopen(path, RTLD_NOW)
            if h != nil {
                Log.i("toque", "IOKit abierto: \(path)")
                break
            }
        }
        // RTLD_DEFAULT en Darwin es (void *)-2; Swift no lo exporta.
        let look: UnsafeMutableRawPointer? = h ?? UnsafeMutableRawPointer(bitPattern: -2)
        func sym(_ name: String) -> UnsafeMutableRawPointer? { dlsym(look, name) }

        guard let pCreate = sym("IOHIDEventSystemClientCreate") else {
            Log.e("toque", "falta IOHIDEventSystemClientCreate"); return
        }
        guard let pDispatch = sym("IOHIDEventSystemClientDispatchEvent") else {
            Log.e("toque", "falta IOHIDEventSystemClientDispatchEvent"); return
        }
        guard let pDigitizer = sym("IOHIDEventCreateDigitizerEvent") else {
            Log.e("toque", "falta IOHIDEventCreateDigitizerEvent"); return
        }
        guard let pFinger = sym("IOHIDEventCreateDigitizerFingerEvent") else {
            Log.e("toque", "falta IOHIDEventCreateDigitizerFingerEvent"); return
        }
        guard let pAppend = sym("IOHIDEventAppendEvent") else {
            Log.e("toque", "falta IOHIDEventAppendEvent"); return
        }
        createDigitizer = unsafeBitCast(pDigitizer, to: DigitizerFn.self)
        createFinger = unsafeBitCast(pFinger, to: FingerFn.self)
        append = unsafeBitCast(pAppend, to: AppendFn.self)
        dispatchFn = unsafeBitCast(pDispatch, to: DispatchFn.self)
        setFloat = sym("IOHIDEventSetFloatValue").map { unsafeBitCast($0, to: SetFloatFn.self) }
        setInt = sym("IOHIDEventSetIntegerValue").map { unsafeBitCast($0, to: SetIntFn.self) }
        setSender = sym("IOHIDEventSetSenderID").map { unsafeBitCast($0, to: SenderFn.self) }

        let create = unsafeBitCast(pCreate, to: ClientCreateFn.self)
        client = create(nil)
        iohidReady = client != nil
        if iohidReady {
            Log.i("toque", "IOHID listo")
        } else {
            Log.e("toque", "IOHIDEventSystemClientCreate falló")
        }
    }

    /// Intenta enlazar con el dylib de CODM (una vez cada 2 s). Lo llama el
    /// motor en cada frame de partida.
    func refresh() {
        if dylibConnected { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTry > 2 else { return }
        lastTry = now
        netQ.async { [weak self] in self?.connectLocked() }
    }

    private func connectLocked() {
        if fd >= 0 { return }
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(8765).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) { p -> Int32 in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            close(s)
            return
        }
        fd = s
        holding = false
        DispatchQueue.main.async { [weak self] in self?.dylibConnected = true }
        Log.i("toque", "AimTouch conectado (127.0.0.1:8765)")
    }

    private func writeLocked(_ text: String) {
        guard fd >= 0, let d = text.data(using: .utf8) else { return }
        var sent = 0
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            while sent < d.count {
                let n = send(fd, base + sent, d.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
        if sent < d.count { dropLocked() }
    }

    private func dropLocked() {
        if fd >= 0 { close(fd) }
        fd = -1
        holding = false
        DispatchQueue.main.async { [weak self] in self?.dylibConnected = false }
        Log.w("toque", "AimTouch desconectado")
    }

    private func sendDylibLocked(dxPt: Double, dyPt: Double) {
        guard fd >= 0 else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if !holding || now - lastSent > 0.3 {
            let s = Settings.shared
            writeLocked(String(format: "A %.3f %.3f\n", s.anchorX, s.anchorY))
            holding = true
        }
        writeLocked(String(format: "M %.2f %.2f\n", dxPt, dyPt))
        lastSent = now
        liftWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.fd >= 0, self.holding {
                self.writeLocked("U\n")
                self.holding = false
            }
        }
        liftWork = w
        netQ.asyncAfter(deadline: .now() + 0.2, execute: w)
        lock.lock(); _count += 1; lock.unlock()
    }

    // MARK: - Órdenes del solver

    /// Pide un arrastre de (dxPt, dyPt) puntos en el sentido de la imagen del
    /// juego. Si ya hay uno en marcha se queda solo el último.
    func drag(dxPt: Double, dyPt: Double) {
        if dylibConnected {
            netQ.async { [weak self] in self?.sendDylibLocked(dxPt: dxPt, dyPt: dyPt) }
            return
        }
        guard iohidReady else { return }
        lock.lock()
        pending = (dxPt, dyPt)
        let go = !busy
        if go { busy = true }
        lock.unlock()
        guard go else { return }
        queue.async { [weak self] in self?.drain() }
    }

    /// Levanta el dedo y descarta lo pendiente (al desarmar o perder objetivo).
    func cancel() {
        lock.lock()
        pending = nil
        let had = busy
        lock.unlock()
        guard had || holding else { return }
        netQ.async { [weak self] in
            guard let self else { return }
            self.liftWork?.cancel()
            self.liftWork = nil
            if self.fd >= 0, self.holding {
                self.writeLocked("U\n")
                self.holding = false
            }
        }
    }

    /// Prueba de que los toques llegan: arrastra hacia abajo.
    func probe() {
        if dylibConnected {
            netQ.async { [weak self] in
                guard let self, self.fd >= 0 else { return }
                let s = Settings.shared
                self.writeLocked(String(format: "A %.3f %.3f\n", s.anchorX, s.anchorY))
                self.writeLocked("M 0 60\n")
                self.writeLocked("U\n")
            }
            return
        }
        drag(dxPt: 0, dyPt: 90)
    }

    // MARK: - Vía IOHID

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

        guard sendEvent(.down, sx, sy) else { return }
        for i in 1...3 {
            let t = Double(i) / 3
            usleep(4000)
            _ = sendEvent(.move, sx + (ex - sx) * t, sy + (ey - sy) * t)
        }
        usleep(4000)
        _ = sendEvent(.up, ex, ey)

        lock.lock()
        _count += 1
        lock.unlock()
    }

    private enum Phase { case down, move, up }

    private func sendEvent(_ phase: Phase, _ nx: Double, _ ny: Double) -> Bool {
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
