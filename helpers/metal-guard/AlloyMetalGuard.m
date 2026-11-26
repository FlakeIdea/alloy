// AlloyMetalGuard: leaves empty (nil) entries out of the resource lists that games' graphics layers hand to Apple's
// Metal driver, before the driver reads them.
//
// Why: with ray tracing on, Cyberpunk 2077 on D3DMetal (Game Porting Toolkit 3.0, M4, macOS 27.3) crashed at the same
// instruction every time: a read of address 0x48 in -[AGXG16GFamilyComputeContext useResources:count:usage:] + 206.
// On a concurrent compute encoder (the kind D3DMetal uses) that method reads a field 0x48 bytes into every listed
// resource without checking for nil, so one empty slot ends the game; helpers/metal-guard/GuardCheck.m shows it with
// a plain Metal program. A nil entry can't be made resident anyway, so leaving it out changes nothing else.
// With this library, Cyberpunk 2077 with ray tracing ran 10.6 minutes until quit (one entry left out, two minutes in).
//
// How: Alloy loads this library into a game's Wine processes (DYLD_INSERT_LIBRARIES) when the game runs on D3DMetal.
// It runs no code when it loads. dyld's interposing routes dlopen through it instead: when dlopen has loaded Apple's
// GPU driver (an AGXMetal* bundle, which Metal opens the first time a program asks for a device), the runtime has
// registered the driver's classes and nothing has used the driver yet, so the driver's own useResource(s)/useHeap(s)
// methods are wrapped right there, on the same thread, before dlopen returns. Nothing of Apple's is copied or changed
// on disk. The first time it leaves an entry out, and then at 10, 100, 1000…, it writes one line to the game's log.
// ALLOY_METAL_GUARD=0 turns it off.
//
// Built without ARC, and calling the Objective-C runtime through dlsym: a process only reaches the driver once it uses
// Metal, and so Objective-C, so this library doesn't load the runtime into every Wine process.
//
// With any library inserted, Wine's preloader can no longer reserve the DOS area at the bottom of memory
// ("failed to reserve range 0000000000010000-0000000000110000"), even with an empty library: Rosetta and dyld map
// things there first. Only 16-bit and DOS programs use it, and D3DMetal runs 64-bit programs only.
//
// GPL-3.0, part of Alloy (Flake).

#include <objc/NSObjCRuntime.h>
#include <objc/objc.h>
#include <objc/runtime.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*UseList)(id, SEL, const __unsafe_unretained id *, NSUInteger, NSUInteger);
typedef void (*UseListStages)(id, SEL, const __unsafe_unretained id *, NSUInteger, NSUInteger, NSUInteger);
typedef void (*UseHeaps)(id, SEL, const __unsafe_unretained id *, NSUInteger);
typedef void (*UseHeapsStages)(id, SEL, const __unsafe_unretained id *, NSUInteger, NSUInteger);
typedef void (*UseOne)(id, SEL, id, NSUInteger);
typedef void (*UseOneStages)(id, SEL, id, NSUInteger, NSUInteger);

// The runtime's functions, looked up once the driver is there (this library doesn't link libobjc).
static struct {
    const char **(*copyClassNamesForImage)(const char *, unsigned int *);
    Class (*getClass)(const char *);
    Method *(*copyMethodList)(Class, unsigned int *);
    SEL (*methodName)(Method);
    IMP (*methodImplementation)(Method);
    IMP (*setImplementation)(Method, IMP);
    IMP (*implementationWithBlock)(id);
    const char *(*selName)(SEL);
} rt;

static BOOL findRuntime(void) {
#define FIND(field, name) if ((*(void **)&rt.field = dlsym(RTLD_DEFAULT, name)) == NULL) return NO
    FIND(copyClassNamesForImage, "objc_copyClassNamesForImage");
    FIND(getClass, "objc_getClass");
    FIND(copyMethodList, "class_copyMethodList");
    FIND(methodName, "method_getName");
    FIND(methodImplementation, "method_getImplementation");
    FIND(setImplementation, "method_setImplementation");
    FIND(implementationWithBlock, "imp_implementationWithBlock");
    FIND(selName, "sel_getName");
#undef FIND
    return YES;
}

static _Atomic unsigned long long skipped;
static _Atomic unsigned hookedMethods;

static BOOL verbose(void) { return getenv("ALLOY_METAL_GUARD_VERBOSE") != NULL; }

static void noteSkipped(SEL sel, NSUInteger count) {
    unsigned long long before = atomic_fetch_add(&skipped, count);
    unsigned long long after = before + count;
    // A line at 1, 10, 100, 1000… so the log shows it happening without filling up.
    for (unsigned long long mark = 1; mark <= after && mark != 0; mark *= 10) {
        if (before < mark) {
            fprintf(stderr, "[Alloy] Metal guard: left out %llu empty resource entr%s (latest in %s)\n",
                    after, after == 1 ? "y" : "ies", rt.selName(sel));
            break;
        }
    }
}

// Calls `body` with the list minus its nil entries (as `_l`, `_n`). Lists without any, nearly all of them, go straight
// through. A list that was nothing but nil entries isn't passed on at all.
#define WITH_FILTERED(list, count, sel, body)                                                              \
    do {                                                                                                    \
        NSUInteger _nils = 0;                                                                               \
        if ((list) != NULL)                                                                                 \
            for (NSUInteger _i = 0; _i < (count); _i++) if ((list)[_i] == nil) _nils++;                    \
        if (_nils == 0) { const __unsafe_unretained id *_l = (list); NSUInteger _n = (count); body; break; } \
        __unsafe_unretained id _stack[64];                                                                  \
        __unsafe_unretained id *_l = (count) <= 64 ? _stack                                                 \
            : (__unsafe_unretained id *)malloc(sizeof(id) * (count));                                       \
        if (_l == NULL) break;                                                                              \
        NSUInteger _n = 0;                                                                                  \
        for (NSUInteger _i = 0; _i < (count); _i++) if ((list)[_i] != nil) _l[_n++] = (list)[_i];          \
        noteSkipped((sel), _nils);                                                                          \
        if (_n > 0) { body; }                                                                               \
        if (_l != _stack) free((void *)_l);                                                                 \
    } while (0)

enum Kind { none, list, listStages, heaps, heapsStages, one, oneStages };

static enum Kind kindOf(SEL sel) {
    const char *name = rt.selName(sel);
    if (strcmp(name, "useResources:count:usage:") == 0) return list;
    if (strcmp(name, "useResources:count:usage:stages:") == 0) return listStages;
    if (strcmp(name, "useHeaps:count:") == 0) return heaps;
    if (strcmp(name, "useHeaps:count:stages:") == 0) return heapsStages;
    if (strcmp(name, "useResource:usage:") == 0) return one;
    if (strcmp(name, "useResource:usage:stages:") == 0) return oneStages;
    return none;
}

// Each wrapped method gets its own block holding the implementation it replaced, so a driver class that calls its
// superclass's version reaches that one, never itself. imp_implementationWithBlock copies the block.
static void wrap(Method m, enum Kind kind) {
    SEL sel = rt.methodName(m);
    IMP orig = rt.methodImplementation(m);
    id block = nil;
    switch (kind) {
    case list: {
        UseList o = (UseList)orig;
        block = (id)^(id s, const __unsafe_unretained id *r, NSUInteger n, NSUInteger u) {
            WITH_FILTERED(r, n, sel, o(s, sel, _l, _n, u));
        };
        break;
    }
    case listStages: {
        UseListStages o = (UseListStages)orig;
        block = (id)^(id s, const __unsafe_unretained id *r, NSUInteger n, NSUInteger u, NSUInteger st) {
            WITH_FILTERED(r, n, sel, o(s, sel, _l, _n, u, st));
        };
        break;
    }
    case heaps: {
        UseHeaps o = (UseHeaps)orig;
        block = (id)^(id s, const __unsafe_unretained id *h, NSUInteger n) {
            WITH_FILTERED(h, n, sel, o(s, sel, _l, _n));
        };
        break;
    }
    case heapsStages: {
        UseHeapsStages o = (UseHeapsStages)orig;
        block = (id)^(id s, const __unsafe_unretained id *h, NSUInteger n, NSUInteger st) {
            WITH_FILTERED(h, n, sel, o(s, sel, _l, _n, st));
        };
        break;
    }
    case one: {
        UseOne o = (UseOne)orig;
        block = (id)^(id s, id r, NSUInteger u) {
            if (r == nil) { noteSkipped(sel, 1); return; }
            o(s, sel, r, u);
        };
        break;
    }
    case oneStages: {
        UseOneStages o = (UseOneStages)orig;
        block = (id)^(id s, id r, NSUInteger u, NSUInteger st) {
            if (r == nil) { noteSkipped(sel, 1); return; }
            o(s, sel, r, u, st);
        };
        break;
    }
    case none: return;
    }
    rt.setImplementation(m, rt.implementationWithBlock(block));
    atomic_fetch_add(&hookedMethods, 1);
}

// Only methods a class defines itself, so an inherited one is wrapped once, in the class that has it. False while the
// runtime hasn't registered the image's classes yet.
static BOOL wrapDriverImage(const char *path) {
    unsigned int classCount = 0;
    const char **names = rt.copyClassNamesForImage(path, &classCount);
    if (names == NULL || classCount == 0) { free(names); return NO; }
    for (unsigned int c = 0; c < classCount; c++) {
        Class cls = rt.getClass(names[c]);
        if (cls == Nil) continue;
        unsigned int methodCount = 0;
        Method *methods = rt.copyMethodList(cls, &methodCount);
        for (unsigned int i = 0; i < methodCount; i++) {
            enum Kind kind = kindOf(rt.methodName(methods[i]));
            if (kind != none) wrap(methods[i], kind);
        }
        free(methods);
    }
    free(names);
    if (verbose()) fprintf(stderr, "[Alloy] Metal guard: watching %u methods in %s\n", atomic_load(&hookedMethods), path);
    return YES;
}

static _Atomic int state;  // 0: driver not seen yet, 1: wrapping, 2: done

// Called after every dlopen until the driver is wrapped. Cheap for everything else: a string compare.
static void driverMayHaveLoaded(const char *path) {
    if (path == NULL || atomic_load(&state) == 2) return;
    const char *base = strrchr(path, '/');
    if (base == NULL || strncmp(base + 1, "AGXMetal", 8) != 0) return;
    const char *setting = getenv("ALLOY_METAL_GUARD");
    if (setting != NULL && strcmp(setting, "0") == 0) return;
    int expected = 0;
    if (!atomic_compare_exchange_strong(&state, &expected, 1)) return;  // one driver per process
    if (!findRuntime()) {
        fprintf(stderr, "[Alloy] Metal guard: the Objective-C runtime isn't loaded; not active\n");
        atomic_store(&state, 2);
    } else if (wrapDriverImage(path)) {
        atomic_store(&state, 2);
    } else {
        fprintf(stderr, "[Alloy] Metal guard: found no classes in %s yet\n", path);
        atomic_store(&state, 0);  // try again at the next dlopen of the driver
    }
}

// dyld's own entry point behind dlopen. Passing the real caller keeps @rpath and @loader_path paths, which are looked
// up from the calling library, working as before (Wine opens its own libraries that way).
extern void *dlopen_from(const char *path, int mode, void *addressInCaller) __attribute__((weak_import));

__attribute__((noinline)) static void *guardedDlopen(const char *path, int mode) {
    void *caller = __builtin_return_address(0);
    // Inside the interposing library, dlopen is the real one.
    void *handle = dlopen_from != NULL ? dlopen_from(path, mode, caller) : dlopen(path, mode);
    if (handle != NULL) driverMayHaveLoaded(path);
    return handle;
}

__attribute__((used)) static const struct { const void *replacement, *replacee; } interposers[]
    __attribute__((section("__DATA,__interpose"))) = {{(const void *)guardedDlopen, (const void *)dlopen}};
