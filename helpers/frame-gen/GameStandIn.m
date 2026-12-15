// GameStandIn: a stand-in for a game, to check how frame generation paces what reaches the screen. A window whose
// Metal layer, like DXMT's, doesn't wait for the display; a picture moving at a steady speed; a fixed frame rate; and
// GPU work of a chosen length each frame, as a heavy game has. Run with the loader inserted and ALLOY_FRAMEGEN_DEBUG=1
// to get frame generation's measurements of the pictures it shows (judder, order, gaps, drops).
//
//   GameStandIn <fps> <gpu-ms> <seconds> [<width>x<height> of the picture, in pixels; the window stays the same size]
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <mach/mach_time.h>
#include <simd/simd.h>

static NSString *const kSource = @
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"kernel void load(device float *out [[buffer(0)]], constant uint &n [[buffer(1)]], uint id [[thread_position_in_grid]]) {\n"
"  float a = float(id) * 1e-6, b = 1.0001;\n"
"  for (uint i = 0; i < n; i++) { a = fma(a, b, 1e-7); b = fma(b, 0.99999, 1e-6); }\n"
"  if (a == 12345.0) out[id] = a;\n"
"}\n"
"struct V { float4 pos [[position]]; };\n"
"vertex V vs(uint vid [[vertex_id]]) { float2 p = float2((vid << 1) & 2, vid & 2); V o; o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); return o; }\n"
"fragment float4 fs(V in [[stage_in]], constant float &x [[buffer(0)]], constant float2 &size [[buffer(1)]]) {\n"
"  float2 p = in.pos.xy;\n"
"  // A textured background moving left with the camera, and a white bar crossing it.\n"
"  float u = p.x + x * 0.5, v = p.y;\n"
"  float c = 0.25 + 0.15 * sin(u * 0.05) * sin(v * 0.043) + 0.1 * step(0.5, fract(u / 97.0 + floor(v / 61.0) * 0.5));\n"
"  float bar = fmod(x, size.x + 200.0) - 100.0;\n"
"  if (abs(p.x - bar) < 40.0) c = 1.0;\n"
"  return float4(c * 0.8, c * 0.9, c, 1.0);\n"
"}\n";

int main(int argc, char **argv) {
    @autoreleasepool {
        double fps = argc > 1 ? atof(argv[1]) : 40, gpuMs = argc > 2 ? atof(argv[2]) : 10, seconds = argc > 3 ? atof(argv[3]) : 20;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSRect frame = NSMakeRect(80, 80, 1200, 750);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Alloy frame generation: pacing test (closes by itself)";
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        CAMetalLayer *layer = [CAMetalLayer layer];
        layer.device = device;
        layer.pixelFormat = MTLPixelFormatRGB10A2Unorm;
        layer.framebufferOnly = NO;
        layer.displaySyncEnabled = NO;
        CGFloat scale = window.backingScaleFactor;
        layer.contentsScale = scale;
        layer.drawableSize = CGSizeMake(frame.size.width * scale, frame.size.height * scale);
        int pw = 0, ph = 0;
        if (argc > 4 && sscanf(argv[4], "%dx%d", &pw, &ph) == 2 && pw > 0 && ph > 0) layer.drawableSize = CGSizeMake(pw, ph);
        NSView *view = window.contentView;
        view.wantsLayer = YES;
        view.layer = layer;
        // Kept over other windows: pictures of a covered window never reach the screen, and the counts would say
        // dropped.
        window.level = NSFloatingWindowLevel;
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];

        NSError *error = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:kSource options:nil error:&error];
        if (!lib) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 2; }
        id<MTLComputePipelineState> load = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"load"] error:&error];
        MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new];
        rd.vertexFunction = [lib newFunctionWithName:@"vs"];
        rd.fragmentFunction = [lib newFunctionWithName:@"fs"];
        rd.colorAttachments[0].pixelFormat = layer.pixelFormat;
        id<MTLRenderPipelineState> draw = [device newRenderPipelineStateWithDescriptor:rd error:&error];
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> sink = [device newBufferWithLength:4 * 1024 * 1024 options:MTLResourceStorageModePrivate];
        const NSUInteger threads = 1024 * 1024;
        // How many iterations take gpuMs: measured once.
        __block uint32_t iterations = 1000;
        if (gpuMs > 0) {
            for (int round = 0; round < 3; round++) {
                id<MTLCommandBuffer> cb = [queue commandBuffer];
                id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
                [e setComputePipelineState:load];
                [e setBuffer:sink offset:0 atIndex:0];
                [e setBytes:&iterations length:4 atIndex:1];
                [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
                double ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000;
                iterations = (uint32_t)MAX(1.0, iterations * gpuMs / MAX(ms, 0.01));
            }
        }
        printf("stand-in game: %.0f fps, %.1f ms of GPU work a frame, %.0f s, %.0fx%.0f pixels\n", fps, gpuMs, seconds,
               layer.drawableSize.width, layer.drawableSize.height);
        fflush(stdout);
        __block int frames = 0;
        NSThread *game = [[NSThread alloc] initWithBlock:^{
            mach_timebase_info_data_t tb;
            mach_timebase_info(&tb);
            uint64_t period = (uint64_t)(1e9 / fps * tb.denom / tb.numer), next = mach_absolute_time();
            CFTimeInterval start = CACurrentMediaTime();
            const float speed = 900;  // pixels a second
            while (CACurrentMediaTime() - start < seconds) {
                @autoreleasepool {
                    id<CAMetalDrawable> d = [layer nextDrawable];
                    if (d == nil) continue;
                    float x = (float)((CACurrentMediaTime() - start) * speed);
                    simd_float2 size = {(float)layer.drawableSize.width, (float)layer.drawableSize.height};
                    id<MTLCommandBuffer> cb = [queue commandBuffer];
                    if (gpuMs > 0) {
                        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
                        [e setComputePipelineState:load];
                        [e setBuffer:sink offset:0 atIndex:0];
                        [e setBytes:&iterations length:4 atIndex:1];
                        [e dispatchThreads:MTLSizeMake(threads, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                        [e endEncoding];
                    }
                    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
                    pass.colorAttachments[0].texture = d.texture;
                    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
                    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:pass];
                    [r setRenderPipelineState:draw];
                    [r setFragmentBytes:&x length:4 atIndex:0];
                    [r setFragmentBytes:&size length:8 atIndex:1];
                    [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    [r endEncoding];
                    [cb presentDrawable:d];
                    [cb commit];
                    frames++;
                }
                next += period;
                uint64_t now = mach_absolute_time();
                if (next > now) mach_wait_until(next); else next = now;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                printf("stand-in game: %d frames presented\n", frames);
                [NSApp terminate:nil];
            });
        }];
        [game start];
        [NSApp run];
    }
    return 0;
}
