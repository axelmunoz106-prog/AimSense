// AimMenu: menú oculto que vive dentro de CODM (va en el mismo dylib que
// AimTouch). No deja nada a la vista: ni botón flotante ni ventana desde que
// arranca; solo un gesto discreto (tres dedos inmóviles un segundo) abre un
// panel que se cierra igual o con su botón "Cerrar". Al cerrarse no queda
// ventana ni vista en pantalla: la ventana se tira.
//
// De momento el panel hace una sola cosa: reiniciar la cuenta de invitado
// (borra los datos locales de sesión de CODM para que entre como invitado
// nuevo), con confirmación antes de borrar.

#import <UIKit/UIKit.h>
#import <Security/Security.h>

#pragma mark - Estado

static UIWindow *gMenuWindow = nil;
static BOOL gMenuOpen = NO;
static UILongPressGestureRecognizer *gGesture = nil;
static id gGestureTarget = nil;

static void ATOpenMenu(void);
static void ATCloseMenu(void);
static void ATEnsureGesture(void);

#pragma mark - Reinicio de la cuenta de invitado

// Borra los archivos de sesión/cuenta que el juego guarda en su contenedor y
// los elementos del llavero a los que tiene acceso. Después, CODM entra como
// invitado nuevo cuando se cierra y se vuelve a abrir.
static NSUInteger ATResetGuest(void) {
    NSUInteger removed = 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *home = NSHomeDirectory();
    NSArray<NSString *> *dirs = @[@"Documents", @"Library/Preferences",
                                  @"Library/Application Support", @"Library/Caches", @"tmp"];
    NSArray<NSString *> *keys = @[@"account", @"guest", @"session", @"login", @"auth", @"token",
                                  @"identity", @"deviceid", @"device_id", @"device-id", @"player",
                                  @"userinfo", @"userdata", @"openudid", @"uuid", @"activision",
                                  @"callofduty"];

    for (NSString *d in dirs) {
        NSString *dir = [home stringByAppendingPathComponent:d];
        NSDirectoryEnumerator *e = [fm enumeratorAtPath:dir];
        for (NSString *sub in e) {
            NSString *low = sub.lowercaseString;
            BOOL hit = NO;
            for (NSString *k in keys) {
                if ([low containsString:k]) { hit = YES; break; }
            }
            if (!hit) continue;
            NSString *full = [dir stringByAppendingPathComponent:sub];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) continue;
            if ([fm removeItemAtPath:full error:nil]) removed++;
        }
    }

    // Llavero: identificadores y tokens de la sesión de invitado.
    NSArray *classes = @[(__bridge id)kSecClassGenericPassword,
                         (__bridge id)kSecClassInternetPassword];
    for (id cls in classes) {
        NSDictionary *q = @{(__bridge id)kSecClass: cls};
        if (SecItemDelete((__bridge CFDictionaryRef)q) == errSecSuccess) removed++;
    }
    return removed;
}

#pragma mark - Panel

static const CGFloat kPanelW = 340;
static const CGFloat kPanelH = 232;

@interface ATMenuController : UIViewController
@property (nonatomic, weak) UIView *panelView;
@property (nonatomic, copy) void (^onClose)(void);
@end

@implementation ATMenuController {
    UIView *_panel;
    UILabel *_title;
    UILabel *_hint;
    UILabel *_text;
    UIButton *_primary;
    UIButton *_secondary;
    int _state;    // 0 acción, 1 confirmar, 2 hecho
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    _panel = [[UIView alloc] initWithFrame:CGRectZero];
    _panel.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.97];
    _panel.layer.cornerRadius = 18;
    _panel.layer.borderWidth = 1;
    _panel.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.16].CGColor;
    _panel.clipsToBounds = YES;
    [self.view addSubview:_panel];
    self.panelView = _panel;

    _title = [[UILabel alloc] initWithFrame:CGRectZero];
    _title.text = @"Menú";
    _title.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    _title.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [_panel addSubview:_title];

    _hint = [[UILabel alloc] initWithFrame:CGRectZero];
    _hint.text = @"Tres dedos inmóviles 1 s: abrir o cerrar";
    _hint.textColor = [UIColor colorWithWhite:0.42 alpha:1];
    _hint.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
    [_panel addSubview:_hint];

    _text = [[UILabel alloc] initWithFrame:CGRectZero];
    _text.textColor = [UIColor whiteColor];
    _text.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _text.numberOfLines = 0;
    [_panel addSubview:_text];

    _primary = [UIButton buttonWithType:UIButtonTypeCustom];
    _primary.backgroundColor = [UIColor colorWithRed:0.11 green:0.42 blue:0.86 alpha:1];
    _primary.layer.cornerRadius = 12;
    _primary.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [_primary setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_primary addTarget:self action:@selector(primaryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_panel addSubview:_primary];

    _secondary = [UIButton buttonWithType:UIButtonTypeCustom];
    _secondary.backgroundColor = [UIColor clearColor];
    _secondary.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    [_secondary setTitleColor:[UIColor colorWithWhite:0.72 alpha:1] forState:UIControlStateNormal];
    [_secondary addTarget:self action:@selector(secondaryTapped) forControlEvents:UIControlEventTouchUpInside];
    [_panel addSubview:_secondary];

    _state = 0;
    [self applyState];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect b = self.view.bounds;
    _panel.frame = CGRectMake((b.size.width - kPanelW) / 2, (b.size.height - kPanelH) / 2,
                              kPanelW, kPanelH);
    CGFloat w = kPanelW;
    _title.frame = CGRectMake(18, 14, w - 36, 18);
    _hint.frame = CGRectMake(18, 32, w - 36, 14);
    _text.frame = CGRectMake(18, 58, w - 36, 62);
    _primary.frame = CGRectMake(16, 126, w - 32, 50);
    _secondary.frame = CGRectMake(16, 182, w - 32, 36);
}

- (void)applyState {
    if (_state == 0) {
        _text.text = @"Inicia sesión de invitado nueva en CODM.";
        [_primary setTitle:@"Reiniciar cuenta de invitado" forState:UIControlStateNormal];
        [_secondary setTitle:@"Cerrar" forState:UIControlStateNormal];
        _secondary.hidden = NO;
    } else if (_state == 1) {
        _text.text = @"¿Borrar los datos locales de la sesión de invitado? Puede restablecerse algún ajuste del juego.";
        [_primary setTitle:@"Sí, reiniciar" forState:UIControlStateNormal];
        [_secondary setTitle:@"Cancelar" forState:UIControlStateNormal];
        _secondary.hidden = NO;
    } else {
        _text.text = @"Hecho. Cierra y vuelve a abrir CODM para entrar como invitado nuevo.";
        [_primary setTitle:@"Cerrar" forState:UIControlStateNormal];
        _secondary.hidden = YES;
    }
}

- (void)primaryTapped {
    if (_state == 0) {
        _state = 1;
        [self applyState];
    } else if (_state == 1) {
        ATResetGuest();
        _state = 2;
        [self applyState];
    } else {
        if (self.onClose) self.onClose();
    }
}

- (void)secondaryTapped {
    if (_state == 1) {
        _state = 0;
        [self applyState];
    } else {
        if (self.onClose) self.onClose();
    }
}

@end

// La ventana solo recibe el toque si cae dentro del panel: fuera de él, el
// juego sigue jugándose como si el menú no estuviera.
@interface ATMenuWindow : UIWindow
@property (nonatomic, weak) UIView *panelView;
@end

@implementation ATMenuWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (!v || v == self || v == self.rootViewController.view) return nil;
    if (self.panelView && ![v isDescendantOfView:self.panelView]) return nil;
    return v;
}
@end

static UIWindow *ATMainWindow(void) {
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

static void ATOpenMenu(void) {
    if (gMenuOpen) return;
    UIWindow *game = ATMainWindow();
    UIWindowScene *scene = game.windowScene;
    ATMenuWindow *w = nil;
    if (scene) {
        w = [[ATMenuWindow alloc] initWithWindowScene:scene];
    } else {
        w = [[ATMenuWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }
    w.frame = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    w.windowLevel = UIWindowLevelAlert + 50;
    w.backgroundColor = [UIColor clearColor];
    ATMenuController *vc = [[ATMenuController alloc] init];
    vc.onClose = ^{ ATCloseMenu(); };
    w.rootViewController = vc;
    (void)vc.view;                 // fuerza viewDidLoad para tener el panel
    w.panelView = vc.panelView;
    w.hidden = NO;
    gMenuWindow = w;
    gMenuOpen = YES;
}

static void ATCloseMenu(void) {
    if (!gMenuOpen) return;
    gMenuOpen = NO;
    gMenuWindow.hidden = YES;
    gMenuWindow.rootViewController = nil;
    gMenuWindow = nil;
}

#pragma mark - Gesto y arranque

@interface ATGestureTarget : NSObject
@end

@implementation ATGestureTarget
- (void)fired:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        if (gMenuOpen) ATCloseMenu(); else ATOpenMenu();
    }
}
@end

static void ATEnsureGesture(void) {
    UIWindow *w = ATMainWindow();
    if (!w) return;
    if (gGesture.view && gGesture.view.window) return;
    if (!gGesture) {
        if (!gGestureTarget) gGestureTarget = [[ATGestureTarget alloc] init];
        gGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:gGestureTarget
                                                               action:@selector(fired:)];
        gGesture.numberOfTouchesRequired = 3;
        gGesture.minimumPressDuration = 1.0;
        gGesture.allowableMovement = 15;
        gGesture.cancelsTouchesInView = NO;
        gGesture.delaysTouchesBegan = NO;
        gGesture.delaysTouchesEnded = NO;
    }
    if (gGesture.view) [gGesture.view removeGestureRecognizer:gGesture];
    [w addGestureRecognizer:gGesture];
}

__attribute__((constructor))
static void AimMenuInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        ATEnsureGesture();
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) { ATEnsureGesture(); }];
        [nc addObserverForName:UIWindowDidBecomeKeyNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) { ATEnsureGesture(); }];
        // El juego cambia de ventana al entrar en la partida: se revisa de vez
        // en cuando sin crear ninguna vista.
        [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer *t) {
            ATEnsureGesture();
        }];
    });
}
