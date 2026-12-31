// Checks for Alloy's frame generation (check.sh builds and runs them).
//
//   FrameGenCheck middle <core.dylib> [px]  Two frames 1/30 s apart: a textured background scrolling 12 px, a white
//                                       square moving 60 px (or px), a red HUD bar that stays still. The generated middle frame must
//                                       have the square halfway and the HUD bar unchanged; it is also compared with
//                                       the true middle frame (PSNR) and with simply repeating a frame.
//   FrameGenCheck files <core.dylib> <a.raw> <truth.raw> <b.raw> <w>x<h> <format> [out.raw]
//                                       Saved game frames: the middle of a and b against the real middle frame (PSNR).
//   FrameGenCheck present               Presents 30 frames a second to an off-screen CAMetalLayer for a few seconds,
//                                       to be run with the loader inserted: frame generation should log that it is on
//                                       and making frames.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <math.h>

static int W = 640, H = 360;

static float noise(int x, int y) {
    unsigned h = (unsigned)(x * 374761393 + y * 668265263);
    h = (h ^ (h >> 13)) * 1274126177u;
    // Smooth-ish texture: 8x8 cells with a little per-pixel grain, kept below 0.6 so the square stands out.
    unsigned c = (unsigned)((x >> 3) * 2654435761u ^ (y >> 3) * 2246822519u);
    c = (c ^ (c >> 15)) * 2246822519u;
    return 0.1f + 0.4f * ((c >> 8) & 255) / 255.0f + 0.08f * ((h >> 8) & 255) / 255.0f;
}

// t in [0, 1] (above 1 for the low-delay prediction): background scrolled bgMove*t px right (FRAMEGEN_BG, default
// 12), square at x = 100 + squareMove*t, a red HUD bar and a thin green centre marker that stay still.
static float squareMove = 60.0f, bgMove = 12.0f;
static BOOL marker(int x, int y) {
    int dx = abs(x - W / 2), dy = abs(y - H / 2);
    return (dx <= 8 && dy <= 1) || (dy <= 8 && dx <= 1);
}
static void drawScene(uint8_t *bgra, float t) {
    float bgShift = bgMove * t, squareX = 100.0f + squareMove * t;
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            float sx = x - bgShift;
            int x0 = (int)floorf(sx);
            float fx = sx - x0;
            float v = noise(x0, y) * (1 - fx) + noise(x0 + 1, y) * fx;
            float r = v, g = v, b = v;
            if (x >= squareX && x < squareX + 40 && y >= 160 && y < 200) r = g = b = 1.0f;
            if (x >= 20 && x < 220 && y >= 20 && y < 44) { r = 1.0f; g = 0.0f; b = 0.0f; }
            if (marker(x, y)) { r = 0.0f; g = 1.0f; b = 0.0f; }
            uint8_t *px = bgra + 4 * (y * W + x);
            px[0] = (uint8_t)lroundf(b * 255); px[1] = (uint8_t)lroundf(g * 255);
            px[2] = (uint8_t)lroundf(r * 255); px[3] = 255;
        }
}

static id<MTLTexture> upload(id<MTLDevice> device, const uint8_t *bgra) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:W height:H mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> t = [device newTextureWithDescriptor:d];
    [t replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:bgra bytesPerRow:4 * W];
    return t;
}

static double psnr(const uint8_t *a, const uint8_t *b) {
    double se = 0;
    for (int i = 0; i < W * H; i++)
        for (int c = 0; c < 3; c++) { double d = (double)a[4 * i + c] - b[4 * i + c]; se += d * d; }
    double mse = se / (W * H * 3);
    return mse == 0 ? 99 : 10 * log10(255.0 * 255.0 / mse);
}

static int middle(const char *corePath, float move) {
    squareMove = move;
    // FRAMEGEN_SIZE=<w>x<h>: a bigger picture, for timing (the square and HUD checks assume 640x360).
    if (getenv("FRAMEGEN_SIZE")) sscanf(getenv("FRAMEGEN_SIZE"), "%dx%d", &W, &H);
    if (getenv("FRAMEGEN_BG")) bgMove = (float)atof(getenv("FRAMEGEN_BG"));
    // FRAMEGEN_CHECK_PHASE (read by the core too): where between the frames, or past the second (low delay).
    float phase = getenv("FRAMEGEN_CHECK_PHASE") ? (float)atof(getenv("FRAMEGEN_CHECK_PHASE")) : 0.5f;
    double expectX = 100 + move * phase + 19.5;
    void *core = dlopen(corePath, RTLD_NOW);
    if (core == NULL) { fprintf(stderr, "can't load %s: %s\n", corePath, dlerror()); return 2; }
    BOOL (*makeMiddle)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>) =
        (BOOL (*)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>))dlsym(core, "AlloyFG_MiddleForTest");
    if (makeMiddle == NULL) { fprintf(stderr, "no AlloyFG_MiddleForTest\n"); return 2; }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    NSMutableData *a = [NSMutableData dataWithLength:4 * W * H], *b = [NSMutableData dataWithLength:4 * W * H],
                  *truth = [NSMutableData dataWithLength:4 * W * H], *got = [NSMutableData dataWithLength:4 * W * H];
    drawScene(a.mutableBytes, 0);
    drawScene(b.mutableBytes, 1);
    drawScene(truth.mutableBytes, phase);
    id<MTLTexture> prev = upload(device, a.bytes), cur = upload(device, b.bytes);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:W height:H mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> out = [device newTextureWithDescriptor:d];
    // Twice: the second run is timed without the shader compile.
    if (!makeMiddle(queue, prev, cur, out)) return 1;
    if (getenv("FRAMEGEN_PROFILE")) {
        void (*profile)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>) =
            (void (*)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>))dlsym(core, "AlloyFG_ProfileForTest");
        if (profile) profile(queue, prev, cur, out);
    }
    double *gpuMs = (double *)dlsym(core, "AlloyFG_LastTestGPUMilliseconds");
    double ms = 0;
    for (int i = 0; i < 10; i++) {
        if (!makeMiddle(queue, prev, cur, out)) return 1;
        ms += (gpuMs ? *gpuMs : 0) / 10;
    }
    [out getBytes:got.mutableBytes bytesPerRow:4 * W fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];

    const uint8_t *g = got.bytes;
    double sx = 0, sy = 0, n = 0;
    int hudBad = 0, markerBad = 0, markerGhost = 0, markerSize = 0;
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            const uint8_t *px = g + 4 * (y * W + x);
            if (marker(x, y)) { markerSize++; if (px[1] < 230 || px[2] > 25 || px[0] > 25) markerBad++; continue; }
            // A copy of the marker (or a smear of it) anywhere else: green clearly above red and blue.
            if (px[1] > px[2] + 40 && px[1] > px[0] + 40) markerGhost++;
            BOOL hud = x >= 20 && x < 220 && y >= 20 && y < 44;
            if (hud) { if (px[2] < 250 || px[1] > 5 || px[0] > 5) hudBad++; continue; }
            if (px[0] > 235 && px[1] > 235 && px[2] > 235) { sx += x; sy += y; n++; }
        }
    double cx = n ? sx / n : -1, cy = n ? sy / n : -1;
    double pMid = psnr(g, truth.bytes), pRepeat = psnr(b.bytes, truth.bytes);
    printf("phase %.2f, background moving %.0f px, square moving %.0f px: centre (%.1f, %.1f), expected (%.1f, 179.5); %0.f px of it; HUD pixels changed: %d of 4800\n",
           phase, bgMove, move, cx, cy, expectX, n, hudBad);
    printf("centre marker: %d of %d pixels changed, %d marker-coloured pixels elsewhere (ghosts)\n", markerBad, markerSize, markerGhost);
    printf("PSNR against the true middle frame: generated %.1f dB, repeating the frame %.1f dB; %.2f ms on the GPU (both pyramids, motion, middle frame)\n", pMid,
           pRepeat, ms);
    if (getenv("FRAMEGEN_CHECK_DUMP")) {
        NSString *dir = [NSString stringWithUTF8String:getenv("FRAMEGEN_CHECK_DUMP")];
        [got writeToFile:[dir stringByAppendingPathComponent:@"middle.bgra"] atomically:YES];
        [truth writeToFile:[dir stringByAppendingPathComponent:@"truth.bgra"] atomically:YES];
    }
    BOOL ok = fabs(cx - expectX) <= 4 && fabs(cy - 179.5) <= 4 && n > 1200 && hudBad == 0 && markerBad == 0 && markerGhost == 0 && pMid > pRepeat + 3;
    printf("%s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}

// Saved game frames (ALLOY_FRAMEGEN_SEQUENCE): the middle of frames 0 and 2 of a row of three, against frame 1.
static void decodeRGB(const uint8_t *raw, int format, size_t i, float *rgb) {
    uint32_t x = ((const uint32_t *)raw)[i];
    if (format == 90) { rgb[0] = (x & 1023) / 1023.f; rgb[1] = ((x >> 10) & 1023) / 1023.f; rgb[2] = ((x >> 20) & 1023) / 1023.f; }
    else if (format == 94) { rgb[2] = (x & 1023) / 1023.f; rgb[1] = ((x >> 10) & 1023) / 1023.f; rgb[0] = ((x >> 20) & 1023) / 1023.f; }
    else { rgb[2] = raw[4 * i] / 255.f; rgb[1] = raw[4 * i + 1] / 255.f; rgb[0] = raw[4 * i + 2] / 255.f; }
}
static double psnrRaw(const uint8_t *a, const uint8_t *b, int format, size_t n, BOOL blendWithB, const uint8_t *c) {
    double se = 0;
    for (size_t i = 0; i < n; i++) {
        float x[3], y[3], z[3];
        decodeRGB(a, format, i, x); decodeRGB(b, format, i, y);
        if (blendWithB) { decodeRGB(c, format, i, z); for (int k = 0; k < 3; k++) x[k] = 0.5f * (x[k] + z[k]); }
        for (int k = 0; k < 3; k++) { double d = x[k] - y[k]; se += d * d; }
    }
    double mse = se / (n * 3);
    return mse == 0 ? 99 : 10 * log10(1.0 / mse);
}
// The same on pictures reduced 8 times (8x8 averages): motion blur matters less, torn pieces and double images still do.
static double psnrSmall(const uint8_t *a, const uint8_t *b, int format, int w, int h, int mode, const uint8_t *c) {
    double se = 0; long cnt = 0;
    for (int by = 0; by + 8 <= h; by += 8)
        for (int bx = 0; bx + 8 <= w; bx += 8) {
            double x[3] = {0}, y[3] = {0};
            for (int j = 0; j < 8; j++)
                for (int i = 0; i < 8; i++) {
                    size_t k = (size_t)(by + j) * w + bx + i;
                    float p[3], q[3], r[3];
                    decodeRGB(a, format, k, p); decodeRGB(b, format, k, q);
                    if (mode) { decodeRGB(c, format, k, r); for (int z = 0; z < 3; z++) p[z] = 0.5f * (p[z] + r[z]); }
                    for (int z = 0; z < 3; z++) { x[z] += p[z] / 64; y[z] += q[z] / 64; }
                }
            for (int z = 0; z < 3; z++) { double d = x[z] - y[z]; se += d * d; }
            cnt += 3;
        }
    return 10 * log10(1.0 / (se / cnt));
}

static int files(const char *corePath, const char *pa, const char *pt, const char *pb, int w, int h, int format, const char *outPath) {
    void *core = dlopen(corePath, RTLD_NOW);
    if (core == NULL) { fprintf(stderr, "can't load %s: %s\n", corePath, dlerror()); return 2; }
    BOOL (*makeMiddle)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>) =
        (BOOL (*)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>))dlsym(core, "AlloyFG_MiddleForTest");
    double *gpuMs = (double *)dlsym(core, "AlloyFG_LastTestGPUMilliseconds");
    NSData *a = [NSData dataWithContentsOfFile:@(pa)], *t = [NSData dataWithContentsOfFile:@(pt)], *b = [NSData dataWithContentsOfFile:@(pb)];
    size_t n = (size_t)w * h;
    if (makeMiddle == NULL || a.length != n * 4 || b.length != n * 4 || t.length != n * 4) { fprintf(stderr, "bad input\n"); return 2; }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:(MTLPixelFormat)format width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> prev = [device newTextureWithDescriptor:d], cur = [device newTextureWithDescriptor:d], out = [device newTextureWithDescriptor:d];
    [prev replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:a.bytes bytesPerRow:4 * w];
    [cur replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:b.bytes bytesPerRow:4 * w];
    if (!makeMiddle(queue, prev, cur, out)) return 1;
    if (getenv("FRAMEGEN_PROFILE")) {
        void (*profile)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>) =
            (void (*)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>))dlsym(core, "AlloyFG_ProfileForTest");
        if (profile) profile(queue, prev, cur, out);
    }
    double fastest = 1e9;  // the fastest of eight: other work on the GPU only ever adds time
    for (int i = 0; i < 8; i++) {
        if (!makeMiddle(queue, prev, cur, out)) return 1;
        if (gpuMs && *gpuMs < fastest) fastest = *gpuMs;
    }
    NSMutableData *got = [NSMutableData dataWithLength:n * 4];
    [out getBytes:got.mutableBytes bytesPerRow:4 * w fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    if (outPath) [got writeToFile:@(outPath) atomically:YES];
    printf("PSNR to the real middle frame: made %.2f dB | repeat %.2f | blend %.2f || 1/8 size: made %.2f | repeat %.2f | blend %.2f | %.2f ms GPU\n",
           psnrRaw(got.bytes, t.bytes, format, n, NO, NULL), psnrRaw(b.bytes, t.bytes, format, n, NO, NULL),
           psnrRaw(a.bytes, t.bytes, format, n, YES, b.bytes), psnrSmall(got.bytes, t.bytes, format, w, h, 0, NULL),
           psnrSmall(b.bytes, t.bytes, format, w, h, 0, NULL), psnrSmall(a.bytes, t.bytes, format, w, h, 1, b.bytes), fastest);
    return 0;
}

static int presentLoop(void) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = device;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.drawableSize = CGSizeMake(W, H);
    layer.frame = CGRectMake(0, 0, W, H);
    __block int presented = 0;
    for (int i = 0; i < 120; i++) {
        @autoreleasepool {
            id<CAMetalDrawable> drawable = [layer nextDrawable];
            if (drawable == nil) { fprintf(stderr, "no drawable\n"); return 1; }
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionClear;
            pass.colorAttachments[0].clearColor = MTLClearColorMake((i % 30) / 30.0, 0.3, 0.6, 1);
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            [[cb renderCommandEncoderWithDescriptor:pass] endEncoding];
            [cb presentDrawable:drawable];
            [cb addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)done; presented++; }];
            [cb commit];
            // The main thread's queue keeps running, as in a game (frame generation adds its layer there).
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0 / 30]];
        }
    }
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    printf("game frames committed and completed: %d of 120\n", presented);
    return presented == 120 ? 0 : 1;
}

static uint16_t floatToHalf(float f) {
    uint32_t u;
    memcpy(&u, &f, 4);
    uint32_t sign = (u >> 16) & 0x8000u;
    int exp = (int)((u >> 23) & 0xffu) - 127 + 15;
    uint32_t mant = u & 0x7fffffu;
    if (exp <= 0) return (uint16_t)sign;
    if (exp >= 31) return (uint16_t)(sign | 0x7c00u);
    return (uint16_t)(sign | ((uint32_t)exp << 10) | (mant >> 13));
}

static float halfToFloat(uint16_t h) {
    uint32_t sign = ((uint32_t)h & 0x8000u) << 16;
    uint32_t exp = (h >> 10) & 0x1fu;
    uint32_t mant = h & 0x3ffu;
    uint32_t u = (exp == 0) ? sign : (sign | ((exp + 112u) << 23) | (mant << 13));
    float f;
    memcpy(&f, &u, 4);
    return f;
}

static BOOL diagLine(int x, int y) {
    int dx = abs(x - W / 2), dy = abs(y - H / 2);
    return dx + dy == 10;
}

// Verify HUD pinning under BGRA8Unorm_sRGB (1-LSB jitter on white) and RGBA16Float HDR (1% jitter on bright UI),
// including 1-px diagonal strokes (8-connected neighbors) and moving dark shadows (no over-pinning).
static int hudCheck(const char *corePath) {
    void *core = dlopen(corePath, RTLD_NOW);
    if (core == NULL) { fprintf(stderr, "can't load %s: %s\n", corePath, dlerror()); return 2; }
    BOOL (*makeMiddle)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>) =
        (BOOL (*)(id<MTLCommandQueue>, id<MTLTexture>, id<MTLTexture>, id<MTLTexture>))dlsym(core, "AlloyFG_MiddleForTest");
    if (makeMiddle == NULL) { fprintf(stderr, "no AlloyFG_MiddleForTest\n"); return 2; }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    int failures = 0;

    // 1. BGRA8Unorm_sRGB with 1-LSB white HUD jitter (255 vs 254), 1-px green diagonal (255 vs 254),
    //    and a moving dark shadow block (sRGB 8..28) that must NOT be falsely pinned.
    {
        NSMutableData *a = [NSMutableData dataWithLength:4 * W * H], *b = [NSMutableData dataWithLength:4 * W * H],
                      *truth = [NSMutableData dataWithLength:4 * W * H], *got = [NSMutableData dataWithLength:4 * W * H];
        for (int f = 0; f < 3; f++) {
            float t = f == 0 ? 0.0f : (f == 1 ? 1.0f : 0.5f);
            uint8_t *buf = f == 0 ? a.mutableBytes : (f == 1 ? b.mutableBytes : truth.mutableBytes);
            float shift = 24.0f * t;
            uint8_t hi = f == 1 ? 254 : 255;
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++) {
                    float sx = x - shift;
                    int x0 = (int)floorf(sx);
                    float fx = sx - x0;
                    float v = noise(x0, y) * (1 - fx) + noise(x0 + 1, y) * fx;
                    // Moving dark shadow strip (sRGB ~10..28, linear 0.003..0.012) to verify no dark over-pinning.
                    if (y >= 240 && y < 300) v = 0.04f + 0.08f * v;
                    uint8_t c = (uint8_t)lroundf(v * 255);
                    uint8_t *px = buf + 4 * (y * W + x);
                    px[0] = c; px[1] = c; px[2] = c; px[3] = 255;
                    if (x >= 20 && x < 220 && y >= 20 && y < 44) { px[0] = hi; px[1] = hi; px[2] = hi; }
                    if (diagLine(x, y)) { px[0] = 0; px[1] = hi; px[2] = 0; }
                }
        }
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                                                                     width:W height:H mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModeShared;
        id<MTLTexture> prev = [device newTextureWithDescriptor:d], cur = [device newTextureWithDescriptor:d],
                       out = [device newTextureWithDescriptor:d];
        [prev replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:a.bytes bytesPerRow:4 * W];
        [cur replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:b.bytes bytesPerRow:4 * W];
        if (!makeMiddle(queue, prev, cur, out)) return 1;
        [out getBytes:got.mutableBytes bytesPerRow:4 * W fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
        const uint8_t *g = got.bytes;
        int hudBad = 0, diagBad = 0, diagGhost = 0, diagCount = 0;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                const uint8_t *px = g + 4 * (y * W + x);
                if (diagLine(x, y)) {
                    diagCount++;
                    if (px[1] < 245 || px[0] > 15 || px[2] > 15) diagBad++;
                    continue;
                }
                if (px[1] > px[2] + 40 && px[1] > px[0] + 40) diagGhost++;
                if (x >= 20 && x < 220 && y >= 20 && y < 44) {
                    if (px[0] < 250 || px[1] < 250 || px[2] < 250) hudBad++;
                }
            }
        double pMid = psnr(g, truth.bytes), pRepeat = psnr(b.bytes, truth.bytes);
        printf("sRGB 1-LSB jitter: white HUD changed %d of 4800, 1-px diagonal changed %d of %d, ghosts %d, PSNR %.1f dB (repeat %.1f dB)\n",
               hudBad, diagBad, diagCount, diagGhost, pMid, pRepeat);
        if (hudBad != 0 || diagBad != 0 || diagGhost != 0 || pMid < pRepeat + 5.0) failures++;
    }

    // 2. RGBA16Float HDR with 1% UI jitter (3.0 vs 3.03) and 1-px diagonal HDR line (4.0 vs 4.04).
    {
        NSMutableData *a = [NSMutableData dataWithLength:8 * W * H], *b = [NSMutableData dataWithLength:8 * W * H],
                      *got = [NSMutableData dataWithLength:8 * W * H];
        for (int f = 0; f < 2; f++) {
            uint16_t *buf = f == 0 ? a.mutableBytes : b.mutableBytes;
            float shift = 24.0f * f;
            float jitter = f == 0 ? 1.0f : 1.01f;
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++) {
                    float sx = x - shift;
                    int x0 = (int)floorf(sx);
                    float fx = sx - x0;
                    float v = 0.4f + 2.4f * (noise(x0, y) * (1 - fx) + noise(x0 + 1, y) * fx);
                    float r = v, g = v, bl = v;
                    if (x >= 20 && x < 220 && y >= 20 && y < 44) { r = 3.0f * jitter; g = 3.0f * jitter; bl = 3.0f * jitter; }
                    if (diagLine(x, y)) { r = 0.0f; g = 4.0f * jitter; bl = 0.0f; }
                    uint16_t *px = buf + 4 * (y * W + x);
                    px[0] = floatToHalf(r); px[1] = floatToHalf(g); px[2] = floatToHalf(bl); px[3] = floatToHalf(1.0f);
                }
        }
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                                                     width:W height:H mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModeShared;
        id<MTLTexture> prev = [device newTextureWithDescriptor:d], cur = [device newTextureWithDescriptor:d],
                       out = [device newTextureWithDescriptor:d];
        [prev replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:a.bytes bytesPerRow:8 * W];
        [cur replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:b.bytes bytesPerRow:8 * W];
        if (!makeMiddle(queue, prev, cur, out)) return 1;
        [out getBytes:got.mutableBytes bytesPerRow:8 * W fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
        const uint16_t *g = got.bytes;
        int hudBad = 0, diagBad = 0, diagGhost = 0, diagCount = 0;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                const uint16_t *px = g + 4 * (y * W + x);
                float r = halfToFloat(px[0]), gr = halfToFloat(px[1]), bl = halfToFloat(px[2]);
                if (diagLine(x, y)) {
                    diagCount++;
                    if (gr < 3.8f || r > 0.2f || bl > 0.2f) diagBad++;
                    continue;
                }
                if (gr > r + 0.5f && gr > bl + 0.5f) diagGhost++;
                if (x >= 20 && x < 220 && y >= 20 && y < 44) {
                    if (r < 2.9f || gr < 2.9f || bl < 2.9f) hudBad++;
                }
            }
        printf("HDR RGBA16Float 1%% jitter: white HUD changed %d of 4800, 1-px diagonal changed %d of %d, ghosts %d\n",
               hudBad, diagBad, diagCount, diagGhost);
        if (hudBad != 0 || diagBad != 0 || diagGhost != 0) failures++;
    }

    printf("%s\n", failures == 0 ? "PASS" : "FAIL");
    return failures == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc >= 3 && strcmp(argv[1], "middle") == 0) {
            if (argc >= 5) sscanf(argv[4], "%dx%d", &W, &H);
            return middle(argv[2], argc >= 4 ? (float)atof(argv[3]) : 60.0f);
        }
        if (argc >= 2 && strcmp(argv[1], "present") == 0) return presentLoop();
        if (argc >= 8 && strcmp(argv[1], "files") == 0) {
            int w = 0, h = 0;
            sscanf(argv[6], "%dx%d", &w, &h);
            return files(argv[2], argv[3], argv[4], argv[5], w, h, atoi(argv[7]), argc >= 9 ? argv[8] : NULL);
        }
        if (argc >= 3 && strcmp(argv[1], "hud") == 0) return hudCheck(argv[2]);
        if (argc >= 3 && strcmp(argv[1], "governor") == 0) {
            void *core = dlopen(argv[2], RTLD_NOW);
            int (*governor)(void) = core ? (int (*)(void))dlsym(core, "AlloyFG_GovernorForTest") : NULL;
            if (governor == NULL) { fprintf(stderr, "no AlloyFG_GovernorForTest in %s\n", argv[2]); return 2; }
            return governor() == 0 ? 0 : 1;
        }
        fprintf(stderr, "usage: FrameGenCheck middle <core.dylib> | present | governor <core.dylib>\n");
        return 2;
    }
}
