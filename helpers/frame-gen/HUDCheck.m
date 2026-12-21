// HUDCheck: a game-like window for checking how frame generation hands Apple's Metal HUD between layers (hud.sh).
// It runs at 120 fps (no frames made) or 30 fps (frame generation's layer comes up), posts the HUD's own toggle
// notification as Alloy's shortcut does, and prints "SHOT <name>" when the window should be captured.
//   HUDCheck hud     the full schedule (HUD loaded hidden, shown and hidden by the toggle around two layer cycles)
//   HUDCheck hidden  one layer cycle with the HUD loaded hidden, then the toggle
//   HUDCheck nohud   one layer cycle, no toggles (the game has no HUD)
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#include <notify.h>
#include <mach/mach_time.h>

static _Atomic double fps = 120;
static CAMetalLayer *layer;

static void state(const char *shot) {
    id hud = nil;
    Class c = objc_getClass("MTLHUDService");
    if (c && [c respondsToSelector:@selector(instance)]) hud = ((id (*)(id, SEL))objc_msgSend)(c, @selector(instance));
    int enabled = hud && [hud respondsToSelector:sel_registerName("enabled")] ? ((BOOL (*)(id, SEL))objc_msgSend)(hud, sel_registerName("enabled")) : -1;
    BOOL fg = NO;
    for (CALayer *s in layer.sublayers) if ([s.name isEqualToString:@"Alloy frame generation"]) fg = YES;
    NSString *mode = layer.developerHUDProperties[@"mode"] ?: @"-";
    printf("SHOT %s hudService.enabled=%d gameMode=%s fgLayer=%d\n", shot, enabled, mode.UTF8String, fg);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        BOOL withHUD = !(argc > 1 && strcmp(argv[1], "nohud") == 0), hidden = argc > 1 && strcmp(argv[1], "hidden") == 0;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSRect frame = NSMakeRect(40, 40, 960, 600);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        layer = [CAMetalLayer layer];
        layer.device = device;
        layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = NO;
        layer.displaySyncEnabled = NO;
        CGFloat scale = window.backingScaleFactor;
        layer.contentsScale = scale;
        layer.drawableSize = CGSizeMake(frame.size.width * scale, frame.size.height * scale);
        NSView *view = window.contentView;
        view.wantsLayer = YES;
        view.layer = layer;
        window.level = NSFloatingWindowLevel;
        [window orderFrontRegardless];
        printf("WINDOW %ld\n", (long)window.windowNumber);
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSThread *game = [[NSThread alloc] initWithBlock:^{
            mach_timebase_info_data_t tb;
            mach_timebase_info(&tb);
            uint64_t next = mach_absolute_time();
            for (;;) {
                @autoreleasepool {
                    id<CAMetalDrawable> d = [layer nextDrawable];
                    if (d == nil) continue;
                    id<MTLCommandBuffer> cb = [queue commandBuffer];
                    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
                    pass.colorAttachments[0].texture = d.texture;
                    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
                    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1);
                    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
                    [[cb renderCommandEncoderWithDescriptor:pass] endEncoding];
                    [cb presentDrawable:d];
                    [cb commit];
                }
                next += (uint64_t)(1e9 / fps * tb.denom / tb.numer);
                uint64_t now = mach_absolute_time();
                if (next > now) mach_wait_until(next); else next = now;
            }
        }];
        [game start];
        // (seconds from start, action): f<fps>, t = toggle, s<name> = shot, q = quit
        NSArray *plan = hidden ? @[
            @[@3, @"sA-loaded-hidden"], @[@3.2, @"f30"], @[@9, @"sB-fg-layer-up-hidden"], @[@9.2, @"f120"],
            @[@16, @"sC-after-fg-layer-hidden"], @[@16.2, @"t"], @[@18, @"sD-shown-by-toggle"], @[@18.2, @"t"], @[@19, @"q"]]
          : withHUD ? @[
            @[@3, @"sA-loaded-hidden"], @[@4, @"t"], @[@6, @"sB-shown"], @[@6.2, @"f30"], @[@12, @"sC-fg-layer-up"],
            @[@12.2, @"f120"], @[@19, @"sD-after-fg-layer"], @[@19.2, @"t"], @[@21, @"sE-hidden-by-toggle"], @[@21.2, @"t"],
            @[@23, @"sF-shown-by-toggle"], @[@23.2, @"t"], @[@23.4, @"f30"], @[@29, @"sG-fg-layer-up-hidden"], @[@29.2, @"f120"],
            @[@36, @"sH-after-fg-layer-hidden"], @[@36.2, @"t"], @[@38, @"sI-shown-by-toggle-after"], @[@38.2, @"t"], @[@39, @"q"]]
          : @[@[@3, @"sA-no-hud"], @[@3.2, @"f30"], @[@9, @"sB-fg-layer-up"], @[@9.2, @"f120"], @[@16, @"sC-after-fg-layer"], @[@17, @"q"]];
        for (NSArray *step in plan) {
            NSString *a = step[1];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([step[0] doubleValue] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if ([a hasPrefix:@"f"]) fps = [[a substringFromIndex:1] doubleValue];
                else if ([a isEqualToString:@"t"]) notify_post("com.apple.metal.hud.notify.ToggleEnabled");
                else if ([a hasPrefix:@"s"]) state([a substringFromIndex:1].UTF8String);
                else if ([a isEqualToString:@"q"]) { printf("DONE\n"); exit(0); }
            });
        }
        [NSApp run];
    }
    return 0;
}
