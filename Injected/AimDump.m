// AimDump: vuelca desde dentro del juego los nombres de clases y los offsets
// de sus campos (IL2CPP), que es lo que no se puede sacar del IPA porque la
// metadata va cifrada. Se ejecuta solo, 15 s después de arrancar CODM, y deja
// el resultado en Documents/aimtouch_offsets.txt del contenedor del juego.
// AimSense lo copia a su registro al abrirse (tiene permiso de lectura).

#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef void *(*DomainGetFn)(void);
typedef void **(*DomainGetAssembliesFn)(void *, size_t *);
typedef void *(*AssemblyGetImageFn)(void *);
typedef size_t (*ImageClassCountFn)(void *);
typedef void *(*ImageGetClassFn)(void *, size_t);
typedef const char *(*ClassNameFn)(void *);
typedef const char *(*ClassNamespaceFn)(void *);
typedef void *(*ClassFieldsFn)(void *, void **);
typedef const char *(*FieldNameFn)(void *);
typedef size_t (*FieldOffsetFn)(void *);

static DomainGetFn fDomainGet;
static DomainGetAssembliesFn fGetAssemblies;
static AssemblyGetImageFn fGetImage;
static ImageClassCountFn fClassCount;
static ImageGetClassFn fGetClass;
static ClassNameFn fClassName;
static ClassNamespaceFn fClassNamespace;
static ClassFieldsFn fClassFields;
static FieldNameFn fFieldName;
static FieldOffsetFn fFieldOffset;

static BOOL ATDLoad(void) {
    static BOOL ok = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen(NULL, RTLD_NOW);
        void *look = h ? h : RTLD_DEFAULT;
        fDomainGet = (DomainGetFn)dlsym(look, "il2cpp_domain_get");
        fGetAssemblies = (DomainGetAssembliesFn)dlsym(look, "il2cpp_domain_get_assemblies");
        fGetImage = (AssemblyGetImageFn)dlsym(look, "il2cpp_assembly_get_image");
        fClassCount = (ImageClassCountFn)dlsym(look, "il2cpp_image_get_class_count");
        fGetClass = (ImageGetClassFn)dlsym(look, "il2cpp_image_get_class");
        fClassName = (ClassNameFn)dlsym(look, "il2cpp_class_get_name");
        fClassNamespace = (ClassNamespaceFn)dlsym(look, "il2cpp_class_get_namespace");
        fClassFields = (ClassFieldsFn)dlsym(look, "il2cpp_class_get_fields");
        fFieldName = (FieldNameFn)dlsym(look, "il2cpp_field_get_name");
        fFieldOffset = (FieldOffsetFn)dlsym(look, "il2cpp_field_get_offset");
        ok = fDomainGet && fGetAssemblies && fGetImage && fClassCount && fGetClass &&
             fClassName && fClassNamespace && fClassFields && fFieldName && fFieldOffset;
    });
    return ok;
}

static BOOL ATDInteresa(const char *name) {
    if (!name) return NO;
    static const char *keys[] = {"Aim", "Recoil", "Sight", "Crosshair", "Target",
                                 "Weapon", "Bullet", "Hit", "Fov", "Camera",
                                 "Player", "Actor", "Avatar", "Enemy", "Spread"};
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        if (strcasestr(name, keys[i])) return YES;
    }
    return NO;
}

static void ATDDump(void) {
    if (!ATDLoad()) {
        [@"sin il2cpp en el binario\n" writeToFile:
            [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/aimtouch_offsets.txt"]
         atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    NSMutableString *out = [NSMutableString string];
    size_t count = 0;
    void **asms = fGetAssemblies(fDomainGet(), &count);
    int clases = 0;
    for (size_t a = 0; a < count && clases < 600; a++) {
        void *img = fGetImage(asms[a]);
        if (!img) continue;
        size_t nc = fClassCount(img);
        for (size_t c = 0; c < nc && clases < 600; c++) {
            void *klass = fGetClass(img, c);
            if (!klass) continue;
            const char *cn = fClassName(klass);
            if (!ATDInteresa(cn)) continue;
            const char *ns = fClassNamespace(klass);
            [out appendFormat:@"%s%s%s\n", (ns && *ns) ? ns : "", (ns && *ns) ? "." : "", cn];
            void *iter = NULL;
            void *f = NULL;
            while ((f = fClassFields(klass, &iter)) != NULL) {
                const char *fn = fFieldName(f);
                if (fn) [out appendFormat:@"  %s  +0x%zx\n", fn, fFieldOffset(f)];
            }
            clases++;
            if (out.length > 2000000) break;
        }
    }
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/aimtouch_offsets.txt"];
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

__attribute__((constructor))
static void AimDumpInit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        ATDDump();
    });
}
