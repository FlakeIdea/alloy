// AlloyFrameGen: the small library Alloy loads into a game's Wine processes (DYLD_INSERT_LIBRARIES) when the game has
// frame generation turned on. It does nothing until the process opens Apple's GPU driver (an AGXMetal* bundle, which
// Metal opens the first time a program asks for a device). Then it loads libAlloyFrameGenCore.dylib from its own
// folder, which wraps Metal's present calls and adds generated frames (AlloyFrameGenCore.m).
//
// Like the Metal guard (helpers/metal-guard), it links no framework and no Objective-C runtime, so the Wine processes
// that never draw (wineserver, services, Steam's helpers) load nothing more than this file. dyld's interposing routes
// dlopen through it; the real dlopen still runs with the caller's address, so @rpath and @loader_path lookups work.
//
// ALLOY_FRAMEGEN=1 turns it on; anything else (or nothing) leaves the game untouched.
//
// It also names Alloy's engine in Apple's Metal HUD: with ALLOY_HUD_LABEL set (Alloy sets it whenever a game has the HUD
// loaded), the core library puts that name at the top left of the HUD (AlloyFG_HUDLabel).
//
// GPL-3.0, part of Alloy (Flake).

#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static _Atomic int state;  // 0: driver not seen yet, 1: loading, 2: done

static void *loadCore(void) {
    Dl_info info;
    if (dladdr((const void *)loadCore, &info) == 0 || info.dli_fname == NULL) {
        fprintf(stderr, "[Alloy] Frame generation: can't find its own folder; off\n");
        return NULL;
    }
    const char *slash = strrchr(info.dli_fname, '/');
    if (slash == NULL) return NULL;
    static const char coreName[] = "libAlloyFrameGenCore.dylib";
    size_t folder = (size_t)(slash - info.dli_fname) + 1;
    char *path = malloc(folder + sizeof(coreName));
    if (path == NULL) return NULL;
    memcpy(path, info.dli_fname, folder);
    memcpy(path + folder, coreName, sizeof(coreName));
    void *core = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (core == NULL) {
        fprintf(stderr, "[Alloy] Frame generation: couldn't load %s (%s); off\n", path, dlerror());
        free(path);
        return NULL;
    }
    free(path);
    return core;
}

static void startCore(const char *driverPath, int frames, const char *label) {
    void *core = loadCore();
    if (core == NULL) return;
    if (label != NULL) {
        void (*hud)(const char *) = (void (*)(const char *))dlsym(core, "AlloyFG_HUDLabel");
        if (hud != NULL) hud(label);
    }
    if (!frames) return;
    void (*install)(const char *) = (void (*)(const char *))dlsym(core, "AlloyFG_Install");
    if (install == NULL) {
        fprintf(stderr, "[Alloy] Frame generation: the core library has no AlloyFG_Install; off\n");
        return;
    }
    install(driverPath);
}

// Called after every dlopen until the driver is seen. Cheap for everything else: a string compare.
static void driverMayHaveLoaded(const char *path) {
    if (path == NULL || atomic_load(&state) == 2) return;
    const char *base = strrchr(path, '/');
    if (base == NULL || strncmp(base + 1, "AGXMetal", 8) != 0) return;
    const char *setting = getenv("ALLOY_FRAMEGEN");
    int frames = setting != NULL && strcmp(setting, "1") == 0;
    const char *label = getenv("ALLOY_HUD_LABEL");
    if (label != NULL && label[0] == 0) label = NULL;
    if (!frames && label == NULL) { atomic_store(&state, 2); return; }
    int expected = 0;
    if (!atomic_compare_exchange_strong(&state, &expected, 1)) return;  // one driver per process
    startCore(path, frames, label);
    atomic_store(&state, 2);
}

extern void *dlopen_from(const char *path, int mode, void *addressInCaller) __attribute__((weak_import));

__attribute__((noinline)) static void *watchedDlopen(const char *path, int mode) {
    void *caller = __builtin_return_address(0);
    // Inside the interposing library, dlopen is the real one.
    void *handle = dlopen_from != NULL ? dlopen_from(path, mode, caller) : dlopen(path, mode);
    if (handle != NULL) driverMayHaveLoaded(path);
    return handle;
}

__attribute__((used)) static const struct { const void *replacement, *replacee; } interposers[]
    __attribute__((section("__DATA,__interpose"))) = {{(const void *)watchedDlopen, (const void *)dlopen}};
