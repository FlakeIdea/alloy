// Test for AlloyMetalGuard: hands Apple's Metal driver resource lists with an empty (nil) entry, the way the crash in
// Cyberpunk 2077 with ray tracing on D3DMetal looked. Run without the guard to see whether the driver itself crashes,
// and with it (DYLD_INSERT_LIBRARIES) to check that the lists still reach the driver without the empty entry.
//   GuardCheck compute|serial|render|heaps|single|all

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

// The driver only walks the list itself (and reads each entry) on a concurrent encoder, the kind D3DMetal uses:
// -[AGXG16GFamilyComputeContext useResources:count:usage:] checks `dispatchType == MTLDispatchTypeConcurrent`.
static void compute(id<MTLDevice> device, id<MTLCommandQueue> queue, id<MTLBuffer> a, id<MTLBuffer> b, MTLDispatchType type) {
    (void)device;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:type];
    __unsafe_unretained id<MTLResource> list[3] = {a, nil, b};
    [enc useResources:list count:3 usage:MTLResourceUsageRead];
    __unsafe_unretained id<MTLResource> onlyNil[1] = {nil};
    [enc useResources:onlyNil count:1 usage:MTLResourceUsageRead];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    printf("compute (%s): done, command buffer status %ld\n", type == MTLDispatchTypeConcurrent ? "concurrent" : "serial", (long)cb.status);
}

static void render(id<MTLDevice> device, id<MTLCommandQueue> queue, id<MTLBuffer> a, id<MTLBuffer> b) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> target = [device newTextureWithDescriptor:td];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    __unsafe_unretained id<MTLResource> list[3] = {a, nil, b};
    [enc useResources:list count:3 usage:MTLResourceUsageRead stages:MTLRenderStageFragment];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    printf("render: done, command buffer status %ld\n", (long)cb.status);
}

static void heaps(id<MTLDevice> device, id<MTLCommandQueue> queue) {
    MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
    hd.size = 1 << 20;
    hd.storageMode = MTLStorageModePrivate;
    id<MTLHeap> heap = [device newHeapWithDescriptor:hd];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    __unsafe_unretained id<MTLHeap> list[2] = {nil, heap};
    [enc useHeaps:list count:2];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    printf("heaps: done, command buffer status %ld\n", (long)cb.status);
}

static void single(id<MTLCommandQueue> queue) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    [enc useResource:(id<MTLResource>)nil usage:MTLResourceUsageRead];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    printf("single: done, command buffer status %ld\n", (long)cb.status);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        const char *what = argc > 1 ? argv[1] : "all";
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (device == nil) { fprintf(stderr, "no Metal device\n"); return 2; }
        printf("device: %s, %s\n", device.name.UTF8String,
#if defined(__x86_64__)
               "x86_64 (Rosetta)"
#else
               "arm64"
#endif
        );
        id<MTLCommandQueue> queue = [device newCommandQueue];
        id<MTLBuffer> a = [device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b = [device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        BOOL all = strcmp(what, "all") == 0;
        if (all || strcmp(what, "serial") == 0) compute(device, queue, a, b, MTLDispatchTypeSerial);
        if (all || strcmp(what, "compute") == 0) compute(device, queue, a, b, MTLDispatchTypeConcurrent);
        if (all || strcmp(what, "render") == 0) render(device, queue, a, b);
        if (all || strcmp(what, "heaps") == 0) heaps(device, queue);
        if (all || strcmp(what, "single") == 0) single(queue);
        printf("all done\n");
    }
    return 0;
}
