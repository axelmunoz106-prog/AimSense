import Foundation
import Darwin
import CoreVideo

/// Transporte alternativo cuando no hay App Group (firma con certificados de
/// terceros): la extensión escucha en 127.0.0.1 y la app se conecta a leer los
/// frames. Mismo formato que el bus: 640×360 BGRA.
enum Loopback {
    static let port: UInt16 = 47821
    static let magic: UInt32 = 0x41494D31   // "AIM1"
}

// MARK: - Lado extensión

final class LoopbackServer {
    static let shared = LoopbackServer()

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var conn: Int32 = -1
    private var started = false
    private var landscapeFlag = true

    /// La extensión avisa si el juego va apaisado: viaja en la cabecera TCP.
    func setLandscape(_ on: Bool) {
        lock.lock(); landscapeFlag = on; lock.unlock()
    }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard !started else { return }
        started = true
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { Log.e("tcp", "socket() falló"); started = false; return }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var bufSize: Int32 = 2 << 20
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Loopback.port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            Log.e("tcp", "bind 127.0.0.1:\(Loopback.port) falló (errno \(errno))")
            close(fd)
            started = false
            return
        }
        listen(fd, 2)
        listenFD = fd
        Log.i("tcp", "escuchando en 127.0.0.1:\(Loopback.port)")
        Thread.detachNewThread { [weak self] in self?.acceptLoop(fd) }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 { break }
            let flags = fcntl(c, F_GETFL, 0)
            _ = fcntl(c, F_SETFL, flags | O_NONBLOCK)
            var noSigpipe: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))
            var bufSize: Int32 = 2 << 20
            setsockopt(c, SOL_SOCKET, SO_SNDBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
            lock.lock()
            if conn >= 0 { close(conn) }
            conn = c
            lock.unlock()
            Log.i("tcp", "app conectada")
        }
    }

    func stop() {
        lock.lock()
        if conn >= 0 { close(conn); conn = -1 }
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
        started = false
        lock.unlock()
    }

    /// Envía un frame si hay app conectada. Si el socket no traga, se descarta:
    /// nunca se bloquea la captura.
    func send(_ pb: CVPixelBuffer) {
        lock.lock()
        let fd = conn
        let flag = landscapeFlag
        lock.unlock()
        guard fd >= 0 else { return }

        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let row = w * 4

        var header = [Loopback.magic, UInt32(w), UInt32(h), flag ? UInt32(1) : UInt32(0)]
        if !writeAll(fd, header.withUnsafeBytes { $0.baseAddress! }, 16) { return }
        if rb == row {
            _ = writeAll(fd, base, row * h)
        } else {
            for y in 0..<h {
                if !writeAll(fd, base.advanced(by: y * rb), row) { return }
            }
        }
    }

    private func writeAll(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) -> Bool {
        var off = 0
        while off < n {
            let r = Darwin.send(fd, p.advanced(by: off), n - off, 0)
            if r <= 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN { return false }
                lock.lock()
                if conn == fd { close(fd); conn = -1 }
                lock.unlock()
                return false
            }
            off += r
        }
        return true
    }
}

// MARK: - Lado app

final class LoopbackClient {
    static let shared = LoopbackClient()

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var running = false
    private var pool: [CVPixelBuffer] = []
    private var cursor = 0
    private var latest: CVPixelBuffer?
    private var seq: UInt32 = 0
    private var readSeq: UInt32 = 0
    /// Último valor de "el juego va apaisado" recibido en la cabecera TCP.
    private(set) var lastLandscape = false

    func start() {
        lock.lock()
        let already = running
        running = true
        if pool.isEmpty {
            for _ in 0..<2 {
                var pb: CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault, K.fw, K.fh, kCVPixelFormatType_32BGRA, nil, &pb)
                if let pb = pb { pool.append(pb) }
            }
        }
        lock.unlock()
        guard !already else { return }
        Log.i("tcp", "cliente loopback arrancado")
        Thread.detachNewThread { [weak self] in self?.loop() }
    }

    func next() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard seq != readSeq, let pb = latest else { return nil }
        readSeq = seq
        return pb
    }

    /// Detiene el bucle de lectura (al desarmar). `shutdown` despierta el recv
    /// bloqueado para que el hilo salga en vez de quedarse colgado.
    func stop() {
        lock.lock()
        running = false
        let cur = fd
        lock.unlock()
        if cur >= 0 { shutdown(cur, SHUT_RDWR) }
    }

    private func loop() {
        while true {
            lock.lock()
            let alive = running
            lock.unlock()
            if !alive { break }

            if fd < 0 {
                fd = connectToServer()
                if fd < 0 { usleep(300_000); continue }
                Log.i("tcp", "conectado a la extensión")
            }
            guard let pb = readFrame() else {
                close(fd)
                fd = -1
                usleep(150_000)
                continue
            }
            lock.lock()
            latest = pb
            seq &+= 1
            let first = seq == 1
            lock.unlock()
            if first { Log.i("tcp", "primer frame recibido por loopback") }
        }
    }

    private func readFrame() -> CVPixelBuffer? {
        var header = [UInt32](repeating: 0, count: 4)
        guard readAll(header.withUnsafeMutableBytes { $0.baseAddress! }, 16) else { return nil }
        let magic = UInt32(littleEndian: header[0])
        let w = Int(UInt32(littleEndian: header[1]))
        let h = Int(UInt32(littleEndian: header[2]))
        guard magic == Loopback.magic, w == K.fw, h == K.fh else { return nil }
        lastLandscape = (header[3] & 1) != 0

        lock.lock()
        let pb = pool[cursor % max(1, pool.count)]
        cursor += 1
        lock.unlock()

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let rb = CVPixelBufferGetBytesPerRow(pb)
        let row = K.fw * 4
        if rb == row {
            guard readAll(base, row * K.fh) else { return nil }
        } else {
            for y in 0..<K.fh {
                guard readAll(base.advanced(by: y * rb), row) else { return nil }
            }
        }
        return pb
    }

    private func readAll(_ p: UnsafeMutableRawPointer, _ n: Int) -> Bool {
        var off = 0
        while off < n {
            let r = recv(fd, p.advanced(by: off), n - off, 0)
            if r <= 0 { return false }
            off += r
        }
        return true
    }

    private func connectToServer() -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var bufSize: Int32 = 2 << 20
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Loopback.port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 { close(fd); return -1 }
        return fd
    }
}
