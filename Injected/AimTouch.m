// AimTouch: se inyecta dentro de CODM y mueve la mira desde el propio juego.
// AimSense le habla por 127.0.0.1:8765 y este dylib sintetiza toques reales con
// las clases privadas de UIKit (la técnica de ZSFakeTouch/KIF), que sí llegan a
// la vista del juego aunque la app que manda esté en segundo plano.
//
// Protocolo (una línea por orden, texto plano):
//   A <x> <y>   apoya el dedo en (x, y) normalizado dentro de la ventana
//   M <dx> <dy> mueve el dedo (dx, dy) puntos (los de la imagen del juego)
//   U           levanta el dedo
// Cualquier línea que empiece por # es un aviso para el registro de AimSense.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <arpa/inet.h>
#import <unistd.h>

#pragma mark - IOHID (el evento que UIKit exige desde iOS 9)

typedef void *ATIOHIDEventRef;
typedef ATIOHIDEventRef (*ATDigitizerFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
                                         uint32_t, uint32_t, double, double, double, double, double,
                                         bool, bool, uint32_t);
typedef ATIOHIDEventRef (*ATFingerFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
                                      uint32_t, double, double, double, double, double, bool, bool,
                                      uint32_t);
typedef void (*ATAppendFn)(ATIOHIDEventRef, ATIOHIDEventRef, uint32_t);
typedef void (*ATSetIntFn)(ATIOHIDEventRef, uint32_t, int64_t);

static ATDigitizerFn atCreateDigitizer = NULL;
static ATFingerFn atCreateFinger = NULL;
static ATAppendFn atAppend = NULL;
static ATSetIntFn atSetInt = NULL;

static void ATLoadIOHID(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/IOKit.framework/IOKit", RTLD_NOW);
        if (!h) h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        void *look = h ? h : RTLD_DEFAULT;
        atCreateDigitizer = (ATDigitizerFn)dlsym(look, "IOHIDEventCreateDigitizerEvent");
        atCreateFinger = (ATFingerFn)dlsym(look, "IOHIDEventCreateDigitizerFingerEvent");
        atAppend = (ATAppendFn)dlsym(look, "IOHIDEventAppendEvent");
        atSetInt = (ATSetIntFn)dlsym(look, "IOHIDEventSetIntegerValue");
    });
}

// Un dedo en (p) dentro de la ventana: 0 = apoyado, 1 = movido, 2 = levantado.
static ATIOHIDEventRef ATMakeHIDEvent(CGPoint p, int kind) {
    ATLoadIOHID();
    if (!atCreateDigitizer || !atCreateFinger || !atAppend) return NULL;
    uint64_t t = mach_absolute_time();
    BOOL down = (kind != 2);
    uint32_t mask = (kind == 1) ? 0x04 : 0x03;   // Position al mover; Range|Touch al apoyar y levantar
    ATIOHIDEventRef hand = atCreateDigitizer(NULL, t, 3 /* mano */, 0, 0, mask, 0,
                                             0, 0, 0, 0, 0, down, down, 0);
    if (!hand) return NULL;
    if (atSetInt) atSetInt(hand, (11 << 16) + 25 /* IsDisplayIntegrated */, 1);
    ATIOHIDEventRef finger = atCreateFinger(NULL, t, 1, 2, mask, 0,
                                            p.x, p.y, 0, down ? 0.5 : 0.0, 0.0,
                                            down, down, 0);
    if (!finger) { CFRelease(hand); return NULL; }
    if (atSetInt) atSetInt(finger, (11 << 16) + 25, 1);
    atAppend(hand, finger, 0);
    CFRelease(finger);
    return hand;
}

#pragma mark - Estado del dedo inyectado

static UITouch *gTouch = nil;      // el dedo que ve el juego
static CGPoint gPos = {0, 0};      // dónde está, en puntos de la ventana
static CGPoint gAnchor = {0, 0};   // dónde se apoya
static int gKind = -1;             // 0 apoyado, 1 movido, 2 levantado
static int gClient = -1;           // socket con AimSense

static void ATSendToClient(NSString *s);

#pragma mark - Toques de UIKit

static UIWindow *ATWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *w = app.keyWindow;
    if (!w) {
        for (UIWindow *c in app.windows.reverseObjectEnumerator) {
            if (c.isKeyWindow) { w = c; break; }
        }
    }
    if (!w) w = app.windows.firstObject;
    return w;
}

static void ATSetTouchHID(UITouch *t, CGPoint p, int kind) {
    ATIOHIDEventRef e = ATMakeHIDEvent(p, kind);
    if (!e) return;
    SEL sel = sel_registerName("_setHidEvent:");
    if ([t respondsToSelector:sel]) {
        ((void (*)(id, SEL, ATIOHIDEventRef))objc_msgSend)(t, sel, e);
    }
    CFRelease(e);
}

static UIEvent *ATMakeEvent(UITouch *t, CGPoint p, int kind) {
    UIApplication *app = [UIApplication sharedApplication];
    UIEvent *ev = nil;
    SEL touchesSel = sel_registerName("_touchesEvent");
    if ([app respondsToSelector:touchesSel]) {
        ev = ((UIEvent *(*)(id, SEL))objc_msgSend)(app, touchesSel);
        SEL clearSel = sel_registerName("_clearTouches");
        if ([ev respondsToSelector:clearSel]) {
            ((void (*)(id, SEL))objc_msgSend)(ev, clearSel);
        }
    }
    if (!ev) ev = [[UIEvent alloc] init];

    ATIOHIDEventRef e = ATMakeHIDEvent(p, kind);
    if (e) {
        SEL hidSel = sel_registerName("_setHIDEvent:");
        if ([ev respondsToSelector:hidSel]) {
            ((void (*)(id, SEL, ATIOHIDEventRef))objc_msgSend)(ev, hidSel, e);
        }
        CFRelease(e);
    }
    SEL addSel = sel_registerName("_addTouch:forDelayedDelivery:");
    if ([ev respondsToSelector:addSel]) {
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(ev, addSel, t, NO);
    }
    return ev;
}

static void ATDeliver(UITouch *t, CGPoint p, int kind) {
    UIEvent *ev = ATMakeEvent(t, p, kind);
    [[UIApplication sharedApplication] sendEvent:ev];
}

static BOOL ATDownAt(CGPoint p) {
    UIWindow *win = ATWindow();
    if (!win) { ATSendToClient(@"#sin ventana\n"); return NO; }

    UITouch *t = [[UITouch alloc] init];
    SEL setWindowSel = sel_registerName("setWindow:");
    if (![t respondsToSelector:setWindowSel]) {
        ATSendToClient(@"#UITouch sin setWindow\n");
        return NO;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(t, setWindowSel, win);

    SEL setLocSel = sel_registerName("_setLocationInWindow:resetPrevious:");
    if (![t respondsToSelector:setLocSel]) {
        ATSendToClient(@"#UITouch sin _setLocationInWindow\n");
        return NO;
    }
    ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(t, setLocSel, p, YES);

    UIView *hit = [win hitTest:p withEvent:nil];
    ((void (*)(id, SEL, id))objc_msgSend)(t, sel_registerName("setView:"), hit);
    ((void (*)(id, SEL, long))objc_msgSend)(t, sel_registerName("setPhase:"), (long)UITouchPhaseBegan);
    ((void (*)(id, SEL, double))objc_msgSend)(t, sel_registerName("setTimestamp:"),
                                              [[NSProcessInfo processInfo] systemUptime]);
    SEL tapSel = sel_registerName("setTapCount:");
    if ([t respondsToSelector:tapSel]) {
        ((void (*)(id, SEL, long))objc_msgSend)(t, tapSel, 1);
    }
    SEL firstSel = sel_registerName("_setIsFirstTouchForView:");
    if ([t respondsToSelector:firstSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(t, firstSel, YES);
    }
    SEL gestureSel = sel_registerName("setGestureView:");
    if ([t respondsToSelector:gestureSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(t, gestureSel, hit);
    }
    ATSetTouchHID(t, p, 0);

    gTouch = t;
    gPos = p;
    gKind = 0;
    ATDeliver(t, p, 0);
    // Igual que un dedo real: tras apoyar, queda quieto.
    ((void (*)(id, SEL, long))objc_msgSend)(t, sel_registerName("setPhase:"),
                                            (long)UITouchPhaseStationary);
    return YES;
}

static void ATMoveTo(CGPoint p) {
    if (!gTouch) return;
    ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(gTouch,
        sel_registerName("_setLocationInWindow:resetPrevious:"), p, NO);
    ((void (*)(id, SEL, double))objc_msgSend)(gTouch, sel_registerName("setTimestamp:"),
                                              [[NSProcessInfo processInfo] systemUptime]);
    ((void (*)(id, SEL, long))objc_msgSend)(gTouch, sel_registerName("setPhase:"),
                                            (long)UITouchPhaseMoved);
    ATSetTouchHID(gTouch, p, 1);
    gPos = p;
    gKind = 1;
    ATDeliver(gTouch, p, 1);
    ((void (*)(id, SEL, long))objc_msgSend)(gTouch, sel_registerName("setPhase:"),
                                            (long)UITouchPhaseStationary);
}

static void ATUp(void) {
    if (!gTouch) return;
    ((void (*)(id, SEL, double))objc_msgSend)(gTouch, sel_registerName("setTimestamp:"),
                                              [[NSProcessInfo processInfo] systemUptime]);
    ((void (*)(id, SEL, long))objc_msgSend)(gTouch, sel_registerName("setPhase:"),
                                            (long)UITouchPhaseEnded);
    ATSetTouchHID(gTouch, gPos, 2);
    gKind = 2;
    ATDeliver(gTouch, gPos, 2);
    gTouch = nil;
}

#pragma mark - Órdenes que llegan de AimSense

static void ATHandleLine(NSString *line) {
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    NSString *cmd = parts.firstObject;
    UIWindow *win = ATWindow();
    if (!win) { ATSendToClient(@"#sin ventana\n"); return; }
    CGRect b = win.bounds;
    if (b.size.width < 1 || b.size.height < 1) return;

    if ([cmd isEqualToString:@"A"] && parts.count >= 3) {
        double nx = [parts[1] doubleValue], ny = [parts[2] doubleValue];
        nx = fmin(fmax(nx, 0.02), 0.98);
        ny = fmin(fmax(ny, 0.02), 0.98);
        gAnchor = CGPointMake(nx * b.size.width, ny * b.size.height);
        if (!gTouch) {
            ATDownAt(gAnchor);
        } else {
            ATMoveTo(gAnchor);
        }
    } else if ([cmd isEqualToString:@"M"] && parts.count >= 3) {
        CGFloat dx = [parts[1] doubleValue], dy = [parts[2] doubleValue];
        if (!gTouch) {
            if (!ATDownAt(gAnchor)) return;
        }
        CGPoint np = CGPointMake(gPos.x + dx, gPos.y + dy);
        if (np.x < 2 || np.y < 2 || np.x > b.size.width - 2 || np.y > b.size.height - 2) {
            ATUp();
            ATDownAt(gAnchor);
            np = CGPointMake(gAnchor.x + dx, gAnchor.y + dy);
        }
        ATMoveTo(np);
    } else if ([cmd isEqualToString:@"U"]) {
        ATUp();
    }
}

#pragma mark - Socket con AimSense

static void ATSendToClient(NSString *s) {
    if (gClient < 0) return;
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    send(gClient, d.bytes, d.length, 0);
}

static void ATAcceptLoop(int listenFd) {
    for (;;) {
        int c = accept(listenFd, NULL, NULL);
        if (c < 0) {
            usleep(200000);
            continue;
        }
        int one = 1;
        setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        if (gClient >= 0) close(gClient);
        gClient = c;
        ATSendToClient(@"#aimtouch listo\n");

        // Lee órdenes hasta que AimSense cierre.
        char buf[512];
        NSMutableString *acc = [NSMutableString string];
        for (;;) {
            ssize_t n = recv(c, buf, sizeof(buf) - 1, 0);
            if (n <= 0) break;
            buf[n] = 0;
            [acc appendString:[NSString stringWithUTF8String:buf]];
            NSRange nl;
            while ((nl = [acc rangeOfString:@"\n"]).location != NSNotFound) {
                NSString *line = [acc substringToIndex:nl.location];
                [acc deleteCharactersInRange:NSMakeRange(0, nl.location + 1)];
                NSString *trim = [line stringByTrimmingCharactersInSet:
                                  [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trim.length == 0) continue;
                dispatch_async(dispatch_get_main_queue(), ^{
                    ATHandleLine(trim);
                });
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ATUp();
        });
        if (gClient == c) gClient = -1;
        close(c);
    }
}

static void ATStartServer(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(8765);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return;
    }
    if (listen(fd, 4) < 0) {
        close(fd);
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        ATAcceptLoop(fd);
    });
}

__attribute__((constructor))
static void AimTouchInit(void) {
    ATLoadIOHID();
    ATStartServer();
}
