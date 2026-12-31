// AlloyFrameGenCore: Alloy's frame generation. Between every two frames a game shows, it makes one more: the picture
// halfway between them, from motion it measures itself. Loaded by AlloyFrameGen.m when a game with frame generation
// on opens Apple's GPU driver.
//
// Where: at the end of every frame, every Direct3D-to-Metal layer (DXMT, D3DMetal) and MoltenVK hand the finished
// picture to the screen with -[MTLCommandBuffer presentDrawable:] (or its afterMinimumDuration:/atTime: forms). Those
// are wrapped, in whichever classes define them. Games on Metal 4 queues (Mullion's Direct3D 12) instead signal the
// drawable on their queue and call the drawable's own present: both are wrapped too, and our work waits for an event
// signalled on the game's queue just before the drawable. So this works the same for every graphics path and needs
// nothing from the game: no motion vectors, no depth, no camera.
//
// How, each frame:
//   1. The game's command buffer signals an event of ours as its last step, and a command buffer on our own queue
//      waits for it, so our work runs after the game has drawn the frame, never in the game's queue, and its GPU time
//      can be measured on its own.
//   2. A luminance pyramid of the frame: 1/2 of its size (1/4 for pictures over 2560 pixels wide, such as a Retina
//      display's: motion needs no more detail), then halved again down to about 40 pixels wide (four or five levels).
//   3. Motion from the previous frame to this one, by block matching from the coarsest level down. Each 8x8 block is
//      judged over a 16x16 window around it (every other pixel), by 64 GPU threads at once: wide enough to tell
//      repeating texture (siding, fences, leaves) apart. Candidates: no motion, the coarser level's motion of the block
//      and its eight neighbours, and the previous frame's motion here (a game's camera moves much the same from one
//      frame to the next); then a search around the best (a full one, seven steps each way, at the coarsest level: a
//      fast camera sweep at 30 fps moves things 300 pixels). A small cost on straying from the predicted motion keeps
//      the field in one piece where the picture can't tell. A 3x3 median then removes lone wrong vectors.
//   4. For each pixel of the finest level, which motion the made frame follows there: the motion read here, read again
//      where it points back to, before the median (the thin edge of a flat moving object), or none (a still HUD over a
//      moving world). Each is judged by how well the previous frame a step back matches this frame a step on, over a
//      3x3 window spread four pixels apart; where a window runs off the picture that part counts as neither match nor
//      mismatch. A HUD thinner than a block (a crosshair, a centre marker) still gets the world's motion, so each
//      pixel is also checked on its own, once per frame: the same in both frames where it is, not the same along the
//      motion around it (looked for up to four steps out where three of its neighbours are unchanged too, and with
//      the motion a block away when the HUD held its own block still), with at least two of its four neighbours
//      unchanged. "Unchanged" is near exact: a moving texture often looks unchanged at single pixels by chance
//      (loosely judged, 1-19% of real game frames were marked). Such a pixel is never moved, and no read that
//      touches one carries it elsewhere (that side is left out, or this pixel is shown as it is). A byte per 16x16
//      tile says whether any is near, so most reads skip the lookup.
//   5. The made frame is drawn with a render pass (so sRGB and other formats come out right): each pixel follows the motions of the four finest-level pixels around it, weighted by
//      nearness, so edges between motions are smooth instead of blocky. Where one side lies off the picture, the other
//      side alone; where nothing matched, this frame's side alone.
//   6. Made frames are shown through a Metal layer of our own, laid over the game's and the same size, which waits for
//      the display (no tearing) and whose drawables nobody else takes: a game keeps all of its own layer's drawables
//      busy, so a made frame waiting for one of those came too late. The game's own frame still goes to its own
//      layer at once, as the game asked (underneath, unseen, so the game's pacing and drawables are as before), with
//      display sync turned on for it while frame generation is enabled: off (as DXMT has it), pictures tore. On a
//      thread of ours, the work above is encoded with the made frame drawn into a texture of ours and the game's
//      frame copied into another. Each picture is shown at a set time (see encodeFrame): just before it, a drawable of
//      our layer is taken and the picture copied into it on a queue of ours, then presented by a thread of ours.
//      Taking drawables early held all three for the whole delay, and the made frames waited for them, came late and
//      were left out (more so the bigger the picture). Two ways: smoothest (the default), the made frame between two
//      game frames, every picture a set delay after its content; low delay (ALLOY_FRAMEGEN_LOW_DELAY=1), each game
//      frame shown as soon as it is drawn and the made frame predicted past it along its motion. Our layer is added
//      the first time frames are to be made; until then, and for games fast enough without made frames, nothing
//      changes but display sync.
//   7. The frame is copied as the next frame's "previous".
//
// It only adds frames when the screen can show every picture for a whole refresh: when the game runs at about half the
// display's refresh rate or less (31 fps or less on 60 Hz, 63 or less on 120 Hz). Faster, a made frame and the game's
// would land in the same refresh and one of them would be dropped. Above that it changes nothing but the copy in step 7. And it stops
// for a while whenever it makes things worse: the game slower, the made frames not reaching the screen, or a GPU error
// (see "Never making a game worse").
// The shaders are Metal source compiled when the game starts (this Mac's Xcode may have no Metal compiler).
//
// Settings (environment): ALLOY_FRAMEGEN_FORCE=1 adds frames at any frame rate and never pauses (testing);
// ALLOY_FRAMEGEN_REFRESH=<Hz> overrides the display's refresh rate; ALLOY_FRAMEGEN_STATS_SECONDS=<s> sets how often
// the frame rates are logged (10); ALLOY_FRAMEGEN_TRIPLE=2 holds a game at a third of the display's rate to make
// two frames per game frame where one does not fit (see "Three for one"; 1 always does, for testing; off otherwise). For development only, never set by Alloy: ALLOY_FRAMEGEN_DEBUG=1 logs timings and
// marks made frames with a green square in the bottom-left corner (=stats: the timings only); ALLOY_FRAMEGEN_DUMP=<folder> writes one set of frames there
// (the 90th made frame, or ALLOY_FRAMEGEN_DUMP_AT=<n>).
//
// GPL-3.0, part of Alloy (Flake). The method and code are Alloy's own.

#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdatomic.h>
#include <os/lock.h>
#include <notify.h>
#include <math.h>

#ifdef ALLOY_FG_DEBUG
#import <ImageIO/ImageIO.h>
#import <CoreServices/CoreServices.h>
#endif

#define FG_LOG(...) fprintf(stderr, "[Alloy] Frame generation: " __VA_ARGS__)

static const int kLevels = 5;     // luminance pyramid: 1/2 to 1/4 of the frame, then up to four halvings
static const int kBlock = 8;      // block size for matching, in pixels of each level
static const int kBwdFinest = 1;  // the finest level of backward motion
// The finest pyramid level is the frame over 2, 3 or 4: the smallest of those that brings it to this width or under.
// (It was the frame over 2 up to 2560 wide. Recorded game frames at 1800x1169 score the same over 3, 33.65 dB against
// 33.69, and the search, which was half the cost of a made frame there, takes a third of the time. Over 5, a 3024 wide
// frame lost half a dB.)
static const NSUInteger kMotionWidest = 800;
static const NSUInteger kMotionMostScale = 4;

static NSString *const kShaderSource = @
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);\n"
"constexpr sampler near(coord::normalized, address::clamp_to_edge, filter::nearest);\n"
"inline float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }\n"
"\n"
"kernel void fg_luma(texture2d<float, access::sample> src [[texture(0)]],\n"
"                    texture2d<half, access::write> dst [[texture(1)]],\n"
"                    uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;\n"
"  float2 inv = 1.0 / float2(dst.get_width(), dst.get_height());\n"
"  float2 uv = (float2(gid) + 0.5) * inv, d = 0.25 * inv;\n"
"  // Four filtered reads a quarter of a pixel from the centre: the average of the 2x2 or 4x4 pixels it covers.\n"
"  float l = luma(src.sample(lin, uv + float2(-d.x, -d.y)).rgb) + luma(src.sample(lin, uv + float2(d.x, -d.y)).rgb)\n"
"          + luma(src.sample(lin, uv + float2(-d.x, d.y)).rgb) + luma(src.sample(lin, uv + float2(d.x, d.y)).rgb);\n"
"  dst.write(half4(half(saturate(0.25 * l))), gid);\n"
"}\n"
"\n"
"kernel void fg_down(texture2d<half, access::sample> src [[texture(0)]],\n"
"                    texture2d<half, access::write> dst [[texture(1)]],\n"
"                    uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;\n"
"  float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());\n"
"  dst.write(src.sample(lin, uv), gid);\n"
"}\n"
"\n"
"inline float med3(float a, float b, float c) { return max(min(a, b), min(max(a, b), c)); }\n"
"inline float med9(thread float *v) {\n"
"  // Median of nine by the min/max network of three medians of three.\n"
"  float a = med3(v[0], v[1], v[2]), b = med3(v[3], v[4], v[5]), c = med3(v[6], v[7], v[8]);\n"
"  float lo = max(max(min(v[0], min(v[1], v[2])), min(v[3], min(v[4], v[5]))), min(v[6], min(v[7], v[8])));\n"
"  float hi = min(min(max(v[0], max(v[1], v[2])), max(v[3], max(v[4], v[5]))), max(v[6], max(v[7], v[8])));\n"
"  return clamp(med3(a, b, c), lo, hi);\n"
"}\n"
"\n"
"struct SearchParams { int radius; int hasCoarse; float lambda; int subpixel; int stride; int propagate; int temporal; int level; float exact; int fewer; };\n"
"\n"
"// One threadgroup of 8x8 threads per 8x8 block of `a`: the offset v for which a(x) best matches b(x + v). Each\n"
"// thread reads one pixel of a window around the block (16x16 every other pixel, or the block itself): larger\n"
"// windows tell repeating texture (siding, fences, leaves) apart. Candidates are scored eight at a time, a thread\n"
"// adding its pixel's difference for all eight, one exchange through threadgroup memory giving the costs. A cost on\n"
"// straying from the predicted motion (the coarser level's, or the neighbours' median) keeps the field in one piece\n"
"// where the picture can't tell; predicting zero, as before, tore whole areas apart in camera turns.\n"
"// Candidates: no motion, the coarser level's motion of this block and its 8 neighbours (or, when `propagate`, this\n"
"// level's own), the previous frame's motion here (`temporal`), then a search around the best.\n"
"kernel void fg_search(texture2d<half, access::sample> a [[texture(0)]],\n"
"                      texture2d<half, access::sample> b [[texture(1)]],\n"
"                      texture2d<half, access::read> coarse [[texture(2)]],\n"
"                      texture2d<half, access::write> field [[texture(3)]],\n"
"                      texture2d<half, access::read> last [[texture(4)]],\n"
"                      constant SearchParams &p [[buffer(0)]],\n"
"                      uint2 block [[threadgroup_position_in_grid]],\n"
"                      uint2 lt [[thread_position_in_threadgroup]],\n"
"                      uint simd [[simdgroup_index_in_threadgroup]],\n"
"                      uint lane [[thread_index_in_simdgroup]],\n"
"                      uint simds [[simdgroups_per_threadgroup]]) {\n"
"  threadgroup float partial[8][8];\n"
"  int2 sizeA = int2(a.get_width(), a.get_height());\n"
"  float2 invA = 1.0 / float2(sizeA);\n"
"  float2 invB = 1.0 / float2(b.get_width(), b.get_height());\n"
"  int2 q = int2(block) * 8 + 4 - 4 * p.stride + int2(lt) * p.stride;\n"
"  float2 qc = float2(q) + 0.5;\n"
"  float va = float(a.sample(lin, qc * invA).r);\n"
"  float2 best = float2(0.0);\n"
"  float bestCost = INFINITY;\n"
"  float2 pred = float2(0.0);\n"
"  float2 cands[11];\n"
"  int nc = 0;\n"
"  cands[nc++] = float2(0.0);\n"
"  if (p.hasCoarse || p.propagate) {\n"
"    int2 cs = int2(coarse.get_width(), coarse.get_height());\n"
"    int2 c = p.propagate ? int2(block) : int2(block) / 2;\n"
"    float s = p.propagate ? 1.0 : 2.0;\n"
"    float xs[9], ys[9];\n"
"    int k = 0;\n"
"    for (int dy = -1; dy <= 1; dy++)\n"
"      for (int dx = -1; dx <= 1; dx++, k++) {\n"
"        float2 v = round(float2(coarse.read(uint2(clamp(c + int2(dx, dy), int2(0), cs - 1))).xy) * s * 2.0) * 0.5;\n"
"        xs[k] = v.x; ys[k] = v.y;\n"
"        // (p.fewer: not the four diagonal neighbours, whose motion is nearly always one of the others': eight\n"
"        // motions at most, scored in one go instead of two. Recorded game frames score the same or better.)\n"
"        if (!p.fewer || dx == 0 || dy == 0) cands[nc++] = v;\n"
"      }\n"
"    pred = p.propagate ? float2(med9(xs), med9(ys)) : float2(xs[4], ys[4]);\n"
"  }\n"
"  if (p.temporal) {\n"
"    int2 ls = int2(last.get_width(), last.get_height());\n"
"    int sc = 1 << p.level;\n"
"    int2 lb = clamp(int2(block) * sc + sc / 2, int2(0), ls - 1);\n"
"    cands[nc++] = round(float2(last.read(uint2(lb)).xy) / float(sc) * 2.0) * 0.5;\n"
"  }\n"
"  float2 batch[8];\n"
"  int n = 0;\n"
"  auto flush = [&]() {\n"
"    for (int i = 0; i < 8; i++) {\n"
"      float d = i < n ? abs(va - float(b.sample(lin, (qc + batch[i]) * invB).r)) : 0.0;\n"
"      float s = simd_sum(d);\n"
"      if (lane == 0) partial[simd][i] = s;\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (int i = 0; i < n; i++) {\n"
"      float total = 0.0;\n"
"      for (uint g = 0; g < simds; g++) total += partial[g][i];\n"
"      float2 dv = abs(batch[i] - pred);\n"
"      total += p.lambda * (dv.x + dv.y);\n"
"      if (total < bestCost) { bestCost = total; best = batch[i]; }\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    n = 0;\n"
"  };\n"
"  auto add = [&](float2 v) { batch[n++] = v; if (n == 8) flush(); };\n"
"  for (int i = 0; i < nc; i++) add(cands[i]);\n"
"  if (n > 0) flush();\n"
"  // Nothing to find where a motion on offer already matches all but exactly (a still picture, a menu, a HUD).\n"
"  bool found = bestCost < p.exact * 64.0;\n"
"  float2 center = best;\n"
"  for (int dy = -p.radius; dy <= p.radius && !found; dy++)\n"
"    for (int dx = -p.radius; dx <= p.radius; dx++)\n"
"      if (dx != 0 || dy != 0) add(center + float2(dx, dy));\n"
"  if (n > 0) flush();\n"
"  if (p.subpixel && !found) {\n"
"    // Half a pixel each way: all eight around the best (1), or the four along the axes (2), which is within\n"
"    // 0.01 dB of the eight on recorded game frames.\n"
"    center = best;\n"
"    for (int dy = -1; dy <= 1; dy++)\n"
"      for (int dx = -1; dx <= 1; dx++)\n"
"        if ((dx != 0 || dy != 0) && (p.subpixel == 1 || dx == 0 || dy == 0)) add(center + 0.5 * float2(dx, dy));\n"
"    if (n > 0) flush();\n"
"  }\n"
"  if (lt.x == 0 && lt.y == 0) field.write(half4(half2(best), half(bestCost / 64.0), 0.0h), block);\n"
"}\n"
"\n"
"kernel void fg_median(texture2d<half, access::read> src [[texture(0)]],\n"
"                      texture2d<half, access::write> dst [[texture(1)]],\n"
"                      uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;\n"
"  int2 size = int2(src.get_width(), src.get_height());\n"
"  float xs[9], ys[9];\n"
"  int k = 0;\n"
"  for (int dy = -1; dy <= 1; dy++)\n"
"    for (int dx = -1; dx <= 1; dx++, k++) {\n"
"      half4 v = src.read(uint2(clamp(int2(gid) + int2(dx, dy), int2(0), size - 1)));\n"
"      xs[k] = float(v.x); ys[k] = float(v.y);\n"
"    }\n"
"  dst.write(half4(half(med9(xs)), half(med9(ys)), 0.0h, 0.0h), gid);\n"
"}\n"
"\n"
"struct ChooseParams { float2 fieldUV; float2 bwdUV; float bwdScale; float zeroWeight; float step; int useBwd; float margin; float same; };\n"
"struct SynthParams { float vectorScale; float errLimit; float agree; float phase; float2 fieldUV; float spread; int pinSteps; };\n"
"\n"
"inline float windowError(texture2d<half, access::sample> prev, texture2d<half, access::sample> cur,\n"
"                         float2 pix, float2 m, float2 inv, float step) {\n"
"  // A window of pixels around it: steadier than a few pixels where texture repeats (leaves, grass, siding).\n"
"  // 3x3, `step` pixels apart (the step carries the window size).\n"
"  float e = 0.0;\n"
"  for (int dy = -1; dy <= 1; dy++)\n"
"    for (int dx = -1; dx <= 1; dx++) {\n"
"      float2 o = float2(dx, dy) * step;\n"
"      float w = (dx == 0 && dy == 0) ? 2.0 : 1.0;\n"
"      float2 ua = (pix + o - 0.5 * m) * inv, ub = (pix + o + 0.5 * m) * inv;\n"
"      // Off the picture on either side (something entering or leaving it): neither a match nor a mismatch.\n"
"      bool off = any(ua < 0.0) || any(ua > 1.0) || any(ub < 0.0) || any(ub > 1.0);\n"
"      e += w * (off ? 0.06 : abs(float(prev.sample(lin, ua).r) - float(cur.sample(lin, ub).r)));\n"
"    }\n"
"  return e / 10.0;\n"
"}\n"
"\n"
"inline float crossError(texture2d<half, access::sample> prev, texture2d<half, access::sample> cur,\n"
"                        float2 pix, float2 m, float2 inv) {\n"
"  // The pixel itself counts most; its neighbours a pixel away settle ties in flat areas.\n"
"  float2 offs[5] = { float2(0, 0), float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };\n"
"  float w[5] = { 0.6, 0.1, 0.1, 0.1, 0.1 };\n"
"  float e = 0.0;\n"
"  for (int i = 0; i < 5; i++) {\n"
"    float a = float(prev.sample(lin, (pix + offs[i] - 0.5 * m) * inv).r);\n"
"    float b = float(cur.sample(lin, (pix + offs[i] + 0.5 * m) * inv).r);\n"
"    e += w[i] * abs(a - b);\n"
"  }\n"
"  return e;\n"
"}\n"
"\n"
"// One thread per pixel of the half-size luminance: which motion each part of the middle frame follows.\n"
"kernel void fg_choose(texture2d<half, access::sample> prev [[texture(0)]],\n"
"                      texture2d<half, access::sample> cur [[texture(1)]],\n"
"                      texture2d<half, access::sample> fwd [[texture(2)]],\n"
"                      texture2d<half, access::sample> bwd [[texture(3)]],\n"
"                      texture2d<half, access::write> choice [[texture(4)]],\n"
"                      texture2d<half, access::sample> fwdRaw [[texture(5)]],\n"
"                      texture2d<half, access::sample> bwdRaw [[texture(6)]],\n"
"                      constant ChooseParams &p [[buffer(0)]],\n"
"                      uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= choice.get_width() || gid.y >= choice.get_height()) return;\n"
"  float2 inv = 1.0 / float2(choice.get_width(), choice.get_height());\n"
"  float2 pix = float2(gid) + 0.5;\n"
"  float2 fuv = pix * p.fieldUV;\n"
"  // Where the pixel came from: motion read here, and again at the place it points back to (in the previous frame\n"
"  // for forward motion, in this frame for backward), which is the motion of the thing that moved here.\n"
"  float2 f0 = float2(fwd.sample(lin, fuv).xy);\n"
"  float2 f1 = float2(fwd.sample(near, fuv - 0.5 * f0 * p.fieldUV).xy);\n"
"  // And the motion before smoothing: the smoothing that steadies large areas wipes out the thin line of blocks at\n"
"  // the edge of a flat object, which are the only ones that see it move.\n"
"  float2 f2 = float2(fwdRaw.sample(near, fuv).xy);\n"
"  float2 b0 = 0.0, b1 = 0.0, b2 = 0.0;\n"
"  if (p.useBwd) {\n"
"    float2 buv = pix * p.bwdUV;\n"
"    b0 = -float2(bwd.sample(lin, buv).xy) * p.bwdScale;\n"
"    b1 = -float2(bwd.sample(near, buv + 0.5 * b0 * p.bwdUV).xy) * p.bwdScale;\n"
"    b2 = -float2(bwdRaw.sample(near, buv).xy) * p.bwdScale;\n"
"  }\n"
"  float2 cand[6] = { f0, b0, f1, b1, f2, b2 };\n"
"  // The smooth motion here first: where the picture can't tell (a flat wall, a dark corner) every place then\n"
"  // follows the same field as its neighbours, and the drawing reads once instead of four times. (No motion used to\n"
"  // win those ties: flat areas came out as a patchwork of moving and still, harmless to look at but drawn four\n"
"  // times.) No motion and the others must be clearly better: a still HUD stays sharp over a moving world.\n"
"  float2 m = f0;\n"
"  float bestErr = p.step > 0.0 ? windowError(prev, cur, pix, f0, inv, p.step) : crossError(prev, cur, pix, f0, inv);\n"
"  float ez = p.zeroWeight * (p.step > 0.0 ? windowError(prev, cur, pix, float2(0.0), inv, p.step) : crossError(prev, cur, pix, float2(0.0), inv)) + p.margin;\n"
"  if (ez < bestErr) { bestErr = ez; m = float2(0.0); }\n"
"  for (int i = 1; i < 6; i++) {\n"
"    if (!p.useBwd && (i & 1)) continue;\n"
"    // Much the same as the smooth motion (most of a picture): nothing to gain.\n"
"    if (all(abs(cand[i] - f0) < p.same)) continue;\n"
"    float e = (p.step > 0.0 ? windowError(prev, cur, pix, cand[i], inv, p.step) : crossError(prev, cur, pix, cand[i], inv)) + p.margin;\n"
"    if (e < bestErr) { bestErr = e; m = cand[i]; }\n"
"  }\n"
"  // (w: the smooth motion was kept. Between such neighbours the drawing follows the field as it turns.)\n"
"  choice.write(half4(half2(m), half(bestErr), all(m == f0) ? 1.0h : 0.0h), gid);\n"
"}\n"
"\n"
"// Neighbours share what they found: each place also tries the motion chosen two and five steps away, judged over\n"
"// a window, so a good motion spreads across a surface and lone wrong ones go.\n"
"kernel void fg_refine(texture2d<half, access::sample> prev [[texture(0)]],\n"
"                      texture2d<half, access::sample> cur [[texture(1)]],\n"
"                      texture2d<half, access::read> src [[texture(2)]],\n"
"                      texture2d<half, access::write> dst [[texture(3)]],\n"
"                      constant ChooseParams &cp [[buffer(0)]],\n"
"                      uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;\n"
"  int2 size = int2(dst.get_width(), dst.get_height());\n"
"  float2 inv = 1.0 / float2(size);\n"
"  float2 pix = float2(gid) + 0.5;\n"
"  float2 own = float2(src.read(gid).xy);\n"
"  float2 best = float2(0.0);\n"
"  float bestErr = cp.zeroWeight * windowError(prev, cur, pix, float2(0.0), inv, cp.step);\n"
"  float e = windowError(prev, cur, pix, own, inv, cp.step) + 0.001;\n"
"  if (e < bestErr) { bestErr = e; best = own; }\n"
"  int2 offs[8] = { int2(2, 0), int2(-2, 0), int2(0, 2), int2(0, -2), int2(5, 5), int2(-5, -5), int2(5, -5), int2(-5, 5) };\n"
"  for (int i = 0; i < 8; i++) {\n"
"    float2 m = float2(src.read(uint2(clamp(int2(gid) + offs[i], int2(0), size - 1))).xy);\n"
"    if (all(m == own)) continue;\n"
"    float c = windowError(prev, cur, pix, m, inv, cp.step) + 0.002;\n"
"    if (c < bestErr) { bestErr = c; best = m; }\n"
"  }\n"
"  dst.write(half4(half2(best), half(bestErr), 0.0h), gid);\n"
"}\n"
"\n"
"// Once per pixel, before the made frame is drawn: which pixels are pinned to the screen (a HUD, a crosshair): the\n"
"// same in both frames where they are, but not the same along the motion around them. Motion is measured per block,\n"
"// so a thin marker gets the motion of the world behind it; this is checked per pixel, against the smooth motion\n"
"// field here and a block away each way (where the HUD held its own block still, the world moving around it), with\n"
"// at least two of the four neighbours also unchanged, so one pixel matching by chance in a moving texture does not\n"
"// count. Cheapest tests first: most of a moving picture changes, and most of a still one has no motion around it.\n"
"// (Testing every motion the drawing tries, for every read, cost several times more.)\n"
"kernel void fg_pin(texture2d<float, access::sample> prev [[texture(0)]],\n"
"                   texture2d<float, access::sample> cur [[texture(1)]],\n"
"                   texture2d<half, access::sample> fwd [[texture(2)]],\n"
"                   texture2d<half, access::write> pin [[texture(3)]],\n"
"                   constant SynthParams &p [[buffer(0)]],\n"
"                   device uchar *tiles [[buffer(1)]],\n"
"                   uint2 gid [[thread_position_in_grid]]) {\n"
"  if (gid.x >= pin.get_width() || gid.y >= pin.get_height()) return;\n"
"  float2 inv = 1.0 / float2(prev.get_width(), prev.get_height());\n"
"  float2 pix = float2(gid) + 0.5;\n"
"  float3 a = prev.sample(near, pix * inv).rgb, b = cur.sample(near, pix * inv).rgb;\n"
"  float d0 = dot(abs(a - b), float3(1.0));\n"
"  bool hit = false;\n"
"  if (d0 <= 0.01) {\n"
"    float2 uv = pix / p.vectorScale * p.fieldUV;\n"
"    float2 blk = float2(1.0 / float(fwd.get_width()), 1.0 / float(fwd.get_height()));\n"
"    const float2 fo[5] = { float2(0, 0), float2(2, 0), float2(-2, 0), float2(0, 2), float2(0, -2) };\n"
"    float2 ms[5];\n"
"    int n = 0;\n"
"    for (int i = 0; i < 5; i++) {\n"
"      float2 m = float2(fwd.sample(lin, uv + fo[i] * blk).xy) * p.vectorScale;\n"
"      if (any(abs(m) >= 0.5)) ms[n++] = m;\n"
"    }\n"
"    if (n > 0) {\n"
"      int same = 0;\n"
"      const float2 o[4] = { float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };\n"
"      for (int i = 0; i < 4; i++)\n"
"        same += dot(abs(prev.sample(near, (pix + o[i]) * inv).rgb - cur.sample(near, (pix + o[i]) * inv).rgb), float3(1.0)) <= 0.01 ? 1 : 0;\n"
"      for (int i = 0; i < n && same >= 2 && !hit; i++) {\n"
"        // Looked for along the motion a second step out: a thin bar lying along a slow motion still matches itself\n"
"        // one step away. (Not further: four steps out, the plain panes of a sunlit window were pinned all over, for\n"
"        // the bars found that far along, and the bars passing over them were wiped out.)\n"
"        float2 step = ms[i] * max(1.0, 3.0 / length(ms[i]));\n"
"        float dm = 0.0;\n"
"        for (int k = 1; k <= (same >= 3 ? p.pinSteps : 1) && dm < 0.1; k++)\n"
"          dm = max(dm, max(dot(abs(prev.sample(lin, (pix - float(k) * step) * inv).rgb - b), float3(1.0)),\n"
"                           dot(abs(a - cur.sample(lin, (pix + float(k) * step) * inv).rgb), float3(1.0))));\n"
"        hit = dm >= 0.1 && d0 <= 0.5 * dm;\n"
"      }\n"
"    }\n"
"  }\n"
"  pin.write(half4(hit ? 1.0h : 0.0h), gid);\n"
"  // And per 16x16 tile (cleared to 0 before), whether any pixel in it or on its border is pinned: most of a picture\n"
"  // has none near, and the drawing then skips the per-pixel lookups.\n"
"  if (hit) {\n"
"    int2 tw = int2((pin.get_width() + 15) / 16, (pin.get_height() + 15) / 16);\n"
"    for (int dy = -1; dy <= 1; dy++)\n"
"      for (int dx = -1; dx <= 1; dx++) {\n"
"        int2 t = (int2(gid) + int2(dx, dy)) / 16;\n"
"        if (all(int2(gid) + int2(dx, dy) >= 0) && all(t < tw)) tiles[t.y * tw.x + t.x] = 1;\n"
"      }\n"
"  }\n"
"}\n"
"\n"
"// Whether a read at pos (filtered between four pixels) takes in a pinned pixel: a read half on a HUD's edge carries\n"
"// half of it.\n"
"static bool pinTile(const device uchar *tiles, texture2d<half, access::sample> pin, float2 pos) {\n"
"  int2 t = clamp(int2(pos) / 16, int2(0), int2((pin.get_width() + 15) / 16 - 1, (pin.get_height() + 15) / 16 - 1));\n"
"  return tiles[t.y * ((pin.get_width() + 15) / 16) + t.x] != 0;\n"
"}\n"
"static bool pinnedNear(texture2d<half, access::sample> pin, const device uchar *tiles, float2 pos, float2 inv) {\n"
"  return pinTile(tiles, pin, pos) && any(pin.gather(near, pos * inv) > 0.5h);\n"
"}\n"
"\n"
"struct VOut { float4 pos [[position]]; float2 uv; };\n"
"vertex VOut fg_vertex(uint vid [[vertex_id]]) {\n"
"  float2 p = float2((vid << 1) & 2, vid & 2);\n"
"  VOut o; o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = p; return o;\n"
"}\n"
"// Drawn straight into the picture that goes to the screen (a render pass, so sRGB and other formats come out right).\n"
"fragment float4 fg_synth(VOut in [[stage_in]],\n"
"                         texture2d<float, access::sample> prev [[texture(0)]],\n"
"                         texture2d<float, access::sample> cur [[texture(1)]],\n"
"                         texture2d<half, access::read> choice [[texture(2)]],\n"
"                         texture2d<half, access::sample> fwd [[texture(3)]],\n"
"                         texture2d<half, access::sample> pin [[texture(4)]],\n"
"                         constant SynthParams &p [[buffer(0)]],\n"
"                         const device uchar *tiles [[buffer(1)]]) {\n"
"  float2 inv = 1.0 / float2(prev.get_width(), prev.get_height());\n"
"  float2 pix = in.pos.xy;\n"
"  // Past the game's frame (low delay: phase above 1): this frame moved on along its motion, the frame after it\n"
"  // predicted. Something standing still here (a HUD) stays. Everything else follows a smooth motion field: the\n"
"  // forward motion of blocks, read with filtering between them and blurred over three blocks each way, so the\n"
"  // picture shifts and turns as a whole instead of breaking into blocks (per-pixel motion, followed this far past\n"
"  // the frame, tore it apart). What is here at phase 1 + t was at x - (1 + t) v in the previous frame (the field is\n"
"  // indexed there), found by following the field back a few times; this frame is read at x - t v.\n"
"  if (p.phase > 1.0) {\n"
"    float t = p.phase - 1.0;\n"
"    int2 csz = int2(choice.get_width(), choice.get_height());\n"
"    half4 here = choice.read(uint2(clamp(int2(pix / p.vectorScale), int2(0), csz - 1)));\n"
"    float4 c0 = cur.sample(lin, pix * inv);\n"
"    if (all(here.xy == 0.0h) && dot(abs(prev.sample(lin, pix * inv).rgb - c0.rgb), float3(1.0)) < 0.06) return c0;\n"
"    float2 blk = float2(1.0 / float(fwd.get_width()), 1.0 / float(fwd.get_height()));\n"
"    float2 v = 0.0;\n"
"    for (int k = 0; k < 4; k++) {\n"
"      float2 uv = (pix - (1.0 + t) * v) / p.vectorScale * p.fieldUV;\n"
"      float2 sum = 0.0;\n"
"      for (int dy = -1; dy <= 1; dy++)\n"
"        for (int dx = -1; dx <= 1; dx++)\n"
"          sum += float2(fwd.sample(lin, uv + float2(dx, dy) * blk).xy) * float((2 - abs(dx)) * (2 - abs(dy)));\n"
"      v = sum / 16.0 * p.vectorScale;\n"
"    }\n"
"    // A HUD pixel stays where it is. Where the motion would carry one here: this pixel as it is, if it did not\n"
"    // change (inside a plain HUD bar, whose motion can't be told), else what was behind it a frame earlier, unless\n"
"    // that is the HUD again.\n"
"    if ((pinTile(tiles, pin, pix) && pin.read(uint2(pix)).x > 0.5h)) return c0;\n"
"    // Coming in from beyond the picture's edge: nothing to show yet; this frame's own pixel, not the edge stretched.\n"
"    float2 src = (pix - t * v) * inv;\n"
"    if (any(src < 0.0) || any(src > 1.0)) return c0;\n"
"    if (pinnedNear(pin, tiles, pix - t * v, inv)) {\n"
"      float2 behind = (pix - (1.0 + t) * v) * inv;\n"
"      bool unchanged = dot(abs(prev.sample(lin, pix * inv).rgb - c0.rgb), float3(1.0)) < 0.04;\n"
"      bool off = any(behind < 0.0) || any(behind > 1.0);\n"
"      return (unchanged || off || pinnedNear(pin, tiles, pix - (1.0 + t) * v, inv)) ? c0 : prev.sample(lin, behind);\n"
"    }\n"
"    return cur.sample(lin, src);\n"
"  }\n"
"  // The four motions around this pixel (a motion is measured per 4x4 or 2x2 block of pixels), each weighted by\n"
"  // how near it is and how well the two frames agree along it here, at full size: edges between motions follow\n"
"  // the picture instead of the blocks, and no block's motion is cut off at its border.\n"
"  int2 csize = int2(choice.get_width(), choice.get_height());\n"
"  float2 cp = pix / p.vectorScale - 0.5;\n"
"  int2 c0 = int2(floor(cp));\n"
"  float2 fr = cp - float2(c0);\n"
"  float3 sum = 0.0; float wsum = 0.0, alpha = 1.0;\n"
"  bool pinnedHere = pinTile(tiles, pin, pix) && pin.read(uint2(pix)).x > 0.5h;\n"
"  half4 q0 = choice.read(uint2(clamp(c0, int2(0), csize - 1))), q1 = choice.read(uint2(clamp(c0 + int2(1, 0), int2(0), csize - 1)));\n"
"  half4 q2 = choice.read(uint2(clamp(c0 + int2(0, 1), int2(0), csize - 1))), q3 = choice.read(uint2(clamp(c0 + int2(1, 1), int2(0), csize - 1)));\n"
"  // Most of a picture moves as one, or nearly: a camera turn or a walk forward gives every place a slightly\n"
"  // different motion. Where the four are within p.spread pixels of each other, or all four kept the smooth motion\n"
"  // field (however fast it turns from one to the next, as on the slope between two blocks that move differently),\n"
"  // the motion between the four is followed, once: what the four pictures blended come to, sharper, at a quarter of\n"
"  // the reads. Drawn four times wherever they differed at all, real game frames cost more than twice as much.\n"
"  float2 lo = float2(min(min(q0.xy, q1.xy), min(q2.xy, q3.xy))), hi = float2(max(max(q0.xy, q1.xy), max(q2.xy, q3.xy)));\n"
"  bool together = all((hi - lo) * p.vectorScale <= p.spread) || min(min(q0.w, q1.w), min(q2.w, q3.w)) > 0.5h;\n"
"  float4 between = mix(mix(float4(q0), float4(q1), fr.x), mix(float4(q2), float4(q3), fr.x), fr.y);\n"
"  int count = together ? 1 : 4;\n"
"  for (int i = 0; i < count; i++) {\n"
"    int2 o = int2(i & 1, i >> 1);\n"
"    float near = (o.x ? fr.x : 1.0 - fr.x) * (o.y ? fr.y : 1.0 - fr.y) + 0.001;\n"
"    float4 ch = together ? between : float4(i == 0 ? q0 : i == 1 ? q1 : i == 2 ? q2 : q3);\n"
"    float2 m = ch.xy * p.vectorScale;\n"
"    float2 ua = (pix - p.phase * m) * inv, ub = (pix + (1.0 - p.phase) * m) * inv;\n"
"    float4 a = prev.sample(lin, ua, level(0));\n"
"    float4 b = cur.sample(lin, ub, level(0));\n"
"    alpha = b.a;\n"
"    // A HUD pixel read along the motion would be carried off it: that side is left out. Both, and the two reads\n"
"    // differ: this pixel as it is. (Not when they agree: then it is one thing in both frames. A sunlit window's\n"
"    // panes look pinned next to its moving bars, and the bars left a grey copy of themselves.)\n"
"    bool aPin = pinnedNear(pin, tiles, pix - p.phase * m, inv), bPin = pinnedNear(pin, tiles, pix + (1.0 - p.phase) * m, inv);\n"
"    bool inPlace = pinnedHere && any(m != 0.0);\n"
"    if (aPin && bPin) inPlace = inPlace || dot(abs(a.rgb - b.rgb), float3(1.0)) >= p.agree;\n"
"    else if (aPin) a = b;\n"
"    else if (bPin) b = a;\n"
"    float3 c = mix(a.rgb, b.rgb, p.phase);\n"
"    // Where one side lies off the picture (entering or leaving it), the other side alone.\n"
"    bool aOff = any(ua < 0.0) || any(ua > 1.0), bOff = any(ub < 0.0) || any(ub > 1.0);\n"
"    if (aOff != bOff) c = aOff ? b.rgb : a.rgb;\n"
"    // A pinned pixel stays put. (Any pixel the same in both frames where it is, and less alike along the motion,\n"
"    // used to stay put as well: that wiped out thin things moving across a plain background, which is the same in\n"
"    // both frames where the thing is halfway. One real frame in twelve lost 5 dB to it.)\n"
"    if (inPlace) c = mix(prev.sample(lin, pix * inv, level(0)).rgb, cur.sample(lin, pix * inv, level(0)).rgb, p.phase);\n"
"    // Nothing matches along it (something appearing or a cut): this frame's side alone.\n"
"    else if (ch.z > p.errLimit && aOff == bOff) c = b.rgb;\n"
"    sum += near * c; wsum += near;\n"
"  }\n"
"  return float4(sum / max(wsum, 1e-6), alpha);\n"
"}\n"
"\n"
"fragment float4 fg_copy(VOut in [[stage_in]], texture2d<float, access::sample> src [[texture(0)]]) {\n"
"  return src.sample(lin, in.uv);\n"
"}\n";

typedef struct { int32_t radius; int32_t hasCoarse; float lambda; int32_t subpixel; int32_t stride; int32_t propagate; int32_t temporal; int32_t level; float exact; int32_t fewer; } SearchParams;
typedef struct { float fieldUV[2]; float bwdUV[2]; float bwdScale; float zeroWeight; float step; int32_t useBwd; float margin; float same; } ChooseParams;
typedef struct { float vectorScale; float errLimit; float agree; float phase; float fieldUV[2]; float spread; int32_t pinSteps; } SynthParams;

// MARK: - Shared GPU state

@interface FGPipelines : NSObject
@property(nonatomic) id<MTLDevice> device;
@property(nonatomic) id<MTLCommandQueue> queue;  // ours, for our work on each frame
@property(nonatomic) id<MTLCommandQueue> showQueue;  // ours, for showing frames: never behind a frame still waiting for the game
@property(nonatomic) id<MTLComputePipelineState> luma, down, search, median, choose, refine, pin;
@property(nonatomic) id<MTLFunction> vertexFn, blitFn, synthFn;
@property(nonatomic) NSMutableDictionary<NSNumber *, id<MTLRenderPipelineState>> *pipelineByFormat, *synthByFormat;
@end
@implementation FGPipelines
@end

static FGPipelines *pipelinesFor(id<MTLDevice> device) {
    static FGPipelines *cached;
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    [lock lock];
    @try {
        if (cached != nil && cached.device == device) return cached;
        static __weak id<MTLDevice> failed;  // not built again every frame on the game's thread
        if (failed != nil && failed == device) return nil;
        NSError *error = nil;
        MTLCompileOptions *options = [MTLCompileOptions new];
        if (@available(macOS 15.0, *)) options.mathMode = MTLMathModeFast;
        else options.fastMathEnabled = YES;
        id<MTLLibrary> library = [device newLibraryWithSource:kShaderSource options:options error:&error];
        if (library == nil) {
            FG_LOG("the shaders didn't compile (%s); off\n", error.localizedDescription.UTF8String);
            failed = device;
            return nil;
        }
        FGPipelines *p = [FGPipelines new];
        p.device = device;
        p.queue = [device newCommandQueue];
        p.showQueue = [device newCommandQueue];
        id<MTLComputePipelineState> (^make)(NSString *) = ^id<MTLComputePipelineState>(NSString *name) {
            NSError *e = nil;
            id<MTLComputePipelineState> state =
                [device newComputePipelineStateWithFunction:[library newFunctionWithName:name] error:&e];
            if (state == nil) FG_LOG("no pipeline for %s (%s)\n", name.UTF8String, e.localizedDescription.UTF8String);
            return state;
        };
        p.luma = make(@"fg_luma");
        p.down = make(@"fg_down");
        p.search = make(@"fg_search");
        p.median = make(@"fg_median");
        p.choose = make(@"fg_choose");
        p.refine = make(@"fg_refine");
        p.pin = make(@"fg_pin");
        p.vertexFn = [library newFunctionWithName:@"fg_vertex"];
        p.blitFn = [library newFunctionWithName:@"fg_copy"];
        p.synthFn = [library newFunctionWithName:@"fg_synth"];
        p.pipelineByFormat = [NSMutableDictionary new];
        p.synthByFormat = [NSMutableDictionary new];
        if (!p.queue || !p.showQueue || !p.luma || !p.down || !p.search || !p.median || !p.choose || !p.refine || !p.pin || !p.vertexFn || !p.blitFn || !p.synthFn) return nil;
        cached = p;
        return p;
    } @finally {
        [lock unlock];
    }
}

static id<MTLRenderPipelineState> renderPipeline(FGPipelines *p, id<MTLFunction> fn,
                                                NSMutableDictionary<NSNumber *, id<MTLRenderPipelineState>> *cache,
                                                MTLPixelFormat format) {
    @synchronized(p) {
        id<MTLRenderPipelineState> state = cache[@(format)];
        if (state != nil) return state;
        MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
        desc.vertexFunction = p.vertexFn;
        desc.fragmentFunction = fn;
        desc.colorAttachments[0].pixelFormat = format;
        NSError *error = nil;
        state = [p.device newRenderPipelineStateWithDescriptor:desc error:&error];
        if (state == nil) {
            FG_LOG("no %s pipeline for pixel format %lu (%s)\n", fn.name.UTF8String, (unsigned long)format,
                   error.localizedDescription.UTF8String);
            return nil;
        }
        cache[@(format)] = state;
        return state;
    }
}

static id<MTLRenderPipelineState> copyPipeline(FGPipelines *p, MTLPixelFormat format) {
    return renderPipeline(p, p.blitFn, p.pipelineByFormat, format);
}

// MARK: - One layer's frames

// Game frames and made frames, each in a texture of ours: waiting to be shown (see showSlot), and the newest game
// frame kept as the next frame's "previous" (it was copied a second time for that before: one whole-picture copy
// less per frame).
enum { kInitialSlots = 4, kSlots = 9 };  // start small for unified memory; grow lazily up to kSlots on demand

@interface FGFrames : NSObject {
  @public
    _Atomic bool slotBusy[kSlots];  // waiting to be shown
    _Atomic bool slotKept[kSlots];  // the previous game frame
    id<MTLTexture> slotTex[kSlots]; // lazily allocated on presenterQueue up to kSlots
}
@property(nonatomic) id<MTLDevice> device;
@property(nonatomic) int allocatedSlots;
@property(nonatomic) CFTimeInterval lastHighSlotUse;
@property(nonatomic) NSUInteger width, height;
@property(nonatomic) MTLPixelFormat format;
@property(nonatomic) id<MTLTexture> history;   // the previous frame, as shown: one of `slotTex`
@property(nonatomic) int historySlot;  // which, or -1
@property(nonatomic) NSArray<id<MTLTexture>> *prevPyramid, *curPyramid;
@property(nonatomic) NSMutableArray<id<MTLTexture>> *fwd, *bwd;  // motion fields per level (bwd nil when disabled)
@property(nonatomic) NSMutableArray<id<MTLTexture>> *fwdSpare, *bwdSpare;  // for passing motion between neighbours
@property(nonatomic) id<MTLTexture> fwdSmooth, bwdSmooth;
@property(nonatomic) id<MTLTexture> lastFwd, lastBwd;  // the previous frame's fwdSmooth and bwdSmooth
@property(nonatomic) NSUInteger fieldFrames;  // how many times motion was measured
@property(nonatomic) int top;  // the coarsest level searched: the last one at least 40 pixels wide
@property(nonatomic) id<MTLTexture> choice;  // per pixel of the finest level: the motion it follows, and how well it matched
@property(nonatomic) id<MTLTexture> spareChoice;  // for refining it (nil when FRAMEGEN_TUNE_REFINES == 0)
@property(nonatomic) id<MTLTexture> pin;  // per pixel, full size: pinned to the screen (a HUD), not moved
@property(nonatomic) id<MTLBuffer> pinTiles;  // a byte per 16x16 pixels: any pinned pixel in it or on its border
@property(nonatomic) BOOL hasHistory;
@end
@implementation FGFrames
@end

static float tune(const char *name, float value) {
    const char *v = getenv(name);  // development only (FRAMEGEN_TUNE_*), never set by Alloy
    return v ? (float)atof(v) : value;
}

static BOOL bwdEnabled(void) {
    return !(((int)tune("FRAMEGEN_TUNE_SKIP", 1)) & 1);
}

static int refinePasses(void) {
    return (int)tune("FRAMEGEN_TUNE_REFINES", 0);
}

static id<MTLTexture> makeTexture(id<MTLDevice> device, MTLPixelFormat format, NSUInteger w, NSUInteger h,
                                  MTLTextureUsage usage) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:MAX(w, 1)
                                                                                height:MAX(h, 1) mipmapped:NO];
    d.usage = usage;
    d.storageMode = MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}

static FGFrames *makeFrames(id<MTLDevice> device, NSUInteger w, NSUInteger h, MTLPixelFormat format) {
    FGFrames *f = [FGFrames new];
    f.device = device;
    f.width = w;
    f.height = h;
    f.format = format;
    MTLTextureUsage rw = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    f.historySlot = -1;
    BOOL useBwd = bwdEnabled();
    BOOL useRefine = refinePasses() > 0;
    NSMutableArray<id<MTLTexture>> *prev = [NSMutableArray new], *cur = [NSMutableArray new], *fwd = [NSMutableArray new],
                                  *fwdSpare = [NSMutableArray new];
    NSMutableArray<id<MTLTexture>> *bwd = useBwd ? [NSMutableArray new] : nil;
    NSMutableArray<id<MTLTexture>> *bwdSpare = useBwd ? [NSMutableArray new] : nil;
    NSUInteger scale = 2, widest = (NSUInteger)tune("FRAMEGEN_TUNE_WIDEST", (float)kMotionWidest);
    while (scale < kMotionMostScale && (w + scale - 1) / scale > widest) scale++;
    NSUInteger lw = (w + scale - 1) / scale, lh = (h + scale - 1) / scale;
    f.top = 0;
    while (f.top < kLevels - 1 && (lw >> (f.top + 1)) >= 40) f.top++;
    for (int level = 0; level < kLevels; level++) {
        [prev addObject:makeTexture(device, MTLPixelFormatR16Float, lw, lh, rw)];
        [cur addObject:makeTexture(device, MTLPixelFormatR16Float, lw, lh, rw)];
        NSUInteger fw = (lw + kBlock - 1) / kBlock, fh = (lh + kBlock - 1) / kBlock;
        [fwd addObject:makeTexture(device, MTLPixelFormatRGBA16Float, fw, fh, rw)];
        [fwdSpare addObject:makeTexture(device, MTLPixelFormatRGBA16Float, fw, fh, rw)];
        if (useBwd) {
            [bwd addObject:makeTexture(device, MTLPixelFormatRGBA16Float, fw, fh, rw)];
            [bwdSpare addObject:makeTexture(device, MTLPixelFormatRGBA16Float, fw, fh, rw)];
        }
        lw = (lw + 1) / 2;
        lh = (lh + 1) / 2;
    }
    f.prevPyramid = prev;
    f.curPyramid = cur;
    f.fwd = fwd;
    f.bwd = bwd;
    f.fwdSpare = fwdSpare;
    f.bwdSpare = bwdSpare;
    f.fwdSmooth = makeTexture(device, MTLPixelFormatRGBA16Float, fwd[0].width, fwd[0].height, rw);
    f.lastFwd = makeTexture(device, MTLPixelFormatRGBA16Float, fwd[0].width, fwd[0].height, rw);
    if (useBwd) {
        f.bwdSmooth = makeTexture(device, MTLPixelFormatRGBA16Float, bwd[kBwdFinest].width, bwd[kBwdFinest].height, rw);
        f.lastBwd = makeTexture(device, MTLPixelFormatRGBA16Float, bwd[kBwdFinest].width, bwd[kBwdFinest].height, rw);
    }
    f.choice = makeTexture(device, MTLPixelFormatRGBA16Float, cur[0].width, cur[0].height, rw);
    if (useRefine) f.spareChoice = makeTexture(device, MTLPixelFormatRGBA16Float, cur[0].width, cur[0].height, rw);
    f.pin = makeTexture(device, MTLPixelFormatR8Unorm, w, h, rw);
    f.pinTiles = [device newBufferWithLength:MAX((w + 15) / 16 * ((h + 15) / 16), 1) options:MTLResourceStorageModePrivate];
    for (int i = 0; i < kInitialSlots; i++) {
        id<MTLTexture> t = makeTexture(device, format, w, h, MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        if (t == nil) return nil;
        f->slotTex[i] = t;
    }
    f.allocatedSlots = kInitialSlots;
    BOOL bwdOK = !useBwd || (f.bwdSmooth && f.lastBwd);
    BOOL refineOK = !useRefine || (f.spareChoice != nil);
    return (f.fwdSmooth && f.lastFwd && f.choice && f.pin && f.pinTiles && bwdOK && refineOK) ? f : nil;
}

static void dispatch2D(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> state, NSUInteger w, NSUInteger h) {
    [enc setComputePipelineState:state];
    MTLSize group = MTLSizeMake(8, 8, 1);
    MTLSize groups = MTLSizeMake((w + 7) / 8, (h + 7) / 8, 1);
    [enc dispatchThreadgroups:groups threadsPerThreadgroup:group];
}

// The pyramid of `frame` into f.curPyramid.
static void encodePyramid(FGPipelines *p, id<MTLComputeCommandEncoder> enc, FGFrames *f, id<MTLTexture> frame) {
    [enc setTexture:frame atIndex:0];
    [enc setTexture:f.curPyramid[0] atIndex:1];
    dispatch2D(enc, p.luma, f.curPyramid[0].width, f.curPyramid[0].height);
    for (int level = 1; level < kLevels; level++) {
        [enc setTexture:f.curPyramid[level - 1] atIndex:0];
        [enc setTexture:f.curPyramid[level] atIndex:1];
        dispatch2D(enc, p.down, f.curPyramid[level].width, f.curPyramid[level].height);
    }
}

// Test only (AlloyFG_ProfileForTest): which steps are encoded, to time each on its own. All of them otherwise.
enum { kStepSearch = 1, kStepMedian = 2, kStepChoose = 4, kStepPin = 8, kStepDraw = 16, kStepAll = 31 };
static int fgSteps = kStepAll;

// Motion both ways between f.prevPyramid and f.curPyramid, and the motion each part of the middle frame follows.
static void encodeMiddle(FGPipelines *p, id<MTLComputeCommandEncoder> enc, FGFrames *f) {
    // Last frame's motion is kept as a candidate: a game's camera moves much the same from one frame to the next.
    if (fgSteps == kStepAll) {
        id<MTLTexture> t = f.lastFwd;
        f.lastFwd = f.fwdSmooth;
        f.fwdSmooth = t;
        if (f.lastBwd != nil && f.bwdSmooth != nil) {
            t = f.lastBwd;
            f.lastBwd = f.bwdSmooth;
            f.bwdSmooth = t;
        }
    }
    int temporal = f.fieldFrames > 0 ? 1 : 0;
    f.fieldFrames++;
    float lambda = tune("FRAMEGEN_TUNE_LAMBDA", 0.05f);
    int passes = (int)tune("FRAMEGEN_TUNE_PASSES", 0);
    int skip = (int)tune("FRAMEGEN_TUNE_SKIP", 1);  // development only: 1 backward motion (off: it offered wrong motion more than right), 2 choosing
    BOOL useBwd = !(skip & 1) && f.bwd != nil && f.bwdSmooth != nil;
    for (int dir = 0; dir < 2; dir++) {
        if (dir == 1 && !useBwd) continue;
        NSArray<id<MTLTexture>> *a = dir == 0 ? f.prevPyramid : f.curPyramid;
        NSArray<id<MTLTexture>> *b = dir == 0 ? f.curPyramid : f.prevPyramid;
        NSMutableArray<id<MTLTexture>> *fields = dir == 0 ? f.fwd : f.bwd;
        NSMutableArray<id<MTLTexture>> *spares = dir == 0 ? f.fwdSpare : f.bwdSpare;
        id<MTLTexture> last = dir == 0 ? f.lastFwd : f.lastBwd;
        // Backward motion only serves where something appears or disappears; it stops a level up.
        int finest = dir == 0 ? 0 : kBwdFinest;
        for (int level = f.top; level >= finest && (fgSteps & kStepSearch); level--) {
            BOOL coarsest = level == f.top;
            SearchParams sp = {.radius = coarsest ? (int)tune("FRAMEGEN_TUNE_RADIUS", 7) : (level == finest ? 1 : (int)tune("FRAMEGEN_TUNE_RADIUS_MID", 1)), .hasCoarse = coarsest ? 0 : 1, .lambda = lambda,
                               .subpixel = level == finest ? (int)tune("FRAMEGEN_TUNE_SUBPIXEL", 2) : 0, .stride = 2, .propagate = 0, .temporal = temporal,
                               .level = level - finest, .exact = tune("FRAMEGEN_TUNE_EXACT", 0.002f), .fewer = (int)tune("FRAMEGEN_TUNE_FEWER", 1)};
            [enc setComputePipelineState:p.search];
            [enc setTexture:a[level] atIndex:0];
            [enc setTexture:b[level] atIndex:1];
            // The coarsest level has no coarser field; any half-float texture stands in, unread.
            [enc setTexture:coarsest ? spares[level] : fields[level + 1] atIndex:2];
            [enc setTexture:fields[level] atIndex:3];
            [enc setTexture:last atIndex:4];
            [enc setBytes:&sp length:sizeof sp atIndex:0];
            [enc dispatchThreadgroups:MTLSizeMake(fields[level].width, fields[level].height, 1)
                threadsPerThreadgroup:MTLSizeMake(kBlock, kBlock, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
            // Neighbours' motion as candidates, nudged towards their median.
            for (int pass = 0; pass < passes; pass++) {
                SearchParams pp = {.radius = 0, .hasCoarse = 0, .lambda = lambda, .subpixel = 0, .stride = 2, .propagate = 1,
                                   .temporal = 0, .level = level - finest};
                [enc setTexture:fields[level] atIndex:2];
                [enc setTexture:spares[level] atIndex:3];
                [enc setBytes:&pp length:sizeof pp atIndex:0];
                [enc dispatchThreadgroups:MTLSizeMake(fields[level].width, fields[level].height, 1)
                    threadsPerThreadgroup:MTLSizeMake(kBlock, kBlock, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
                id<MTLTexture> done = spares[level];
                spares[level] = fields[level];
                fields[level] = done;
            }
        }
        [enc setTexture:fields[finest] atIndex:0];
        [enc setTexture:dir == 0 ? f.fwdSmooth : f.bwdSmooth atIndex:1];
        if (fgSteps & kStepMedian) dispatch2D(enc, p.median, fields[finest].width, fields[finest].height);
    }
    [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    id<MTLTexture> level0 = f.curPyramid[0];
    ChooseParams ch;
    // A half-size pixel's place in the field texture, whose texels are 8x8 blocks of it.
    ch.fieldUV[0] = 1.0f / (float)(kBlock * f.fwdSmooth.width);
    ch.fieldUV[1] = 1.0f / (float)(kBlock * f.fwdSmooth.height);
    if (useBwd) {
        id<MTLTexture> bwdLevel = f.curPyramid[kBwdFinest];
        ch.bwdUV[0] = (float)bwdLevel.width / (float)level0.width / (float)(kBlock * f.bwdSmooth.width);
        ch.bwdUV[1] = (float)bwdLevel.height / (float)level0.height / (float)(kBlock * f.bwdSmooth.height);
        ch.bwdScale = (float)level0.width / (float)bwdLevel.width;
    } else {
        ch.bwdUV[0] = ch.bwdUV[1] = 0.0f;
        ch.bwdScale = 1.0f;
    }
    ch.zeroWeight = tune("FRAMEGEN_TUNE_ZERO", 1.0f);
    ch.step = tune("FRAMEGEN_TUNE_STEP", 4.0f);
    ch.useBwd = useBwd ? 1 : 0;
    ch.margin = tune("FRAMEGEN_TUNE_MARGIN", 0.006f);
    ch.same = tune("FRAMEGEN_TUNE_SAME", 0.6f);
    [enc setTexture:f.prevPyramid[0] atIndex:0];
    [enc setTexture:level0 atIndex:1];
    [enc setTexture:f.fwdSmooth atIndex:2];
    [enc setTexture:useBwd ? f.bwdSmooth : f.fwdSmooth atIndex:3];
    [enc setTexture:f.fwd[0] atIndex:5];
    [enc setTexture:useBwd ? f.bwd[kBwdFinest] : f.fwd[0] atIndex:6];
    [enc setTexture:f.choice atIndex:4];
    [enc setBytes:&ch length:sizeof ch atIndex:0];
    if (!(skip & 2) && (fgSteps & kStepChoose)) dispatch2D(enc, p.choose, f.choice.width, f.choice.height);
    [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    int refines = f.spareChoice != nil ? refinePasses() : 0;
    for (int pass = 0; pass < refines; pass++) {
        [enc setTexture:f.prevPyramid[0] atIndex:0];
        [enc setTexture:level0 atIndex:1];
        [enc setTexture:f.choice atIndex:2];
        [enc setTexture:f.spareChoice atIndex:3];
        [enc setBytes:&ch length:sizeof ch atIndex:0];
        dispatch2D(enc, p.refine, f.choice.width, f.choice.height);
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
        id<MTLTexture> t = f.choice;
        f.choice = f.spareChoice;
        f.spareChoice = t;
    }
}

// The frame `phase` of the way from prev (f.history) to `cur` (0.5: the middle), along the motion chosen by
// encodeMiddle, drawn into `dst`.
static void encodeSynth(FGPipelines *p, id<MTLCommandBuffer> cb, FGFrames *f, id<MTLTexture> cur, id<MTLTexture> dst,
                        float phase, BOOL again) {
    // `again`: a second made frame between the same two game frames; the pinned pixels are the same.
    id<MTLRenderPipelineState> state = renderPipeline(p, p.synthFn, p.synthByFormat, dst.pixelFormat);
    if (state == nil) return;
    SynthParams sy = {.vectorScale = (float)f.width / (float)f.curPyramid[0].width, .errLimit = tune("FRAMEGEN_TUNE_ERRLIMIT", 0.12f),
                      .agree = tune("FRAMEGEN_TUNE_AGREE", 0.06f), .phase = phase,
                      .fieldUV = {1.0f / (float)(kBlock * f.fwdSmooth.width), 1.0f / (float)(kBlock * f.fwdSmooth.height)},
                      .spread = tune("FRAMEGEN_TUNE_SPREAD", 2.0f), .pinSteps = (int)tune("FRAMEGEN_TUNE_PINSTEPS", 2)};
    if ((fgSteps & kStepPin) && !again) {
        id<MTLBlitCommandEncoder> clear = [cb blitCommandEncoder];
        [clear fillBuffer:f.pinTiles range:NSMakeRange(0, f.pinTiles.length) value:0];
        [clear endEncoding];
        id<MTLComputeCommandEncoder> pinEnc = [cb computeCommandEncoder];
        pinEnc.label = @"Alloy frame generation: pinned pixels";
        [pinEnc setTexture:f.history atIndex:0];
        [pinEnc setTexture:cur atIndex:1];
        [pinEnc setTexture:f.fwdSmooth atIndex:2];
        [pinEnc setTexture:f.pin atIndex:3];
        [pinEnc setBytes:&sy length:sizeof sy atIndex:0];
        [pinEnc setBuffer:f.pinTiles offset:0 atIndex:1];
        dispatch2D(pinEnc, p.pin, f.width, f.height);
        [pinEnc endEncoding];
    }
    if (!(fgSteps & kStepDraw)) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = dst;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    enc.label = @"Alloy frame generation: made frame";
    [enc setRenderPipelineState:state];
    [enc setFragmentTexture:f.history atIndex:0];
    [enc setFragmentTexture:cur atIndex:1];
    [enc setFragmentTexture:f.choice atIndex:2];
    [enc setFragmentTexture:f.fwdSmooth atIndex:3];
    [enc setFragmentTexture:f.pin atIndex:4];
    [enc setFragmentBytes:&sy length:sizeof sy atIndex:0];
    [enc setFragmentBuffer:f.pinTiles offset:0 atIndex:1];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

static void swapPyramids(FGFrames *f) {
    NSArray *t = f.prevPyramid;
    f.prevPyramid = f.curPyramid;
    f.curPyramid = t;
}

static void encodeCopy(FGPipelines *p, id<MTLCommandBuffer> cb, id<MTLTexture> src, id<MTLTexture> dst) {
    id<MTLRenderPipelineState> state = copyPipeline(p, dst.pixelFormat);
    if (state == nil) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = dst;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    enc.label = @"Alloy frame generation: show";
    [enc setRenderPipelineState:state];
    [enc setFragmentTexture:src atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
}

// Debug only (ALLOY_FRAMEGEN_DEBUG=1, which Alloy never sets): a green square in the bottom-left corner of every
// made frame, so a recording of the window shows which pictures are made ones.
static void encodeDebugMark(id<MTLCommandBuffer> cb, id<MTLTexture> dst) {
    static id<MTLTexture> mark;
    MTLPixelFormat f = dst.pixelFormat;
    if (f != MTLPixelFormatBGRA8Unorm && f != MTLPixelFormatBGRA8Unorm_sRGB) return;
    const NSUInteger size = 64;
    if (dst.width < size || dst.height < size) return;
    if (mark == nil || mark.pixelFormat != f) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:size height:size mipmapped:NO];
        mark = [cb.device newTextureWithDescriptor:d];
        uint32_t px[64 * 64];
        for (int i = 0; i < 64 * 64; i++) px[i] = 0xff00ff00u;
        [mark replaceRegion:MTLRegionMake2D(0, 0, size, size) mipmapLevel:0 withBytes:px bytesPerRow:size * 4];
    }
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:mark sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(size, size, 1)
                toTexture:dst destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(16, dst.height - size - 16, 0)];
    [blit endEncoding];
}

// Debug only (ALLOY_FRAMEGEN_DUMP=<folder>, which Alloy never sets): once, the previous frame, the current one and the
// made one, as raw pixels with their size and format in the file names.
static void encodeDebugDump(id<MTLCommandBuffer> cb, NSArray<id<MTLTexture>> *textures, NSArray<NSString *> *names) {
    const char *dir = getenv("ALLOY_FRAMEGEN_DUMP");
    static atomic_int calls;
    const char *at = getenv("ALLOY_FRAMEGEN_DUMP_AT");  // which made frame (90 by default)
    if (dir == NULL || atomic_fetch_add(&calls, 1) != (at != NULL ? atoi(at) : 90)) return;
    NSMutableArray<id<MTLTexture>> *copies = [NSMutableArray array];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    for (id<MTLTexture> t in textures) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:t.pixelFormat width:t.width
                                                                                    height:t.height mipmapped:NO];
        d.storageMode = MTLStorageModeShared;
        id<MTLTexture> c = [cb.device newTextureWithDescriptor:d];
        [blit copyFromTexture:t toTexture:c];
        [copies addObject:c];
    }
    [blit endEncoding];
    NSString *folder = @(dir);
    [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
        (void)done;
        for (NSUInteger i = 0; i < copies.count; i++) {
            id<MTLTexture> c = copies[i];
            NSUInteger bpp = c.pixelFormat == MTLPixelFormatRGBA16Float ? 8 : 4;
            NSMutableData *data = [NSMutableData dataWithLength:c.width * c.height * bpp];
            [c getBytes:data.mutableBytes bytesPerRow:c.width * bpp fromRegion:MTLRegionMake2D(0, 0, c.width, c.height) mipmapLevel:0];
            NSString *name = [NSString stringWithFormat:@"%@-%lux%lu-format%lu.raw", names[i], (unsigned long)c.width,
                                                        (unsigned long)c.height, (unsigned long)c.pixelFormat];
            [data writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
        }
        FG_LOG("debug: wrote frames to %s\n", folder.UTF8String);
    }];
}

// Debug only (ALLOY_FRAMEGEN_SEQUENCE=<folder>, which Alloy never sets): three game frames in a row, five times
// (from game frame ALLOY_FRAMEGEN_SEQUENCE_AT, 2000 by default, then every 600), as raw pixels. The middle one of
// each three is what a made frame between the other two should look like, so they measure the made frames' quality.
static void encodeDebugSequence(id<MTLCommandBuffer> cb, id<MTLTexture> frame) {
    const char *dir = getenv("ALLOY_FRAMEGEN_SEQUENCE");
    if (dir == NULL) return;
    static atomic_int frames;
    const char *at = getenv("ALLOY_FRAMEGEN_SEQUENCE_AT");
    int n = atomic_fetch_add(&frames, 1) - (at != NULL ? atoi(at) : 2000);
    if (n < 0 || n / 600 >= 5 || n % 600 > 2) return;
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:frame.pixelFormat width:frame.width
                                                                                height:frame.height mipmapped:NO];
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> c = [cb.device newTextureWithDescriptor:d];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:frame toTexture:c];
    [blit endEncoding];
    NSString *name = [NSString stringWithFormat:@"%@/seq%d-%d-%lux%lu-format%lu.raw", @(dir), n / 600, n % 600,
                                                (unsigned long)c.width, (unsigned long)c.height, (unsigned long)c.pixelFormat];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
        (void)done;
        NSUInteger bpp = c.pixelFormat == MTLPixelFormatRGBA16Float ? 8 : 4;
        NSMutableData *data = [NSMutableData dataWithLength:c.width * c.height * bpp];
        [c getBytes:data.mutableBytes bytesPerRow:c.width * bpp fromRegion:MTLRegionMake2D(0, 0, c.width, c.height) mipmapLevel:0];
        [data writeToFile:name atomically:YES];
    }];
}

// MARK: - Test entry (FrameGenCheck): the middle of two frames, synchronously.

// Test only: each step in its own command buffer, timed on the GPU (the fastest of several rounds: the GPU slows its
// clock when it has little to do, and other work only ever adds time). Printed as one line.
__attribute__((visibility("default"))) void AlloyFG_ProfileForTest(id<MTLCommandQueue> queue, id<MTLTexture> prev,
                                                                  id<MTLTexture> cur, id<MTLTexture> out) {
    FGPipelines *p = pipelinesFor(queue.device);
    FGFrames *f = makeFrames(queue.device, cur.width, cur.height, cur.pixelFormat);
    if (p == nil || f == nil) return;
    double (^run)(void (^)(id<MTLCommandBuffer>)) = ^double(void (^body)(id<MTLCommandBuffer>)) {
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        body(cb);
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
    };
    void (^middle)(id<MTLCommandBuffer>) = ^(id<MTLCommandBuffer> cb) {
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        encodeMiddle(p, e, f);
        [e endEncoding];
    };
    f.history = f->slotTex[0];
    run(^(id<MTLCommandBuffer> cb) {
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        encodePyramid(p, e, f, prev);
        [e endEncoding];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
        [bl copyFromTexture:prev toTexture:f.history];
        [bl endEncoding];
    });
    swapPyramids(f);
    enum { kParts = 9 };
    const char *names[kParts] = { "pyramid", "search", "median", "choose", "pinned", "draw", "copy", "all in one", "(showing one picture" };
    double best[kParts];
    for (int i = 0; i < kParts; i++) best[i] = 1e9;
    for (int round = 0; round < 12; round++) {
        double t[kParts];
        t[0] = run(^(id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            encodePyramid(p, e, f, cur);
            [e endEncoding];
        });
        // Twice whole first, so every step alone then works on what the steps before it left.
        fgSteps = kStepAll;
        run(middle);
        run(middle);
        fgSteps = kStepSearch; t[1] = run(middle);
        fgSteps = kStepMedian; t[2] = run(middle);
        fgSteps = kStepChoose; t[3] = run(middle);
        fgSteps = kStepPin; t[4] = run(^(id<MTLCommandBuffer> cb) { encodeSynth(p, cb, f, cur, out, tune("FRAMEGEN_CHECK_PHASE", 0.5f), NO); });
        fgSteps = kStepDraw; t[5] = run(^(id<MTLCommandBuffer> cb) { encodeSynth(p, cb, f, cur, out, tune("FRAMEGEN_CHECK_PHASE", 0.5f), NO); });
        fgSteps = kStepAll;
        t[6] = run(^(id<MTLCommandBuffer> cb) {
            id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
            [bl copyFromTexture:cur toTexture:f->slotTex[1]];
            [bl endEncoding];
        });
        // As for a game frame: the pyramid, the motion, the made frame and the copy kept for the next frame.
        t[7] = run(^(id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            encodePyramid(p, e, f, cur);
            [e memoryBarrierWithScope:MTLBarrierScopeTextures];
            encodeMiddle(p, e, f);
            [e endEncoding];
            encodeSynth(p, cb, f, cur, out, tune("FRAMEGEN_CHECK_PHASE", 0.5f), NO);
            id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
            [bl copyFromTexture:cur toTexture:f->slotTex[1]];
            [bl endEncoding];
        });
        // Not part of a game frame's work: each picture copied into a drawable when it is shown (two a game frame).
        t[8] = run(^(id<MTLCommandBuffer> cb) { encodeCopy(p, cb, f->slotTex[1], out); });
        for (int i = 0; i < kParts; i++) if (t[i] < best[i]) best[i] = t[i];
    }
    printf("steps:");
    for (int i = 0; i < kParts; i++) printf(" %s %.2f%s", names[i], best[i], i < kParts - 1 ? " |" : ") ms\n");
}

__attribute__((visibility("default"))) double AlloyFG_LastTestGPUMilliseconds;

__attribute__((visibility("default"))) BOOL AlloyFG_MiddleForTest(id<MTLCommandQueue> queue, id<MTLTexture> prev,
                                                                  id<MTLTexture> cur, id<MTLTexture> out) {
    FGPipelines *p = pipelinesFor(queue.device);
    if (p == nil) return NO;
    FGFrames *f = makeFrames(queue.device, cur.width, cur.height, cur.pixelFormat);
    if (f == nil) return NO;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    encodePyramid(p, enc, f, prev);
    [enc endEncoding];
    f.history = f->slotTex[0];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:prev toTexture:f.history];
    [blit endEncoding];
    swapPyramids(f);
    enc = [cb computeCommandEncoder];
    encodePyramid(p, enc, f, cur);
    [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
    encodeMiddle(p, enc, f);
    [enc endEncoding];
    // FRAMEGEN_CHECK_PHASE (development only): another phase; above 1, the low-delay prediction past `cur`.
    encodeSynth(p, cb, f, cur, out, tune("FRAMEGEN_CHECK_PHASE", 0.5f), NO);
    [cb commit];
    [cb waitUntilCompleted];
    AlloyFG_LastTestGPUMilliseconds = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
    // FRAMEGEN_CHECK_FIELDS=<folder>: the chosen motion and the forward field, as raw half floats.
    if (getenv("FRAMEGEN_CHECK_FIELDS")) {
        NSArray<id<MTLTexture>> *ts = @[ f.choice, f.fwdSmooth ];
        NSArray<NSString *> *names = @[ @"choice", @"fwd" ];
        for (NSUInteger i = 0; i < ts.count; i++) {
            id<MTLTexture> t = ts[i];
            id<MTLBuffer> buf = [queue.device newBufferWithLength:t.width * t.height * 8 options:MTLResourceStorageModeShared];
            id<MTLCommandBuffer> rb = [queue commandBuffer];
            id<MTLBlitCommandEncoder> bl = [rb blitCommandEncoder];
            [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, 1)
                       toBuffer:buf destinationOffset:0 destinationBytesPerRow:t.width * 8 destinationBytesPerImage:t.width * t.height * 8];
            [bl endEncoding];
            [rb commit];
            [rb waitUntilCompleted];
            NSString *path = [NSString stringWithFormat:@"%s/%@-%lux%lu.half4", getenv("FRAMEGEN_CHECK_FIELDS"), names[i],
                                                        (unsigned long)t.width, (unsigned long)t.height];
            [[NSData dataWithBytes:buf.contents length:buf.length] writeToFile:path atomically:YES];
        }
    }
    if (cb.error != nil) FG_LOG("test command buffer failed: %s\n", cb.error.localizedDescription.UTF8String);
    return cb.error == nil;
}

// MARK: - Presenting

typedef void (*PresentIMP)(id, SEL, id);
typedef void (*PresentAfterIMP)(id, SEL, id, CFTimeInterval);

typedef struct {
    PresentIMP present;
    PresentAfterIMP presentAfter, presentAt;
} Originals;

// MARK: - Never making a game worse
//
// Made frames cost GPU time. When a game already keeps the GPU busy (Hello Neighbor's title screen: ~20 ms a frame),
// that cost comes out of the game's own frame rate. Some of that is worth it: a game at 37 fps with as many made frames
// shows 74 pictures a second, against 43 without. More is not: past a fifth of its frame rate, the game itself responds
// noticeably later. So, per layer: the game's frame rate is measured for a second without made frames, then with them in
// 2-second windows. When a window is more than 25% longer a frame (a fifth fewer frames), a second without them confirms it (the scene may
// just have got heavier); when fewer than 60% of the made frames reached the screen, or the GPU reported an error, there
// is nothing to confirm. Either way frames stop being made for 20 seconds (40, 80, then 160 if it keeps happening), then
// it tries again. Pure C, so FrameGenCheck can drive it with made-up timings.

typedef enum { FGG_BASELINE, FGG_ON, FGG_CHECK, FGG_REST } FGGPhase;
typedef enum { FGG_NOTHING, FGG_STARTED, FGG_PAUSED_SLOWER, FGG_PAUSED_LOST, FGG_PAUSED_ERROR } FGGEvent;

typedef struct {
    FGGPhase phase;
    double phaseStart, windowStart, restSeconds, onSince;
    int windowFrames;
    double baseline, withInterval, withoutInterval;  // seconds per game frame: without made frames, and with
    int shownShare;                                   // percent of made frames shown, in the last window judged
    // Looking again: the frame time at or under which the game needs no made frames (0: not known, never look),
    // when it was last measured without them, how long until the next look, and what the last look found.
    double fastEnough, lastProbe, probeEvery;
    int probing, fastSeen;
    double lastFrame;  // when the game's last frame came: a long gap is a hitch, not the game's frame rate
    _Atomic int shown, lost, errors;                  // made frames, reported from other threads
} FGGovernor;

static const double kGovBaselineSeconds = 1.0, kGovWindowSeconds = 2.0, kGovCheckSeconds = 1.0, kGovSlower = 1.25,
                    kGovFirstRest = 20.0, kGovLongestRest = 160.0, kGovForgiveAfter = 60.0,
                    // What the game does without made frames goes out of date: measured in a loading screen (Hello
                    // Neighbor: 14.9 fps) it never showed that the game was later held at 40 fps where it ran at 55 alone,
                    // and a game that got lighter can be fast enough again without made frames (70 fps alone, 56 with).
                    // So a second without them is measured 10 seconds after they start, then after 20 more, 40... while
                    // they are found worth it.
                    kGovProbeFirst = 10.0, kGovProbeLongest = 160.0;
static const int kGovMinShownPercent = 60, kGovMinJudged = 10;

static void fgGovernorEnter(FGGovernor *g, FGGPhase phase, double now) {
    g->phase = phase;
    g->phaseStart = g->windowStart = now;
    g->windowFrames = 0;
    atomic_store(&g->shown, 0);
    atomic_store(&g->lost, 0);
}

static void fgGovernorStart(FGGovernor *g, double now) {
    memset(g, 0, sizeof *g);
    g->restSeconds = kGovFirstRest;
    g->probeEvery = kGovProbeFirst;
    fgGovernorEnter(g, FGG_BASELINE, now);
}

static void fgGovernorMade(FGGovernor *g, BOOL shown) { atomic_fetch_add(shown ? &g->shown : &g->lost, 1); }
static void fgGovernorError(FGGovernor *g) { atomic_fetch_add(&g->errors, 1); }

// Made frames again at once, in another way (two per game frame, the game held at `baseline` seconds a frame).
static void fgGovernorResume(FGGovernor *g, double now, double baseline) {
    fgGovernorEnter(g, FGG_ON, now);
    g->baseline = baseline;
    g->onSince = now;
}

static FGGEvent fgGovernorRest(FGGovernor *g, FGGEvent why, double now) {
    g->probing = 0;
    fgGovernorEnter(g, FGG_REST, now);
    return why;
}

// Called once per game frame; says whether to make a frame for it. Returns what changed, for the log.
static FGGEvent fgGovernorFrame(FGGovernor *g, double now, BOOL *generate) {
    // A stall (a level loading, shaders compiling, the window in the background) is not the game's frame rate: counted
    // into a window it read as "slower with made frames" and rested generation for 20 s, then 40, 80, 160. The window
    // it falls in starts again after it.
    if (g->lastFrame > 0 && now - g->lastFrame > 0.25 && g->phase != FGG_REST) {
        g->windowStart = now;
        g->windowFrames = 0;
        atomic_store(&g->shown, 0);
        atomic_store(&g->lost, 0);
    }
    g->lastFrame = now;
    g->windowFrames++;
    double elapsed = now - g->windowStart;
    double interval = g->windowFrames > 1 ? elapsed / (g->windowFrames - 1) : 0;
    FGGEvent event = FGG_NOTHING;
    if (g->phase != FGG_REST && atomic_exchange(&g->errors, 0) > 0) event = fgGovernorRest(g, FGG_PAUSED_ERROR, now);
    else switch (g->phase) {
        case FGG_BASELINE:
            if (elapsed >= kGovBaselineSeconds && g->windowFrames >= 8) {
                g->baseline = interval;
                g->probeEvery = kGovProbeFirst;
                fgGovernorEnter(g, FGG_ON, now);
                g->onSince = now;
                event = FGG_STARTED;
            }
            break;
        case FGG_ON:
            if (elapsed >= kGovWindowSeconds && g->windowFrames >= 8) {
                int shown = atomic_load(&g->shown), lost = atomic_load(&g->lost);
                g->withInterval = interval;
                g->shownShare = shown + lost > 0 ? 100 * shown / (shown + lost) : 100;
                if (shown + lost >= kGovMinJudged && g->shownShare < kGovMinShownPercent)
                    event = fgGovernorRest(g, FGG_PAUSED_LOST, now);
                else if (interval > g->baseline * kGovSlower)
                    fgGovernorEnter(g, FGG_CHECK, now);
                else {
                    if (now - g->onSince >= kGovForgiveAfter) g->restSeconds = kGovFirstRest;
                    // (Only while frames are being made: a game already fast enough needs no second look.)
                    if (g->fastEnough > 0 && shown + lost > 0 && now - MAX(g->lastProbe, g->onSince) >= g->probeEvery) {
                        g->lastProbe = now;
                        g->probing = 1;
                        fgGovernorEnter(g, FGG_CHECK, now);
                    } else fgGovernorEnter(g, FGG_ON, now);
                }
            }
            break;
        case FGG_CHECK:
            if (elapsed >= kGovCheckSeconds && g->windowFrames >= 4) {
                g->withoutInterval = g->baseline = interval;
                if (g->probing) {
                    g->probing = 0;
                    if (g->fastEnough > 0 && interval <= g->fastEnough) { g->probeEvery = kGovProbeFirst; g->fastSeen = 1; }
                    else g->probeEvery = MIN(g->probeEvery * 2, kGovProbeLongest);
                }
                if (g->withInterval > interval * kGovSlower) event = fgGovernorRest(g, FGG_PAUSED_SLOWER, now);
                else fgGovernorEnter(g, FGG_ON, now);  // the scene got heavier, not us
            }
            break;
        case FGG_REST:
            if (now - g->phaseStart >= g->restSeconds) {
                g->restSeconds = MIN(g->restSeconds * 2, kGovLongestRest);
                atomic_store(&g->errors, 0);
                fgGovernorEnter(g, FGG_BASELINE, now);
            }
            break;
    }
    *generate = g->phase == FGG_ON;
    return event;
}

// Made-up games for the governor, run by FrameGenCheck: returns the number of cases that went wrong.
__attribute__((visibility("default"))) int AlloyFG_GovernorForTest(void) {
    int failures = 0;
    FGGovernor g;
    BOOL generate = NO;
    // 1. A game at 30 fps that stays at 30 fps with made frames, all shown: keeps making them.
    fgGovernorStart(&g, 0);
    int made = 0;
    for (int i = 0; i < 30 * 30; i++) {
        fgGovernorFrame(&g, i / 30.0, &generate);
        if (generate) { made++; fgGovernorMade(&g, YES); }
    }
    printf("steady 30 fps game: frames made for %d of 900 (expect > 850), phase %d\n", made, g.phase);
    if (made < 850 || g.phase != FGG_ON) failures++;
    // 2. 44 fps without, 30 fps with (Hello Neighbor's title screen): pauses, and makes no frames while paused.
    fgGovernorStart(&g, 0);
    double t = 0;
    int pausedAt = -1, madeWhilePaused = 0;
    double pausedTime = 0;
    for (int i = 0; i < 600; i++) {
        FGGEvent e = fgGovernorFrame(&g, t, &generate);
        if (e == FGG_PAUSED_SLOWER && pausedAt < 0) { pausedAt = i; pausedTime = t; }
        if (generate) fgGovernorMade(&g, YES);
        if (pausedAt >= 0 && generate && t < pausedTime + kGovFirstRest) madeWhilePaused++;
        t += generate ? 1 / 30.0 : 1 / 44.0;
    }
    printf("game slowed from 44 to 30 fps: paused at frame %d (expect within ~200), made %d while paused (expect 0)\n",
           pausedAt, madeWhilePaused);
    if (pausedAt < 0 || pausedAt > 200 || madeWhilePaused != 0) failures++;
    // 3. The scene gets heavier by itself (40 -> 25 fps either way): does not pause.
    fgGovernorStart(&g, 0);
    t = 0;
    BOOL paused = NO;
    for (int i = 0; i < 900; i++) {
        if (fgGovernorFrame(&g, t, &generate) >= FGG_PAUSED_SLOWER) paused = YES;
        if (generate) fgGovernorMade(&g, YES);
        t += t < 5 ? 1 / 40.0 : 1 / 25.0;
    }
    printf("scene got heavier by itself (40 -> 25 fps): paused %s (expect no), phase %d\n", paused ? "yes" : "no", g.phase);
    if (paused || g.phase != FGG_ON) failures++;
    // 4. Made frames mostly lost (shown 1 in 5): pauses for that reason.
    fgGovernorStart(&g, 0);
    FGGEvent why = FGG_NOTHING;
    for (int i = 0; i < 300 && why == FGG_NOTHING; i++) {
        FGGEvent e = fgGovernorFrame(&g, i / 30.0, &generate);
        if (e >= FGG_PAUSED_SLOWER) why = e;
        if (generate) fgGovernorMade(&g, i % 5 == 0);
    }
    printf("4 of 5 made frames lost: pause reason %d (expect %d)\n", why, FGG_PAUSED_LOST);
    if (why != FGG_PAUSED_LOST) failures++;
    // 5. A GPU error: pauses at once; after the rest it measures again and starts again; the next rest is longer.
    fgGovernorStart(&g, 0);
    why = FGG_NOTHING;
    int restarted = 0;
    for (int i = 0; i < 30 * 30; i++) {
        if (i == 90) fgGovernorError(&g);
        FGGEvent e = fgGovernorFrame(&g, i / 30.0, &generate);
        if (e == FGG_PAUSED_ERROR) why = e;
        if (e == FGG_STARTED) restarted++;
        if (generate) fgGovernorMade(&g, YES);
    }
    printf("GPU error: pause reason %d (expect %d), started %d times (expect 2), next rest %.0f s (expect 40)\n", why,
           FGG_PAUSED_ERROR, restarted, g.restSeconds);
    if (why != FGG_PAUSED_ERROR || restarted != 2 || g.restSeconds != 40) failures++;
    // 6. A game that got lighter (50 fps without made frames and 44 with, then 70 without and 58 with, on 120 Hz): after a
    //    look without them it is seen to be fast enough; a steady game is looked at less and less often; and a baseline
    //    from a loading screen (15 fps) does not hide that the game runs at 55 fps alone and 40 with made frames.
    fgGovernorStart(&g, 0);
    t = 0;
    int sawFast = 0, looks = 0;
    for (int i = 0; i < 4000 && t < 60; i++) {
        g.fastEnough = 1.9 / 120;
        BOOL light = t >= 20;
        FGGPhase before = g.phase;
        fgGovernorFrame(&g, t, &generate);
        if (g.phase == FGG_CHECK && before != FGG_CHECK) looks++;
        if (g.fastSeen) { g.fastSeen = 0; if (light) sawFast++; else failures++; }
        if (generate) fgGovernorMade(&g, YES);
        t += generate ? (light ? 1 / 58.0 : 1 / 44.0) : (light ? 1 / 70.0 : 1 / 50.0);
    }
    printf("game got lighter (50 -> 70 fps alone): seen fast enough %d times (expect at least 1), %d looks in 60 s\n",
           sawFast, looks);
    if (sawFast < 1) failures++;
    fgGovernorStart(&g, 0);
    t = 0;
    looks = 0;
    for (int i = 0; i < 20000 && t < 300; i++) {
        g.fastEnough = 1.9 / 120;
        FGGPhase before = g.phase;
        fgGovernorFrame(&g, t, &generate);
        if (g.phase == FGG_CHECK && before != FGG_CHECK) looks++;
        if (g.fastSeen) failures++;
        if (generate) fgGovernorMade(&g, YES);
        t += generate ? 1 / 50.0 : 1 / 56.0;
    }
    printf("steady game near the limit (56 fps alone, 50 with): %d looks without made frames in 5 minutes (expect 3 to 6)\n", looks);
    if (looks < 3 || looks > 6) failures++;
    fgGovernorStart(&g, 0);
    t = 0;
    double slowerAt = -1;
    for (int i = 0; i < 20000 && t < 60; i++) {
        g.fastEnough = 1.9 / 120;
        FGGEvent e = fgGovernorFrame(&g, t, &generate);
        if (e == FGG_PAUSED_SLOWER && slowerAt < 0) slowerAt = t;
        if (generate) fgGovernorMade(&g, YES);
        t += t < 1.5 ? 1 / 15.0 : generate ? 1 / 40.0 : 1 / 55.0;
    }
    printf("loading screen at 15 fps, then 55 fps alone and 40 with: paused at %.0f s (expect within 15)\n", slowerAt);
    if (slowerAt < 0 || slowerAt > 15) failures++;
    printf("%s\n", failures == 0 ? "PASS" : "FAIL");
    return failures;
}

@interface FGLayerState : NSObject {
  @public
    FGGovernor governor;
    _Atomic int queued;  // frames handed to our thread and not yet encoded there
    _Atomic long long readyMicros;
    _Atomic long long readyRealMicros;
    _Atomic long long lastRealContentMicros;  // the content time of the last game frame presented on our layer
    _Atomic long long lastRealCallMicros;  // and when it was presented  // low delay: the same for the game frame's copy alone  // how long after the game presents a frame our work on it is done: a slowly falling peak
}
@property(nonatomic) FGFrames *frames;
@property(nonatomic) CFTimeInterval lastPresent, interval;  // seconds; interval is a running average
@property(nonatomic) BOOL configured;
@property(nonatomic) BOOL allowed;  // the governor's word for this frame
@property(atomic) CAMetalLayer *ownLayer;  // ours, over the game's: made frames and copies of the game's are shown here
@property(nonatomic) BOOL ownLayerAsked;
// Ours hidden while no frames have been wanted for a while: the game's own layer is then seen as without us (it can
// go straight to the display again, and Apple's performance display shows on it in full).
@property(atomic) BOOL ownHidden;
@property(atomic) BOOL ownAttached;  // ours is in the game's layer now (set on the main thread, where it is added and taken out)
@property(atomic) BOOL gameSyncWasOff;  // display sync was off on the game's layer before we turned it on
// Apple's performance display (the Metal HUD) is drawn into each picture as it is presented, once per layer. While
// ours is over the game's, the game's is turned off: its pictures are what we copy and blend, and a HUD drawn into them
// came out twice (ours on top) and smeared between two numbers in the made frames. What the game's layer had, to put back.
@property(nonatomic) BOOL gameHUDOff;
@property(nonatomic, copy) NSDictionary *gameHUDProperties;
@property(nonatomic) CFTimeInterval displayChecked;
// Standing by: no frames wanted for a while and our layer out. The game's frames then pass untouched (its layer as
// the game set it, nothing read, copied or measured on the GPU): a game fast enough alone ran about 6% slower with
// frame generation merely switched on (93 against 87 fps in Hello Neighbor). Only their times are still taken.
@property(atomic) BOOL standby;
@property(atomic) BOOL gameFramebufferOnly;  // what the game asked of its layer
@property(nonatomic) CFTimeInterval standbySince;
@property(nonatomic) CFTimeInterval slowSince;
@property(atomic) BOOL slowEnough;  // slow for long enough that frames are wanted (see layerStateForFrame)
@property(atomic, weak) CALayer *gameLayer;
@property(nonatomic) CFTimeInterval unwantedSince;
@property(nonatomic) CFTimeInterval lastContent;  // when the game presented the last frame our thread encoded
@property(nonatomic) CFTimeInterval lastShowReal;  // when that frame was to be shown
// Two made frames per game frame, the game held at a third of the display's rate (see "Three for one").
@property(nonatomic) BOOL triple, pairFailed;
@property(nonatomic) CFTimeInterval paceNext, pairRetryAt, pairRetryAfter;
@end
@implementation FGLayerState
@end

static char kStateKey;
static _Thread_local int insideHook;
static BOOL forceGeneration, debugMarks, greenMarks;
static int tripleMode = -1;  // ALLOY_FRAMEGEN_TRIPLE: 1 always (development), 2 when one made frame per frame does not fit, otherwise never (the default: it held a game that could run at 100 fps at 40)
static BOOL lowDelay;  // the made frame predicted past the game's (low delay), not between two (smoothest)  // debug: the timing log; the green square on made frames
static double refreshHz;

static struct {
    _Atomic unsigned long long gameFrames, madeFrames, shownFrames, droppedFrames, gpuMicros, gpuSamples, drawableWaitMicros;
    // Debug: why made frames were not shown, and how long the lost ones waited for a drawable.
    _Atomic unsigned long long lostNoDrawable, lostAfterWaiting, lostError, lostWaitMicros, droppedMade, lostRealNoSlot,
        lostOutOfOrder;
    // Debug: on our layer, how long after being encoded frames reached the screen, and how many were dropped.
    _Atomic long long lateMicros[2];
    _Atomic unsigned long long lateCount[2], droppedKind[2];
    // Debug: time between pictures on our layer, in refreshes (1, 2, 3, 4 or more): how even the motion looks.
    _Atomic unsigned long long gaps[4];
    _Atomic long long longestGapMicros;
    _Atomic long long latestCopyMicros;
    // Debug: where a game's input could be held up. The longest the process's main thread (where Wine takes in the
    // keyboard and mouse) took to run work sent to it, the longest the game's present call took with ours inside,
    // and the longest from the game's present call to its frame done on the GPU.
    _Atomic long long mainLagMicros, presentCallMicros, gameGPUMicros;  // debug: how late a timed picture of ours was ready to present, at most
    // Debug: how far from steady the pictures on our layer came: for each, when it appeared less when its content
    // happened in the game (a made frame's is halfway between its two). With steady motion that difference stays the
    // same; its spread is the judder. Also pictures whose content went backwards (shown out of order).
    _Atomic long long lagSum, lagSquares;  // microseconds, and microseconds squared / 1000
    _Atomic unsigned long long lagCount, backwards;
} stats;
static CFTimeInterval statsSince;
static double statsSeconds = 10.0;

// The display the game's window is on (0: not known yet, the main one is used), looked up on the main thread every few
// seconds: the refresh rate was read once, from the main display, so a game on an external 60 Hz display beside a
// 120 Hz one got frames its display could not show, and a change of rate or display was never seen.
static _Atomic uint32_t gameDisplay;
static void noteGameDisplay(CAMetalLayer *layer) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            id view = layer.delegate;
            id screen = [[view valueForKey:@"window"] valueForKey:@"screen"];
            NSNumber *number = [[screen valueForKey:@"deviceDescription"] objectForKey:@"NSScreenNumber"];
            if (number != nil) atomic_store(&gameDisplay, number.unsignedIntValue);
        } @catch (NSException *e) {}
    });
}

static double displayRefresh(void) {
    const char *setting = getenv("ALLOY_FRAMEGEN_REFRESH");
    if (setting != NULL && atof(setting) > 0) return atof(setting);
    // CoreGraphics, not AppKit: this runs on the game's thread. A ProMotion display reports its top rate.
    double hz = 0;
    uint32_t display = atomic_load(&gameDisplay);
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display != 0 ? display : CGMainDisplayID());
    if (mode != NULL) { hz = CGDisplayModeGetRefreshRate(mode); CGDisplayModeRelease(mode); }
    return hz > 0 ? hz : 60.0;
}

// Frames are shown on our layer from here: taking a drawable can wait for the display, never on the game's thread.
static dispatch_queue_t presenterQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("Alloy frame generation: showing frames",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    });
    return queue;
}

// Threads of ours that run work at set times (CACurrentMediaTime). Our pictures are presented by one, with a plain
// present once they are ready: the display then takes them at its next refresh. Metal's own timed presents
// (presentDrawable:atTime:) dropped every picture at some rates on macOS and let the delay grow at others.
@interface FGTimedWork : NSObject
@property(nonatomic) CFTimeInterval when;
@property(nonatomic, copy) dispatch_block_t work;
@end
@implementation FGTimedWork
@end

@interface FGTimer : NSObject
- (instancetype)initWithName:(NSString *)name;
- (void)at:(CFTimeInterval)when run:(dispatch_block_t)work;
@end
@implementation FGTimer {
    NSCondition *_lock;
    NSMutableArray<FGTimedWork *> *_pending;  // by time
}
- (instancetype)initWithName:(NSString *)name {
    if ((self = [super init]) == nil) return nil;
    _lock = [NSCondition new];
    _pending = [NSMutableArray new];
    NSCondition *lock = _lock;
    NSMutableArray<FGTimedWork *> *pending = _pending;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        for (;;) {
            @autoreleasepool {
                [lock lock];
                FGTimedWork *next = nil;
                for (;;) {
                    next = pending.firstObject;
                    CFTimeInterval wait = next ? next.when - CACurrentMediaTime() : 1.0;
                    if (next && wait <= 0.0002) break;
                    [lock waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:MIN(wait, 1.0)]];
                }
                [pending removeObjectAtIndex:0];
                [lock unlock];
                next.work();
            }
        }
    }];
    thread.name = name;
    thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [thread start];
    return self;
}
- (void)at:(CFTimeInterval)when run:(dispatch_block_t)work {
    FGTimedWork *item = [FGTimedWork new];
    item.when = when;
    item.work = work;
    [_lock lock];
    NSUInteger i = _pending.count;
    while (i > 0 && _pending[i - 1].when > when) i--;
    [_pending insertObject:item atIndex:i];
    [_lock signal];
    [_lock unlock];
}
@end

// How long before a picture of ours is to reach the screen it is presented, less half a refresh (microseconds): moved a
// quarter of a refresh later after a picture came a refresh late, earlier after one came a refresh early. A picture
// reaches the screen at the first refresh some time after its present, so any present in a window one refresh long
// lands on the same refresh; this keeps ours inside it, not at its edge. (Measured from the lag of the presents
// themselves, it crept: presented earlier, a picture still came at its refresh and the lag looked longer.)
static _Atomic long long showLagMicros;

// How long our copy of a picture into a drawable has recently taken at most, from taking the drawable to the copy done
// on the GPU (microseconds): a slowly falling peak.
static _Atomic long long copyMicros;

// `target`: when it is to reach the screen; 0: presented as soon as it can be, not measured. `check`, if any, runs just
// before the present and can call it off (NO).
static void showAt(id<CAMetalDrawable> drawable, CFTimeInterval when, CFTimeInterval target, BOOL (^check)(void)) {
    static FGTimer *timer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ timer = [[FGTimer alloc] initWithName:@"Alloy frame generation: showing frames on time"]; });
    [timer at:when run:^{
        if (check != nil && !check()) return;
        if (target > 0)
            [drawable addPresentedHandler:^(id<MTLDrawable> d) {
                if (d.presentedTime <= 0) return;
                CFTimeInterval off = d.presentedTime - target, refresh = 1.0 / refreshHz;
                if (fabs(off) < 0.5 * refresh) return;
                long long step = (long long)(0.25e6 * refresh) * (off > 0 ? 1 : -1);
                long long now = atomic_load(&showLagMicros) + step;
                atomic_store(&showLagMicros, MIN(MAX(now, 0), 100000));
            }];
        insideHook++;
        [drawable present];
        insideHook--;
    }];
}

// Whether Metal has reported a real presented time here yet: where it never does, a time of 0 says nothing.
static _Atomic bool presentTimesWork;
// When a picture of ours last reached the screen (microseconds, host time): the display's refreshes fall on a grid
// through it, one refresh apart.
static _Atomic long long lastPresentedMicros;

// `madeFor`: the layer state of a made frame, told whether it was shown. `asked`: when it was encoded (on our layer; 0
// for the game's).
static void countShown(id<MTLDrawable> drawable, FGLayerState *madeFor, CFTimeInterval asked, CFTimeInterval content) {
    [drawable addPresentedHandler:^(id<MTLDrawable> d) {
        if (asked > 0) {
            int kind = madeFor != nil ? 0 : 1;
            if (d.presentedTime > 0 && debugMarks) {
                static CFTimeInterval last, lastContent;  // presented handlers come one at a time, on one thread
                static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
                os_unfair_lock_lock(&lock);
                CFTimeInterval gap = last > 0 ? d.presentedTime - last : 0;
                BOOL back = content > 0 && content < lastContent;
                if (d.presentedTime > last) { last = d.presentedTime; lastContent = content; }
                os_unfair_lock_unlock(&lock);
                if (back) atomic_fetch_add(&stats.backwards, 1);
                if (content > 0) {
                    long long lag = (long long)((d.presentedTime - content) * 1e6);
                    atomic_fetch_add(&stats.lagSum, lag);
                    atomic_fetch_add(&stats.lagSquares, lag * lag / 1000);
                    atomic_fetch_add(&stats.lagCount, 1);
                }
                if (gap > 0 && gap < 1.0) {
                    int refreshes = (int)lround(gap * refreshHz);
                    atomic_fetch_add(&stats.gaps[MIN(MAX(refreshes, 1), 4) - 1], 1);
                    long long micros = (long long)(gap * 1e6), longest = atomic_load(&stats.longestGapMicros);
                    while (micros > longest && !atomic_compare_exchange_weak(&stats.longestGapMicros, &longest, micros)) {}
                }
            }
            if (d.presentedTime > 0) {
                atomic_store(&lastPresentedMicros, (long long)(d.presentedTime * 1e6));
                atomic_fetch_add(&stats.lateMicros[kind], (long long)((d.presentedTime - asked) * 1e6));
                atomic_fetch_add(&stats.lateCount[kind], 1);
            } else atomic_fetch_add(&stats.droppedKind[kind], 1);
        }
        // Metal calls this for every drawable; a time of 0 means it was dropped, never shown.
        BOOL shown = d.presentedTime > 0;
        if (shown) atomic_store(&presentTimesWork, true);
        atomic_fetch_add(shown ? &stats.shownFrames : &stats.droppedFrames, 1);
        if (madeFor != nil) fgGovernorMade(&madeFor->governor, shown || !atomic_load(&presentTimesWork));
        if (madeFor != nil && !shown) atomic_fetch_add(&stats.droppedMade, 1);
    }];
}

// A command buffer of ours that failed: logged (the first few, then every 100th) and the layer's frames paused.
static void checkOurs(id<MTLCommandBuffer> done, FGLayerState *state) {
    if (done.error == nil) return;
    static atomic_int count;
    int n = atomic_fetch_add(&count, 1);
    if (n < 3 || n % 100 == 0)
        FG_LOG("our GPU work failed (%d so far): %s\n", n + 1, done.error.localizedDescription.UTF8String);
    if (state != nil) fgGovernorError(&state->governor);
}

static void maxInto(_Atomic long long *slot, long long value) {
    long long was = atomic_load(slot);
    while (value > was && !atomic_compare_exchange_weak(slot, &was, value)) {}
}

// Debug: four times a second, how long the main thread takes to run a little work sent to it.
static void probeMainThread(CFTimeInterval now) {
    static _Atomic bool waiting;
    static CFTimeInterval last;
    if (!debugMarks || now - last < 0.25) return;
    static _Atomic long long sentMicros;
    if (atomic_load(&waiting)) {  // still not run: counts as lag so far
        maxInto(&stats.mainLagMicros, (long long)(now * 1e6) - atomic_load(&sentMicros));
        return;
    }
    last = now;
    atomic_store(&sentMicros, (long long)(now * 1e6));
    atomic_store(&waiting, true);
    dispatch_async(dispatch_get_main_queue(), ^{
        maxInto(&stats.mainLagMicros, (long long)(CACurrentMediaTime() * 1e6) - atomic_load(&sentMicros));
        atomic_store(&waiting, false);
    });
}

static void maybeLogStats(CFTimeInterval now) {
    if (statsSince == 0) { statsSince = now; return; }
    CFTimeInterval span = now - statsSince;
    if (span < statsSeconds) return;
    unsigned long long game = atomic_exchange(&stats.gameFrames, 0), made = atomic_exchange(&stats.madeFrames, 0),
                       shown = atomic_exchange(&stats.shownFrames, 0), dropped = atomic_exchange(&stats.droppedFrames, 0), micros = atomic_exchange(&stats.gpuMicros, 0),
                       samples = atomic_exchange(&stats.gpuSamples, 0);
    statsSince = now;
    // Under Wine every drawable reports no presented time, so the shown count is left out when there is none.
    char shownText[64] = "";
    if (shown > 0) snprintf(shownText, sizeof shownText, ", %.1f shown and %.1f dropped per second", shown / span, dropped / span);
    unsigned long long waited = atomic_exchange(&stats.drawableWaitMicros, 0);
    FG_LOG("game %.1f fps, %.1f made per second%s, %.2f ms GPU per frame (display %.0f Hz)\n", game / span, made / span,
           shownText, samples ? micros / 1000.0 / samples : 0.0, refreshHz);
    if (debugMarks && made > 0) FG_LOG("debug: %.2f ms waiting for a drawable per made frame\n", waited / 1000.0 / made);
    if (debugMarks)
        FG_LOG("debug: longest: main thread to answer %.1f ms, game's present call %.1f ms, game's frame done on the GPU "
               "%.1f ms after its present\n", atomic_exchange(&stats.mainLagMicros, 0) / 1000.0,
               atomic_exchange(&stats.presentCallMicros, 0) / 1000.0, atomic_exchange(&stats.gameGPUMicros, 0) / 1000.0);
    long long copyLate = atomic_exchange(&stats.latestCopyMicros, -1000000);
    if (debugMarks) FG_LOG("debug: copies into drawables took up to %.1f ms; the latest was ready %.1f ms after its present time\n",
                           atomic_load(&copyMicros) / 1000.0, copyLate / 1000.0);
    unsigned long long none = atomic_exchange(&stats.lostNoDrawable, 0), after = atomic_exchange(&stats.lostAfterWaiting, 0),
                       failed = atomic_exchange(&stats.lostError, 0), lostWait = atomic_exchange(&stats.lostWaitMicros, 0);
    unsigned long long droppedMade = atomic_exchange(&stats.droppedMade, 0);
    unsigned long long g1 = atomic_exchange(&stats.gaps[0], 0), g2 = atomic_exchange(&stats.gaps[1], 0),
                       g3 = atomic_exchange(&stats.gaps[2], 0), g4 = atomic_exchange(&stats.gaps[3], 0);
    long long longest = atomic_exchange(&stats.longestGapMicros, 0);
    long long lagSum = atomic_exchange(&stats.lagSum, 0), lagSquares = atomic_exchange(&stats.lagSquares, 0);
    unsigned long long lagCount = atomic_exchange(&stats.lagCount, 0), backwards = atomic_exchange(&stats.backwards, 0);
    if (debugMarks && lagCount > 1) {
        double mean = (double)lagSum / lagCount, var = (double)lagSquares * 1000 / lagCount - mean * mean;
        FG_LOG("debug: pictures on our layer appeared %.1f ms after their content on average, judder %.2f ms; %llu out "
               "of order\n", mean / 1000.0, sqrt(MAX(var, 0)) / 1000.0, backwards);
    }
    if (debugMarks && g1 + g2 + g3 + g4 > 0)
        FG_LOG("debug: pictures on our layer came 1 refresh apart %llu times, 2: %llu, 3: %llu, 4 or more: %llu; longest "
               "gap %.1f ms\n", g1, g2, g3, g4, longest / 1000.0);
    for (int kind = 0; kind < 2 && debugMarks; kind++) {
        long long late = atomic_exchange(&stats.lateMicros[kind], 0);
        unsigned long long n = atomic_exchange(&stats.lateCount[kind], 0), gone = atomic_exchange(&stats.droppedKind[kind], 0);
        if (n + gone > 0)
            FG_LOG("debug: our layer, %s frames: %llu shown, on screen %.1f ms after being encoded; %llu dropped\n",
                   kind ? "game's" : "made", n, n ? late / 1000.0 / n : 0.0, gone);
    }
    unsigned long long realNoSlot = atomic_exchange(&stats.lostRealNoSlot, 0);
    if (realNoSlot > 0) FG_LOG("%llu game frames not shown on our layer: no picture texture free\n", realNoSlot);
    if (debugMarks && droppedMade > 0) FG_LOG("debug: %llu of the dropped frames were made ones\n", droppedMade);
    unsigned long long outOfOrder = atomic_exchange(&stats.lostOutOfOrder, 0);
    if (debugMarks && outOfOrder > 0) FG_LOG("debug: %llu made frames left out: their next game frame was shown already\n", outOfOrder);
    if (debugMarks && none + after + failed > 0)
        FG_LOG("debug: made frames lost: %llu no drawable, %llu too late after waiting for one (%.1f ms each), %llu GPU "
               "error\n", none, after, none + after ? lostWait / 1000.0 / (none + after) : 0.0, failed);
}

// A layer's state for this frame: its frame rate kept up to date, and on its first frame its drawables made readable
// (that frame is shown as it is: nil).
// The game held at a third of the display's rate while two frames are made per game frame: its present call waits
// here until three refreshes after the last one, on the display's own beat where that is known.
static void paceGame(CAMetalLayer *layer) {
    FGLayerState *state = layer != nil ? objc_getAssociatedObject(layer, &kStateKey) : nil;
    if (state == nil || !state.triple || refreshHz <= 0) return;
    CFTimeInterval refresh = 1.0 / refreshHz, now = CACurrentMediaTime(), next = state.paceNext + 3 * refresh;
    CFTimeInterval grid = atomic_load(&lastPresentedMicros) / 1e6;
    if (grid > 0) next = grid + round((next - grid) / refresh) * refresh;
    if (next > now && next < now + 0.1) {
        static mach_timebase_info_data_t tb;
        if (tb.denom == 0) mach_timebase_info(&tb);
        mach_wait_until(mach_absolute_time() + (uint64_t)((next - now) * 1e9 * tb.denom / tb.numer));
        state.paceNext = next;
    } else {
        state.paceNext = now;
    }
}

// Our own change to the game's layer, told apart from the game's (wrapFramebufferOnly records what the game asks).
static _Thread_local BOOL settingOurs;
static void setOurFramebufferOnly(CAMetalLayer *layer, BOOL value) {
    settingOurs = YES;
    layer.framebufferOnly = value;
    settingOurs = NO;
}

static FGLayerState *layerStateForFrame(CAMetalLayer *layer, int mode, CFTimeInterval now) {
    FGLayerState *state = objc_getAssociatedObject(layer, &kStateKey);
    if (state == nil) {
        state = [FGLayerState new];
        fgGovernorStart(&state->governor, now);
        objc_setAssociatedObject(layer, &kStateKey, state, OBJC_ASSOCIATION_RETAIN);
    }
    BOOL allowed = NO;
    state->governor.fastEnough = refreshHz > 0 && !forceGeneration ? 1.9 / refreshHz : 0;
    FGGEvent event = fgGovernorFrame(&state->governor, now, &allowed);
    FGGovernor *g = &state->governor;
    if (g->fastSeen) {
        g->fastSeen = 0;
        FG_LOG("the game is fast enough again without made frames (%.1f fps): none are made until it slows down\n", 1 / g->withoutInterval);
    }
    // Three for one. A game at half the display's rate that keeps the GPU busy nearly all of each frame (Hello Neighbor
    // at its highest settings on a 3024x1964 picture: 14-17 ms of a 16.7 ms frame) has no room for a made frame: they
    // came late, were left out, and generation paused. A third of the display's rate has: on 120 Hz a 40 fps frame has
    // 25 ms. So where one made frame per game frame failed and the game runs well above a third of the display's rate
    // without us, the game is held at a third (its present call waits, paceGame) and two frames are made per game
    // frame: every refresh gets a picture. The price is the game's own rate (60 to 40), so one per frame is tried again
    // after three minutes, then six, and so on. Only on displays of 90 Hz or more: a third of 60 is too slow to play.
    double third = refreshHz >= 90 ? 3.0 / refreshHz : 0;
    BOOL canTriple = tripleMode == 2 && third > 0 && g->baseline > 0 && g->baseline < 0.8 * third;
    if (tripleMode == 1 && third > 0 && !state.triple && allowed) {
        state.triple = YES;
        state.paceNext = now;
    } else if ((event == FGG_PAUSED_LOST || event == FGG_PAUSED_SLOWER) && !state.triple && canTriple) {
        FG_LOG("no room on the GPU for a made frame per game frame at %.0f fps: holding the game at %.0f fps and making "
               "two per game frame instead\n", 1 / g->baseline, 1 / third);
        state.triple = state.pairFailed = YES;
        state.paceNext = now;
        if (state.pairRetryAfter == 0) state.pairRetryAfter = 180;
        state.pairRetryAt = now + state.pairRetryAfter;
        state.pairRetryAfter = MIN(state.pairRetryAfter * 2, 1800);
        fgGovernorResume(g, now, third);
        allowed = YES;
        event = FGG_NOTHING;
    } else if (event >= FGG_PAUSED_SLOWER && state.triple) {
        state.triple = NO;  // the game runs free while generation rests
    } else if (event == FGG_STARTED && state.pairFailed && canTriple && !state.triple) {
        state.triple = YES;
        state.paceNext = now;
        fgGovernorResume(g, now, third);
    } else if (state.triple && tripleMode != 1 && state.pairRetryAt > 0 && now >= state.pairRetryAt && g->phase == FGG_ON) {
        if (debugMarks) FG_LOG("debug: trying one made frame per game frame again\n");
        state.triple = state.pairFailed = NO;
        state.pairRetryAt = 0;
        double rest = g->restSeconds;
        fgGovernorStart(g, now);
        g->restSeconds = rest;
        allowed = NO;
    }
    state.allowed = allowed;
    if (event == FGG_PAUSED_SLOWER)
        FG_LOG("paused for %.0f s: the game ran slower with it (%.1f fps, %.1f without)\n", g->restSeconds,
               1 / g->withInterval, 1 / g->withoutInterval);
    else if (event == FGG_PAUSED_LOST)
        FG_LOG("paused for %.0f s: only %d%% of the made frames reached the screen\n", g->restSeconds, g->shownShare);
    else if (event == FGG_PAUSED_ERROR)
        FG_LOG("paused for %.0f s: the GPU reported an error in its work\n", g->restSeconds);
    else if (event == FGG_STARTED && debugMarks)
        FG_LOG("debug: making frames; %.1f fps without them\n", 1 / g->baseline);
    if (refreshHz == 0 || now - state.displayChecked > 5.0) {
        state.displayChecked = now;
        noteGameDisplay(layer);
        refreshHz = displayRefresh();
    }
    atomic_fetch_add(&stats.gameFrames, 1);
    maybeLogStats(now);
    probeMainThread(now);
    if (state.lastPresent > 0) {
        CFTimeInterval dt = now - state.lastPresent;
        // One long frame (a hitch: something loading, or our own layer going in or out) is not the game's frame rate:
        // counted in full it lifted the average over the limit, frames were made for a game running at 110 fps, it was
        // found fast enough and they stopped, and each switch was a hitch of its own (Hello Neighbor's menu, every
        // 8 to 35 seconds). A frame over three times the average counts as twice the average at most.
        if (dt > 0 && dt < 0.25) {
            if (state.interval > 0 && dt > 3 * state.interval) dt = 2 * state.interval;
            state.interval = state.interval > 0 ? state.interval * 0.9 + dt * 0.1 : dt;
        }
    }
    state.lastPresent = now;
    // And frames are only wanted once the game has been slow for a second and a half without a break.
    BOOL slowNow = state.interval > 0 && refreshHz > 0 && state.interval > 1.9 / refreshHz;
    if (!slowNow) state.slowSince = 0;
    else if (state.slowSince == 0) state.slowSince = now;
    state.slowEnough = forceGeneration || (slowNow && (now - state.slowSince >= 1.5 || state.ownAttached));
    // Display sync on for the game's layer while frame generation is enabled: with it off (DXMT, for one, turns it off)
    // a picture can change in the middle of the display's refresh, and the screen tears. Checked every frame: a game
    // may set it back.
    // Only while our layer is over it: turned on from the start, a game that runs uncapped was held to the display's
    // rate although no frames were being made. Put back when ours is taken out (setOwnHidden).
    if (!layer.displaySyncEnabled && state.ownAttached) {
        state.gameSyncWasOff = YES;
        layer.displaySyncEnabled = YES;
        if (debugMarks) FG_LOG("debug: display sync turned on for the game's layer (it tore without)\n");
    }
    if (state.configured) {
        BOOL wantedNow = state.slowEnough && (state.allowed || forceGeneration);
        if (wantedNow) {
            state.standbySince = 0;
            if (state.standby) {
                state.standby = NO;  // this frame's picture may not be readable yet: it is passed on, the next is ours
                if (debugMarks) FG_LOG("debug: frames wanted again, no longer standing by\n");
            }
        } else if (!state.standby && !state.ownAttached) {
            // (A second after our layer is taken out, which is three seconds after the last frame was wanted.)
            if (state.standbySince == 0) state.standbySince = now;
            else if (now - state.standbySince > 4.0) {
                state.standby = YES;
                if (state.gameFramebufferOnly) setOurFramebufferOnly(layer, YES);
                dispatch_async(presenterQueue(), ^{
                    if (state.standby) {
                        state.frames = nil;
                        state.lastContent = 0;
                        state.lastShowReal = 0;
                    }
                });
                if (debugMarks) FG_LOG("debug: standing by, the game's frames pass untouched\n");
            }
        }
        if (state.standby) return nil;
        // Some layers set it back (Mullion, every frame); a drawable taken after this can be read.
        if (layer.framebufferOnly) setOurFramebufferOnly(layer, NO);
        return state;
    }
    state.configured = YES;
    state.gameFramebufferOnly = layer.framebufferOnly;
    if (layer.framebufferOnly) setOurFramebufferOnly(layer, NO);
    if (layer.maximumDrawableCount < 3) layer.maximumDrawableCount = 3;
    static const char *const kinds[] = {"presentDrawable:", "afterMinimumDuration:", "atTime:",
                                        "Metal 4 and present", "Metal 4 and presentAfterMinimumDuration:",
                                        "Metal 4 and presentAtTime:"};
    FG_LOG("on for a %.0fx%.0f picture (display %.0f Hz, game presents with %s)%s\n", layer.drawableSize.width,
           layer.drawableSize.height, refreshHz, kinds[mode], forceGeneration ? ", at every frame rate" : "");
    if (debugMarks)
        FG_LOG("layer: transaction %d, display sync %d, drawables %lu\n", layer.presentsWithTransaction,
               layer.displaySyncEnabled, (unsigned long)layer.maximumDrawableCount);
    return nil;
}

// Apple's Metal HUD service (libMTLHud), when the process has the HUD loaded (MTL_HUD_ENABLED); nil otherwise. Not
// public API: every call checks the method is there first, so a macOS without it only loses the extra.
static id hudService(void) {
    Class service = objc_getClass("MTLHUDService");
    if (service == Nil || ![service respondsToSelector:@selector(instance)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(service, @selector(instance));
}

// The HUD shows its full panel only on the layer it takes for the app's main one (the game's, the first to present);
// on others it shows the frame rate alone. Our layer is another one, so its HUD gets the main layer's elements. They
// are bit flags; checked one by one, so flags a later macOS adds come along too.
static void hudFullPanelOnEveryLayer(void) {
    id hud = hudService();
    SEL is = sel_registerName("isHUDElementEnabled:mainLayer:");
    SEL set = sel_registerName("setHUDElementEnabled:flag:mainLayer:");
    if (hud == nil || ![hud respondsToSelector:is] || ![hud respondsToSelector:set]) return;
    for (unsigned k = 0; k < 64; k++) {
        unsigned long long element = 1ull << k;
        BOOL onMain = ((BOOL (*)(id, SEL, unsigned long long, BOOL))objc_msgSend)(hud, is, element, YES);
        BOOL onOthers = ((BOOL (*)(id, SEL, unsigned long long, BOOL))objc_msgSend)(hud, is, element, NO);
        if (onMain != onOthers) ((void (*)(id, SEL, unsigned long long, BOOL, BOOL))objc_msgSend)(hud, set, element, onMain, NO);
    }
}

// `name` (Alloy sets "Alloy Game Engine") at the top left of the HUD, with the GPU's name, which it shows there, moved
// to the line below so a long chip name still fits next to the macOS version. That line is part of the panel on every
// layer, frame generation's included; the HUD's custom-metrics section is drawn on the game's first layer only. The HUD service
// exists once Metal has loaded it, a moment after the GPU driver, and it may set the name again for a new device:
// checked every 2 s on the main thread, which is where Wine's windows (and so the HUD's layers) live.
static dispatch_source_t hudNameTimer;
__attribute__((visibility("default"))) void AlloyFG_HUDLabel(const char *name) {
    NSString *text = [NSString stringWithUTF8String:name ?: ""];
    if (text.length == 0 || text.length > 24) return;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(timer, ^{
        id hud = hudService();
        SEL get = sel_registerName("gpuName"), set = sel_registerName("setGpuName:");
        if (hud == nil || ![hud respondsToSelector:get] || ![hud respondsToSelector:set]) return;
        NSString *now = ((id (*)(id, SEL))objc_msgSend)(hud, get);
        NSString *prefix = [text stringByAppendingString:@"\n"];
        if ([now isEqualToString:text] || [now hasPrefix:prefix]) return;
        NSString *gpu = [now isKindOfClass:[NSString class]] ? now : @"";
        ((void (*)(id, SEL, id))objc_msgSend)(hud, set, gpu.length > 0 ? [prefix stringByAppendingString:gpu] : text);
    });
    dispatch_resume(timer);
    hudNameTimer = timer;  // lives as long as the process
}

// Whether the HUD shows now: the HUD service's own state, which Alloy's shortcut (⌥⌘M) and the HUD's menu item flip
// while the game runs. Without that property, as the game started: hidden with MTL_HUD_HIDDEN=1.
static BOOL hudShownNow(void) {
    id hud = hudService();
    SEL enabled = sel_registerName("enabled");
    if (hud != nil && [hud respondsToSelector:enabled]) return ((BOOL (*)(id, SEL))objc_msgSend)(hud, enabled);
    const char *hidden = getenv("MTL_HUD_HIDDEN");
    return !(hidden && strcmp(hidden, "1") == 0);
}

// Game layers whose HUD mode we have set by name (main thread). A mode set by name outlasts the HUD's own toggle, so
// each later press of the shortcut is passed on to them, a moment after the HUD service has flipped its state.
static NSHashTable<FGLayerState *> *hudNamedStates;
static void followHUDToggle(FGLayerState *state) {
    static int token;
    if (hudNamedStates == nil) {
        hudNamedStates = [NSHashTable weakObjectsHashTable];
        notify_register_dispatch("com.apple.metal.hud.notify.ToggleEnabled", &token, dispatch_get_main_queue(), ^(int t) {
            (void)t;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
                NSString *mode = hudShownNow() ? @"default" : @"disabled";
                for (FGLayerState *s in hudNamedStates.allObjects) {
                    CALayer *game = s.gameLayer;
                    if (s.gameHUDOff || ![game isKindOfClass:[CAMetalLayer class]]) continue;  // ours up: it follows by itself
                    CAMetalLayer *g = (CAMetalLayer *)game;
                    if ([g.developerHUDProperties[@"mode"] isEqual:mode]) continue;
                    NSMutableDictionary *props = [NSMutableDictionary dictionaryWithDictionary:g.developerHUDProperties ?: @{}];
                    props[@"mode"] = mode;
                    g.developerHUDProperties = props;
                }
            });
        });
    }
    [hudNamedStates addObject:state];
}

// One HUD only, on the layer that is seen (see gameHUDOff), with the full panel on ours too. Main thread, with the
// layer going in or out. Only in a game that has the HUD (MTL_HUD_ENABLED): elsewhere there is nothing to move, and
// asking for it by name could show a HUD the player never turned on.
static void hudOnOursOnly(FGLayerState *state, CALayer *game, BOOL ours) {
    if (![game isKindOfClass:[CAMetalLayer class]]) return;
    const char *loaded = getenv("MTL_HUD_ENABLED");
    if (!(loaded && strcmp(loaded, "1") == 0)) return;
    CAMetalLayer *g = (CAMetalLayer *)game;
    if (ours) hudFullPanelOnEveryLayer();
    if (ours && !state.gameHUDOff) {
        state.gameHUDProperties = g.developerHUDProperties;
        g.developerHUDProperties = @{@"mode": @"disabled"};
        state.gameHUDOff = YES;
    } else if (!ours && state.gameHUDOff) {
        // Put back as the HUD is now, by name: empty properties after "disabled" left it off for good (Hello Neighbor,
        // 16 Dec), and the way the game started is not enough either: a HUD loaded hidden and then shown with the
        // shortcut was hidden again once our layer had come and gone (Hello Neighbor, 19 Dec).
        NSMutableDictionary *back = [NSMutableDictionary dictionaryWithDictionary:state.gameHUDProperties ?: @{}];
        back[@"mode"] = hudShownNow() ? @"default" : @"disabled";
        g.developerHUDProperties = back;
        state.gameHUDProperties = nil;
        state.gameHUDOff = NO;
        followHUDToggle(state);
    }
}

// Our layer over the game's (step 5 in the header), added on the main thread, where Wine's windows live.
static void addOwnLayer(FGLayerState *state, CAMetalLayer *game) {
    if (state.ownLayerAsked) return;
    state.ownLayerAsked = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        CAMetalLayer *own = [CAMetalLayer layer];
        own.name = @"Alloy frame generation";
        own.device = game.device;
        own.pixelFormat = game.pixelFormat;
        own.colorspace = game.colorspace;
        own.wantsExtendedDynamicRangeContent = game.wantsExtendedDynamicRangeContent;
        own.framebufferOnly = YES;
        own.displaySyncEnabled = YES;
        own.maximumDrawableCount = 3;
        own.opaque = YES;
        own.contentsGravity = game.contentsGravity;
        own.contentsScale = game.contentsScale;
        own.drawableSize = game.drawableSize;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        own.frame = game.bounds;
        own.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [game addSublayer:own];
        hudOnOursOnly(state, game, YES);
        [CATransaction commit];
        own.magnificationFilter = game.magnificationFilter;
        own.minificationFilter = game.minificationFilter;
        state.gameLayer = game;
        state.ownLayer = own;
        state.ownAttached = YES;
        if (debugMarks)
            FG_LOG("debug: showing frames on a layer of its own, %.0fx%.0f points, %.0fx%.0f pixels\n", own.bounds.size.width,
                   own.bounds.size.height, own.drawableSize.width, own.drawableSize.height);
    });
}

// Debug only (ALLOY_FRAMEGEN_DEBUG): the layers around the game's, to see what else is drawn over it.
static void dumpLayers(CALayer *layer, int depth) {
    if (layer == nil || depth > 6) return;
    FG_LOG("debug: layer %*s%s \"%s\" %.0fx%.0f at %.0f,%.0f hidden %d z %.0f delegate %s\n", depth * 2, "",
           class_getName([layer class]), layer.name.UTF8String ?: "", layer.bounds.size.width, layer.bounds.size.height,
           layer.frame.origin.x, layer.frame.origin.y, layer.hidden, layer.zPosition,
           layer.delegate ? class_getName([(id)layer.delegate class]) : "-");
    for (CALayer *sub in layer.sublayers) dumpLayers(sub, depth + 1);
}

// Our layer out of the way, or back. Back a little later than asked: its last picture is from before it was hidden,
// and the first new ones take a few refreshes to arrive.
static void setOwnHidden(FGLayerState *state, BOOL hidden) {
    CAMetalLayer *own = state.ownLayer;
    if (own == nil || state.ownHidden == hidden) return;
    state.ownHidden = hidden;
    if (hidden) state.ownAttached = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, hidden ? 0 : (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (state.ownHidden != hidden) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        // Taken out, not just hidden: macOS draws its performance display once per Metal layer, and a hidden layer's
        // stayed on the screen as a small box with a number that no longer changed.
        CALayer *game = state.gameLayer;
        if (hidden) {
            [own removeFromSuperlayer];
            hudOnOursOnly(state, game, NO);
            if (state.gameSyncWasOff && [game isKindOfClass:[CAMetalLayer class]]) {
                ((CAMetalLayer *)game).displaySyncEnabled = NO;
                state.gameSyncWasOff = NO;
            }
        } else if (game != nil && own.superlayer == nil) {
            own.frame = game.bounds;
            own.contentsScale = game.contentsScale;
            own.magnificationFilter = game.magnificationFilter;
            own.minificationFilter = game.minificationFilter;
            if ([game isKindOfClass:[CAMetalLayer class]]) {
                CAMetalLayer *g = (CAMetalLayer *)game;
                own.pixelFormat = g.pixelFormat;
                own.colorspace = g.colorspace;
                own.wantsExtendedDynamicRangeContent = g.wantsExtendedDynamicRangeContent;
            }
            [game addSublayer:own];
            hudOnOursOnly(state, game, YES);
            state.ownAttached = YES;
        }
        [CATransaction commit];
        if (debugMarks) {
            CALayer *root = game ?: own;
            while (root.superlayer != nil) root = root.superlayer;
            dumpLayers(root, 0);
        }
    });
}

// Our layer kept the size of the game's (a window resized, a display changed).
static void followGameLayer(CAMetalLayer *own, id<MTLTexture> frame) {
    if (own.drawableSize.width != frame.width || own.drawableSize.height != frame.height)
        own.drawableSize = CGSizeMake(frame.width, frame.height);
    CALayer *game = own.superlayer;
    if (game != nil && (!CGRectEqualToRect(own.frame, game.bounds) || own.contentsScale != game.contentsScale))
        dispatch_async(dispatch_get_main_queue(), ^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            own.frame = game.bounds;
            own.contentsScale = game.contentsScale;
            own.contentsGravity = game.contentsGravity;
            [CATransaction commit];
        });
}

// A free picture texture of `f`, taken (-1: none). `keep`: how many must stay free for game frames after this one.
// Reuses already-allocated slots first and grows lazily up to kSlots on demand (presenterQueue only).
static int takeSlot(FGFrames *f, int keep, CFTimeInterval now) {
    int free = 0, freeExisting = -1, freeNew = -1;
    for (int i = 0; i < kSlots; i++) {
        if (!atomic_load(&f->slotBusy[i]) && !atomic_load(&f->slotKept[i])) {
            free++;
            if (f->slotTex[i] != nil) {
                if (freeExisting < 0) freeExisting = i;
            } else if (freeNew < 0) {
                freeNew = i;
            }
        }
    }
    int found = freeExisting >= 0 ? freeExisting : freeNew;
    if (found < 0 || free <= keep) return -1;
    if (f->slotTex[found] == nil) {
        id<MTLTexture> t = makeTexture(f.device, f.format, f.width, f.height,
                                       MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget);
        if (t == nil) return -1;
        f->slotTex[found] = t;
        if (found + 1 > f.allocatedSlots) f.allocatedSlots = found + 1;
    }
    if (found >= kInitialSlots) f.lastHighSlotUse = now;
    atomic_store(&f->slotBusy[found], true);
    return found;
}

// Release lazily-grown slots above kInitialSlots once they have been idle for 5 seconds (presenterQueue only).
static void trimSlots(FGFrames *f, CFTimeInterval now) {
    if (f == nil || f.allocatedSlots <= kInitialSlots) return;
    if (now - f.lastHighSlotUse < 5.0) return;
    int highest = kInitialSlots;
    for (int i = kInitialSlots; i < kSlots; i++) {
        if (f->slotTex[i] == nil) continue;
        if (!atomic_load(&f->slotBusy[i]) && !atomic_load(&f->slotKept[i])) {
            f->slotTex[i] = nil;
        } else {
            highest = i + 1;
        }
    }
    f.allocatedSlots = highest;
}

// Unit test entry (FrameGenCheck memory): verifies lazy slot growth, reuse, trimming, and skipping disabled textures.
__attribute__((visibility("default"))) int AlloyFG_MemoryForTest(void) {
    int failures = 0;
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    FGFrames *f = makeFrames(device, 640, 360, MTLPixelFormatBGRA8Unorm);
    if (f == nil) return 1;
    int nonNil = 0;
    for (int i = 0; i < kSlots; i++) if (f->slotTex[i] != nil) nonNil++;
    printf("initial slots: %d (expect %d), bwd nil: %d, spareChoice nil: %d\n",
           nonNil, kInitialSlots, f.bwd == nil && f.bwdSmooth == nil && f.lastBwd == nil, f.spareChoice == nil);
    if (nonNil != kInitialSlots || f.allocatedSlots != kInitialSlots || f.bwd != nil || f.bwdSmooth != nil || f.spareChoice != nil) failures++;
    int s[6];
    for (int i = 0; i < kInitialSlots; i++) {
        s[i] = takeSlot(f, 0, 1.0);
        if (s[i] < 0 || s[i] >= kSlots) {
            printf("FAIL: initial takeSlot[%d] returned %d\n", i, s[i]);
            return failures + 1;
        }
    }
    if (f.allocatedSlots != kInitialSlots) failures++;
    // Release one slot and re-take: must reuse without allocating a 5th slot.
    atomic_store(&f->slotBusy[s[1]], false);
    int reused = takeSlot(f, 0, 1.5);
    if (reused != s[1] || f.allocatedSlots != kInitialSlots) failures++;
    // All 4 busy -> 5th take grows lazily to 5.
    s[4] = takeSlot(f, 1, 2.0);
    if (s[4] < 0 || s[4] >= kSlots) {
        printf("FAIL: lazy-grow takeSlot returned %d\n", s[4]);
        return failures + 1;
    }
    if (s[4] != kInitialSlots || f.allocatedSlots != kInitialSlots + 1 || f->slotTex[kInitialSlots] == nil) failures++;
    // Release high slot and trim before 5 s (must keep) then after 5 s (must free).
    atomic_store(&f->slotBusy[s[4]], false);
    trimSlots(f, 5.0);
    if (f->slotTex[kInitialSlots] == nil) failures++;
    trimSlots(f, 8.0);
    if (f->slotTex[kInitialSlots] != nil || f.allocatedSlots != kInitialSlots) failures++;
    printf("lazy grow & trim: grew to %d, trimmed back to %d\n", kInitialSlots + 1, f.allocatedSlots);
    printf("%s\n", failures == 0 ? "PASS" : "FAIL");
    return failures;
}


// The picture in `slot` of `f` shown on our layer at `target` (0: as soon as it can be). A drawable of our layer is
// taken only just before, and the picture copied into it then: held from when our work began, as before, the three
// drawables were all waiting to be shown, and taking one waited for the display (made frames came late and were left
// out; motion jerked, more so the bigger the picture). The copy is on a queue of ours that never waits for the game.
// A made frame that would come late is left out: right behind it comes a game frame, and two pictures in one refresh
// would drop one.
static void showSlot(FGPipelines *p, FGLayerState *state, FGFrames *f, int slot, id<MTLTexture> tex,
                     CFTimeInterval target, BOOL made, CFTimeInterval content) {
    static FGTimer *timer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ timer = [[FGTimer alloc] initWithName:@"Alloy frame generation: readying frames"]; });
    CFTimeInterval refresh = 1.0 / refreshHz;
    CFTimeInterval lead = atomic_load(&showLagMicros) / 1e6 + 0.5 * refresh;
    CFTimeInterval ready = atomic_load(&copyMicros) / 1e6 + 0.0015;
    void (^lost)(_Atomic unsigned long long *) = ^(_Atomic unsigned long long *why) {
        atomic_store(&f->slotBusy[slot], false);
        if (made) { atomic_fetch_add(why, 1); fgGovernorMade(&state->governor, NO); }
    };
    [timer at:(target > 0 ? target - lead - ready : 0) run:^{
        CAMetalLayer *own = state.ownLayer;
        CFTimeInterval asked = CACurrentMediaTime();
        id<CAMetalDrawable> drawable = own != nil ? [own nextDrawable] : nil;
        CFTimeInterval got = CACurrentMediaTime();
        atomic_fetch_add(&stats.drawableWaitMicros, (unsigned long long)((got - asked) * 1e6));
        if (drawable == nil) { lost(&stats.lostNoDrawable); return; }
        if (made && got > target - lead + 0.2 * refresh) { lost(&stats.lostAfterWaiting); return; }
        id<MTLCommandBuffer> cb = [p.showQueue commandBuffer];
        cb.label = made ? @"Alloy frame generation: showing a made frame" : @"Alloy frame generation: showing a game frame";
        encodeCopy(p, cb, tex, drawable.texture);
        countShown(drawable, made ? state : nil, got, content);
        // Never a picture older than one already sent: a made frame whose game frame after it has been presented
        // would take the motion back (pictures out of order: motion jumped back and forth).
        long long contentMicros = (long long)(content * 1e6);
        BOOL (^check)(void) = ^BOOL {
            if (!made) {
                atomic_store(&state->lastRealCallMicros, (long long)(CACurrentMediaTime() * 1e6));
                long long was = atomic_load(&state->lastRealContentMicros);
                while (contentMicros > was && !atomic_compare_exchange_weak(&state->lastRealContentMicros, &was, contentMicros)) {}
                return YES;
            }
            if (atomic_load(&state->lastRealContentMicros) < contentMicros) return YES;
            atomic_fetch_add(&stats.lostOutOfOrder, 1);
            fgGovernorMade(&state->governor, NO);
            return NO;
        };
        [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
            atomic_store(&f->slotBusy[slot], false);
            checkOurs(done, state);
            CFTimeInterval now = CACurrentMediaTime();
            long long need = (long long)((now - got) * 1e6), was = atomic_load(&copyMicros);
            atomic_store(&copyMicros, need > was ? need : was - (was - need) / 64);
            if (done.error != nil) return;
            // A present up to a third of a refresh after its time still lands on its refresh: `lead` has half a
            // refresh to spare.
            if (target <= 0) showAt(drawable, now, 0, check);
            else if (now < target - lead + 0.33 * refresh) showAt(drawable, MAX(target - lead, now), target, check);
            else if (made) { atomic_fetch_add(&stats.lostAfterWaiting, 1); fgGovernorMade(&state->governor, NO); }
            else showAt(drawable, now, 0, check);
            long long late = (long long)((now - (target - lead)) * 1e6), worst = atomic_load(&stats.latestCopyMicros);
            if (target > 0) while (late > worst && !atomic_compare_exchange_weak(&stats.latestCopyMicros, &worst, late)) {}
        }];
        [cb commit];
    }];
}

// On our thread, for one game frame: our work on it, and once our layer is there, its pictures readied in textures of
// ours and each shown at its time (showSlot). Every command buffer here waits on the GPU for the game's frame
// (`event` at `value`). `behind`: a newer frame is waiting already, so this one gets no made frame (its game frame is
// still shown, and its work done: the next frame needs it).
//
// Two ways. Smoothest (the default): the made frame between this game frame and the one before, each game frame shown
// at when the game presented it plus one delay for all, so motion on the screen is as even as the game's own; the
// delay is the time our work has recently needed at most, the display's own lag, half a game frame (the made frame
// comes before) and a refresh to spare. Times are put on the display's refreshes, and the made frame on the refresh
// nearest the middle that is neither game frame's; it is drawn for that moment. Low delay (ALLOY_FRAMEGEN_LOW_DELAY=1):
// each game frame shown as soon as the game's drawing is done, as without made frames, and the made frame after it,
// predicted from this frame's motion: no waiting for the next frame, at the price of wrong guesses where motion turns.
static void encodeFrame(FGPipelines *p, FGLayerState *state, id<CAMetalDrawable> drawable, id<MTLEvent> event,
                        uint64_t value, BOOL wanted, BOOL behind, CFTimeInterval half, CFTimeInterval content, int want) {
    id<MTLCommandBuffer> (^buffer)(NSString *) = ^id<MTLCommandBuffer>(NSString *label) {
        id<MTLCommandBuffer> cb = [p.queue commandBuffer];
        cb.label = label;
        [cb encodeWaitForEvent:event value:value];
        return cb;
    };
    CFTimeInterval lastContent = state.lastContent;
    state.lastContent = content;
    id<MTLTexture> frame = drawable.texture;
    FGFrames *f = state.frames;
    if (f == nil || f.width != frame.width || f.height != frame.height || f.format != frame.pixelFormat) {
        f = makeFrames(p.device, frame.width, frame.height, frame.pixelFormat);
        state.frames = f;
        if (f == nil) return;
    }
    CAMetalLayer *own = state.ownLayer;
    // Once our layer is up, every game frame is shown on it, even one we are behind with: skipping it made motion
    // stop and jump. Only its made frame is left out then.
    BOOL show = own != nil && state.ownAttached;
    if (show) followGameLayer(own, frame);
    BOOL generate = wanted && show && !behind && f.hasHistory && lastContent > 0 && content - lastContent < 0.2;
    CFTimeInterval refresh = 1.0 / refreshHz, interval = content - lastContent;
    // Before any picture of ours was measured: a refresh and a half (Core Animation's usual is one to two).
    long long lagMicros = atomic_load(&showLagMicros);
    if (lagMicros == 0) atomic_compare_exchange_strong(&showLagMicros, &lagMicros, (long long)(1.5e6 * refresh));
    CFTimeInterval lead = atomic_load(&showLagMicros) / 1e6 + 0.5 * refresh, copying = atomic_load(&copyMicros) / 1e6;
    CFTimeInterval grid = atomic_load(&lastPresentedMicros) / 1e6;
    CFTimeInterval (^onRefresh)(CFTimeInterval) = ^CFTimeInterval(CFTimeInterval t) {
        return grid > 0 ? grid + round((t - grid) / refresh) * refresh : t;
    };

    // Every game frame goes into a texture of ours: shown from it once our layer is up, and the next frame's
    // "previous" either way.
    trimSlots(f, content);
    int realSlot = takeSlot(f, 0, content);
    id<MTLTexture> realTex = realSlot >= 0 ? f->slotTex[realSlot] : nil;
    if (show && realSlot < 0) atomic_fetch_add(&stats.lostRealNoSlot, 1);
    CFTimeInterval showReal = 0;
    // The made frames of this game frame (one, or two when the game is held at a third of the display's rate).
    struct FGMade { int n; int slot[2]; CFTimeInterval show[2], content[2]; float phase[2]; } m = {0};
    if (lowDelay) {
        // The game frame first, in a buffer of its own, shown as soon as it is copied.
        if (show && realSlot >= 0) {
            id<MTLCommandBuffer> first = buffer(@"Alloy frame generation: game frame");
            id<MTLBlitCommandEncoder> blit = [first blitCommandEncoder];
            [blit copyFromTexture:frame toTexture:realTex];
            [blit endEncoding];
            [first addCompletedHandler:^(id<MTLCommandBuffer> done) {
                (void)drawable;  // the game's drawable stays with us until our work has read it
                CFTimeInterval now = CACurrentMediaTime();
                long long need = (long long)((now - content) * 1e6), was = atomic_load(&state->readyRealMicros);
                atomic_store(&state->readyRealMicros, need > was ? need : was - (was - need) / 64);
                if (done.error != nil) { atomic_store(&f->slotBusy[realSlot], false); checkOurs(done, state); return; }
                showSlot(p, state, f, realSlot, realTex, 0, NO, content);
            }];
            [first commit];
        }
        // When it will likely reach the screen, and the made frame on a refresh after that, no later than halfway to
        // the next (rounded to the nearest refresh, it often came after the next game frame and was left out; and
        // the shorter the prediction, the smaller its mistakes). Two made frames: on the two refreshes after it.
        showReal = onRefresh(content + atomic_load(&state->readyRealMicros) / 1e6 + copying + lead);
        for (int k = 0; generate && k < want; k++) {
            CFTimeInterval at = showReal + (want == 1 ? MAX(1.0, floor(half / refresh + 0.01)) : k + 1) * refresh;
            if (at < showReal + 0.5 * refresh || at > showReal + interval - 0.75 * refresh) continue;
            m.show[m.n] = at;
            m.phase[m.n++] = 1.0f + (float)MIN(MAX((at - showReal) / interval, 0.2), 0.8);
        }
    } else {
        // (Two made frames: the first comes two thirds of a game frame before its game frame, not half.)
        CFTimeInterval before = want == 2 ? half * 4.0 / 3.0 : half;
        CFTimeInterval delay = atomic_load(&state->readyMicros) / 1e6 + copying + lead + before + refresh;
        delay = MIN(MAX(delay, before + refresh), 0.3);
        CFTimeInterval lastShowReal = state.lastShowReal;
        showReal = onRefresh(content + delay);
        // A steady game keeps its beat: the same number of refreshes after the last game frame as the game took, while
        // that is within three quarters of a refresh of the time wanted. (Rounded afresh each frame, a 60 fps game on
        // 120 Hz whose frames came near the middle between two refreshes was shown 1, 2 or 3 refreshes apart by turns,
        // and every frame not 2 apart went without its made frame: one in five at times.)
        if (grid > 0 && lastShowReal > 0 && interval > 0 && interval < 0.2) {
            CFTimeInterval beat = onRefresh(lastShowReal + MAX(1.0, round(interval / refresh)) * refresh);
            if (fabs(beat - (content + delay)) < 0.75 * refresh) showReal = beat;
        }
        // Never the same refresh as the game frame before (a frame presented early would have dropped that one).
        if (grid > 0 && lastShowReal > 0 && showReal < lastShowReal + 0.5 * refresh) showReal = lastShowReal + refresh;
        state.lastShowReal = showReal;
        if (generate && grid > 0 && lastShowReal > 0) {
            // Each on the refresh nearest its share of the way that is neither game frame's nor the other's.
            for (int k = 0; k < want; k++) {
                CFTimeInterval at = onRefresh(lastShowReal + (k + 1.0) / (want + 1.0) * (showReal - lastShowReal));
                if (at < lastShowReal + 0.5 * refresh || at > showReal - 0.5 * refresh) continue;
                if (m.n > 0 && at < m.show[m.n - 1] + 0.5 * refresh) continue;
                m.show[m.n] = at;
                m.phase[m.n++] = (float)MIN(MAX((at - delay - lastContent) / interval, want == 2 ? 0.1 : 0.2), want == 2 ? 0.9 : 0.8);
            }
        } else if (generate) {
            m.show[0] = showReal - half;
            m.phase[0] = 0.5f;
            m.n = 1;
        }
    }
    // A game frame that should have had a made frame and gets none (we are behind, or no refresh is free for it)
    // counts as one lost: left uncounted, a game too heavy for made frames kept a third of them, unevenly.
    // (Not a frame deliberately left out after a long gap: a loading screen at 5 fps read as "0% reached the screen".)
    if (wanted && show && f.hasHistory && m.n == 0 && lastContent > 0 && content - lastContent < 0.2) fgGovernorMade(&state->governor, NO);
    // Made frames only while a picture texture is left over for the next game frame.
    int planned = m.n;
    m.n = 0;
    for (int k = 0; k < planned; k++) {
        int slot = takeSlot(f, 1, content);
        if (slot < 0) { atomic_fetch_add(&stats.lostNoDrawable, 1); fgGovernorMade(&state->governor, NO); continue; }
        m.slot[m.n] = slot;
        m.show[m.n] = m.show[k];
        m.phase[m.n] = m.phase[k];
        m.content[m.n] = lastContent + m.phase[k] * interval;  // the made frame's content time
        m.n++;
    }
    generate = m.n > 0;

    id<MTLCommandBuffer> ours = buffer(@"Alloy frame generation");
    id<MTLComputeCommandEncoder> enc = [ours computeCommandEncoder];
    enc.label = @"Alloy frame generation: motion";
    encodePyramid(p, enc, f, frame);
    if (generate) {
        [enc memoryBarrierWithScope:MTLBarrierScopeTextures];
        encodeMiddle(p, enc, f);
    }
    [enc endEncoding];
    if (generate) {
        // Drawn now, while f.history is still the frame before this one.
        for (int k = 0; k < m.n; k++) {
            encodeSynth(p, ours, f, frame, f->slotTex[m.slot[k]], m.phase[k], k > 0);
            if (greenMarks) encodeDebugMark(ours, f->slotTex[m.slot[k]]);
        }
        encodeDebugDump(ours, @[ f.history, frame, f.choice, f.fwd[0] ], @[ @"prev", @"cur", @"choice", @"fwd" ]);
        atomic_fetch_add(&stats.madeFrames, m.n);
    }
    encodeDebugSequence(ours, frame);
    // (Low delay has copied it already, in a buffer of its own, to show it at once.)
    if (realSlot >= 0 && !(lowDelay && show)) {
        id<MTLBlitCommandEncoder> blit = [ours blitCommandEncoder];
        [blit copyFromTexture:frame toTexture:realTex];
        [blit endEncoding];
    }
    // This frame's texture is the next frame's "previous"; the one before is free once it has been shown (whatever
    // takes it next is encoded after everything here that reads it, on the same queue).
    int before = f.historySlot;
    if (realSlot >= 0) {
        atomic_store(&f->slotKept[realSlot], true);
        if (!show) atomic_store(&f->slotBusy[realSlot], false);
    }
    f.historySlot = realSlot;
    f.history = realSlot >= 0 ? realTex : nil;
    f.hasHistory = realSlot >= 0;
    if (before >= 0 && before != realSlot) atomic_store(&f->slotKept[before], false);
    swapPyramids(f);

    id<MTLTexture> madeTex0 = m.n > 0 ? f->slotTex[m.slot[0]] : nil;
    id<MTLTexture> madeTex1 = m.n > 1 ? f->slotTex[m.slot[1]] : nil;
    BOOL low = lowDelay;
    [ours addCompletedHandler:^(id<MTLCommandBuffer> done) {
        (void)drawable;  // the game's drawable stays with us until our work has read it
        checkOurs(done, state);
        BOOL ok = done.error == nil;
        // Low delay: the made frames a set number of refreshes after their game frame as it was actually presented,
        // where that is known by now (an estimate before put them one refresh too early or late at times).
        CFTimeInterval shift = 0;
        if (m.n > 0 && low && atomic_load(&state->lastRealContentMicros) == (long long)(content * 1e6)) {
            CFTimeInterval called = atomic_load(&state->lastRealCallMicros) / 1e6;
            CFTimeInterval lag = atomic_load(&showLagMicros) / 1e6, g = atomic_load(&lastPresentedMicros) / 1e6;
            CFTimeInterval shown = called + lag + 0.5 * refresh;
            if (g > 0) shown = g + round((shown - g) / refresh) * refresh;
            shift = shown - showReal;
        }
        for (int k = 0; k < m.n; k++) {
            if (ok) showSlot(p, state, f, m.slot[k], k == 0 ? madeTex0 : madeTex1, m.show[k] + shift, YES, m.content[k]);
            else { atomic_store(&f->slotBusy[m.slot[k]], false); atomic_fetch_add(&stats.lostError, 1); }
        }
        if (!low && show && realSlot >= 0) {
            if (ok) showSlot(p, state, f, realSlot, realTex, showReal, NO, content);
            else atomic_store(&f->slotBusy[realSlot], false);
        }
        if (done.GPUEndTime > done.GPUStartTime) {
            atomic_fetch_add(&stats.gpuMicros, (unsigned long long)((done.GPUEndTime - done.GPUStartTime) * 1e6));
            atomic_fetch_add(&stats.gpuSamples, 1);
        }
        // How long our work took to be ready after the game presented: what the delay is made of.
        CFTimeInterval now = CACurrentMediaTime();
        long long need = (long long)((now - content) * 1e6), was = atomic_load(&state->readyMicros);
        atomic_store(&state->readyMicros, need > was ? need : was - (was - need) / 64);
    }];
    [ours commit];
}

// The heart, for both ways games present. The game's frame has already gone to its own layer; our work waits on the
// GPU for `event` at `value`, the end of the game's drawing of `drawable`. Decides here, on the game's thread, and
// encodes on ours.
static void handleFrame(FGPipelines *p, FGLayerState *state, CAMetalLayer *layer, id<CAMetalDrawable> drawable,
                        id<MTLEvent> event, uint64_t value, int mode, CFTimeInterval minimum) {
    CFTimeInterval refreshInterval = 1.0 / refreshHz;
    BOOL wanted = state.slowEnough && (state.allowed || forceGeneration);
    if (wanted) {
        state.unwantedSince = 0;
        addOwnLayer(state, layer);
        setOwnHidden(state, NO);
    } else if (state.ownLayer != nil && !state.ownHidden) {
        CFTimeInterval now = CACurrentMediaTime();
        if (state.unwantedSince == 0) state.unwantedSince = now;
        else if (now - state.unwantedSince > 3.0) setOwnHidden(state, YES);
    }
    CFTimeInterval half = MAX(state.interval, (mode % 3) == 1 ? minimum : 0) / 2.0;
    half = MIN(MAX(half, refreshInterval * 0.9), 0.1);
    CFTimeInterval content = CACurrentMediaTime();
    int want = state.triple ? 2 : 1;
    atomic_fetch_add(&state->queued, 1);
    dispatch_async(presenterQueue(), ^{
        @autoreleasepool {
            BOOL behind = atomic_fetch_sub(&state->queued, 1) > 1;
            encodeFrame(p, state, drawable, event, value, wanted, behind, half, content, want);
        }
    });
}

// An event of ours per game queue, signalled at the end of each frame the game presents; our work waits for it.
@interface FGQueueEvent : NSObject
@property(nonatomic) id<MTLEvent> event;
@property(nonatomic) uint64_t value;
@end
@implementation FGQueueEvent
@end
static char kGameQueueEventKey;

static FGQueueEvent *eventForQueue(id<MTLCommandQueue> queue) {
    @synchronized(queue) {
        FGQueueEvent *q = objc_getAssociatedObject(queue, &kGameQueueEventKey);
        if (q == nil) {
            q = [FGQueueEvent new];
            q.event = [queue.device newEvent];
            objc_setAssociatedObject(queue, &kGameQueueEventKey, q, OBJC_ASSOCIATION_RETAIN);
        }
        return q.event != nil ? q : nil;
    }
}

// The game's own GPU errors, logged (the first few, then every 100th): a game that quits after them says why here.
static void checkGames(id<MTLCommandBuffer> done) {
    if (done.error == nil) return;
    static atomic_int count;
    int n = atomic_fetch_add(&count, 1);
    if (n < 3 || n % 100 == 0)
        FG_LOG("the game's GPU work failed (%d so far): %s\n", n + 1, done.error.localizedDescription.UTF8String);
}

// Games on Metal's command buffers (DXMT, D3DMetal, MoltenVK): called instead of the game's presentDrawable:.
// `mode` 0: presentDrawable:, 1: afterMinimumDuration:, 2: atTime:.
static void presentBody(Originals *o, id cb, id drawableObj, int mode, CFTimeInterval value) {
    void (^passThrough)(id, id) = ^(id onBuffer, id d) {
        if (mode == 0) o->present(onBuffer, @selector(presentDrawable:), d);
        else if (mode == 1) o->presentAfter(onBuffer, @selector(presentDrawable:afterMinimumDuration:), d, value);
        else o->presentAt(onBuffer, @selector(presentDrawable:atTime:), d, value);
    };
    if (![drawableObj respondsToSelector:@selector(layer)] || ![drawableObj respondsToSelector:@selector(texture)]) {
        passThrough(cb, drawableObj);
        return;
    }
    id<CAMetalDrawable> drawable = drawableObj;
    CAMetalLayer *layer = drawable.layer;
    id<MTLCommandBuffer> gameBuffer = cb;
    if (layer == nil || gameBuffer.status >= MTLCommandBufferStatusCommitted) { passThrough(cb, drawableObj); return; }
    paceGame(layer);
    FGLayerState *state = layerStateForFrame(layer, mode, CACurrentMediaTime());
    if (state == nil || drawable.texture == nil || drawable.texture.framebufferOnly) { passThrough(cb, drawableObj); return; }
    id<MTLCommandQueue> queue = gameBuffer.commandQueue;
    FGPipelines *p = pipelinesFor(queue.device);
    FGQueueEvent *q = p != nil && p.queue != nil ? eventForQueue(queue) : nil;
    if (q == nil) { passThrough(cb, drawableObj); return; }

    // Our work runs on our own queue, after the game's frame: the game's buffer signals our event as its last step and
    // ours waits for it. Nothing of ours goes into the game's queue, so our GPU time never sits in its way there, and
    // a failure of ours can't take the game's work down with it. The game's frame goes to its own layer as it asked.
    uint64_t signal;
    @synchronized(q) { signal = ++q.value; }
    [gameBuffer encodeSignalEvent:q.event value:signal];
    CFTimeInterval called = CACurrentMediaTime();
    [gameBuffer addCompletedHandler:^(id<MTLCommandBuffer> done) {
        checkGames(done);
        maxInto(&stats.gameGPUMicros, (long long)((CACurrentMediaTime() - called) * 1e6));
    }];
    if (state.ownLayer == nil || !state.ownAttached) countShown(drawable, nil, 0, 0);  // once ours is there, its frames are the ones seen
    passThrough(cb, drawableObj);
    maxInto(&stats.presentCallMicros, (long long)((CACurrentMediaTime() - called) * 1e6));
    handleFrame(p, state, layer, drawable, q.event, signal, mode, value);
}

// Games on Metal 4's command queues (Mullion's Direct3D 12): the game signals the drawable on its queue, then calls the
// drawable's present. At the signal our event is signalled first on the same queue; at the present our work, on a
// queue of ours, waits for that event.
typedef void (*DrawablePresentIMP)(id, SEL);
typedef void (*DrawablePresentTimeIMP)(id, SEL, CFTimeInterval);
static DrawablePresentIMP drawablePresent;
static DrawablePresentTimeIMP drawablePresentAfter, drawablePresentAt;
typedef void (*SignalDrawableIMP)(id, SEL, id);
static char kSignalKey, kQueueEventKey;

@interface FGSignal : NSObject
@property(nonatomic) id<MTLEvent> event;
@property(nonatomic) uint64_t value;
@end
@implementation FGSignal
@end

static unsigned signalWraps;

static void signalDrawableBody(SignalDrawableIMP orig, SEL sel, id queue, id drawable) {
    if (!insideHook && [queue respondsToSelector:@selector(device)] && [queue respondsToSelector:@selector(signalEvent:value:)]) {
        FGSignal *q = objc_getAssociatedObject(queue, &kQueueEventKey);
        if (q == nil) {
            q = [FGSignal new];
            q.event = [(id<MTLDevice>)[queue device] newEvent];
            objc_setAssociatedObject(queue, &kQueueEventKey, q, OBJC_ASSOCIATION_RETAIN);
        }
        if (q.event != nil) {
            q.value += 1;
            ((void (*)(id, SEL, id, uint64_t))(void *)objc_msgSend)(queue, @selector(signalEvent:value:), q.event, q.value);
            FGSignal *mark = [FGSignal new];
            mark.event = q.event;
            mark.value = q.value;
            objc_setAssociatedObject(drawable, &kSignalKey, mark, OBJC_ASSOCIATION_RETAIN);
        }
    }
    orig(queue, sel, drawable);
}

static void drawablePresentBody(id drawableObj, int mode, CFTimeInterval value) {
    void (^passThrough)(void) = ^{
        if (mode == 0) drawablePresent(drawableObj, @selector(present));
        else if (mode == 1) drawablePresentAfter(drawableObj, @selector(presentAfterMinimumDuration:), value);
        else drawablePresentAt(drawableObj, @selector(presentAtTime:), value);
    };
    // Only drawables the game signalled on a Metal 4 queue; others (presented by a command buffer, ours) go on.
    FGSignal *mark = insideHook ? nil : objc_getAssociatedObject(drawableObj, &kSignalKey);
    if (mark == nil) { passThrough(); return; }
    objc_setAssociatedObject(drawableObj, &kSignalKey, nil, OBJC_ASSOCIATION_RETAIN);
    insideHook++;
    @autoreleasepool {
        id<CAMetalDrawable> drawable = drawableObj;
        CAMetalLayer *layer = drawable.layer;
        paceGame(layer);
        FGLayerState *state = layer ? layerStateForFrame(layer, mode + 3, CACurrentMediaTime()) : nil;
        FGPipelines *p = state ? pipelinesFor(mark.event.device) : nil;
        if (p == nil || p.queue == nil || drawable.texture == nil || drawable.texture.framebufferOnly) {
            static atomic_int told;
            if (state != nil && debugMarks && (atomic_fetch_add(&told, 1) % 60) == 0)
                FG_LOG("debug: Metal 4 frame passed on: pipelines %d, queue %d, texture %d, framebufferOnly %d, layer's %d\n",
                       p != nil, p.queue != nil, drawable.texture != nil, drawable.texture.framebufferOnly, layer.framebufferOnly);
            passThrough();
        }
        else {
            // The game's frame to its own layer as the game asked; ours shows it again, with the made one.
            if (state.ownLayer == nil || !state.ownAttached) countShown(drawable, nil, 0, 0);
            CFTimeInterval called = CACurrentMediaTime();
            passThrough();
            maxInto(&stats.presentCallMicros, (long long)((CACurrentMediaTime() - called) * 1e6));
            handleFrame(p, state, layer, drawable, mark.event, mark.value, mode + 3, value);
        }
    }
    insideHook--;
}

// Present calls made while one is being handled (a driver class calling its parent's present, or ours presenting the
// frames) go straight to Metal.
static void present(Originals *o, id cb, id drawableObj, int mode, CFTimeInterval value) {
    if (insideHook) {
        if (mode == 0) o->present(cb, @selector(presentDrawable:), drawableObj);
        else if (mode == 1) o->presentAfter(cb, @selector(presentDrawable:afterMinimumDuration:), drawableObj, value);
        else o->presentAt(cb, @selector(presentDrawable:atTime:), drawableObj, value);
        return;
    }
    insideHook++;
    @autoreleasepool { presentBody(o, cb, drawableObj, mode, value); }
    insideHook--;
}

// MARK: - Installing

static Originals *originalsFor(Class cls) {
    // One record per defining class, kept for the life of the process.
    static NSMutableDictionary<NSString *, NSValue *> *byClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ byClass = [NSMutableDictionary new]; });
    NSString *key = NSStringFromClass(cls);
    NSValue *v = byClass[key];
    if (v != nil) return v.pointerValue;
    Originals *o = calloc(1, sizeof(Originals));
    byClass[key] = [NSValue valueWithPointer:o];
    return o;
}

static unsigned wrapClass(Class cls) {
    unsigned wrapped = 0;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL sel = method_getName(methods[i]);
        int mode = sel == @selector(presentDrawable:) ? 0
                 : sel == @selector(presentDrawable:afterMinimumDuration:) ? 1
                 : sel == @selector(presentDrawable:atTime:) ? 2 : -1;
        if (mode < 0) continue;
        Originals *o = originalsFor(cls);
        IMP orig = method_getImplementation(methods[i]);
        id block;
        if (mode == 0) {
            o->present = (PresentIMP)orig;
            block = ^(id s, id d) { present(o, s, d, 0, 0); };
        } else {
            if (mode == 1) o->presentAfter = (PresentAfterIMP)orig;
            else o->presentAt = (PresentAfterIMP)orig;
            block = ^(id s, id d, CFTimeInterval t) { present(o, s, d, mode, t); };
        }
        method_setImplementation(methods[i], imp_implementationWithBlock(block));
        wrapped++;
    }
    free(methods);
    // A class defining only some of the three still needs all of them to present our frames.
    if (wrapped > 0) {
        Originals *o = originalsFor(cls);
        if (o->present == NULL) o->present = (PresentIMP)class_getMethodImplementation(cls, @selector(presentDrawable:));
        if (o->presentAfter == NULL)
            o->presentAfter = (PresentAfterIMP)class_getMethodImplementation(cls, @selector(presentDrawable:afterMinimumDuration:));
        if (o->presentAt == NULL)
            o->presentAt = (PresentAfterIMP)class_getMethodImplementation(cls, @selector(presentDrawable:atTime:));
    }
    return wrapped;
}

// Metal 4 queues' signalDrawable:, in whichever classes define it.
static unsigned wrapSignalDrawable(Class cls) {
    unsigned int count = 0, wrapped = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL sel = method_getName(methods[i]);
        if (sel != @selector(signalDrawable:)) continue;
        SignalDrawableIMP orig = (SignalDrawableIMP)method_getImplementation(methods[i]);
        method_setImplementation(methods[i], imp_implementationWithBlock(^(id q, id d) { signalDrawableBody(orig, sel, q, d); }));
        wrapped++;
    }
    free(methods);
    return wrapped;
}

static unsigned wrapImage(const char *image) {
    unsigned classCount = 0, wrapped = 0;
    const char **names = objc_copyClassNamesForImage(image, &classCount);
    for (unsigned c = 0; c < classCount; c++) {
        Class cls = objc_getClass(names[c]);
        if (cls == Nil) continue;
        if (class_conformsToProtocol(cls, @protocol(MTLCommandBuffer)) || strstr(names[c], "CommandBuffer") != NULL)
            wrapped += wrapClass(cls);
        else if (strstr(names[c], "CommandQueue") != NULL) signalWraps += wrapSignalDrawable(cls);
    }
    free(names);
    return wrapped;
}

// A layer with frame generation on keeps readable drawables, also when the game sets framebufferOnly again before
// each frame (Mullion does).
static void wrapFramebufferOnly(void) {
    Method m = class_getInstanceMethod([CAMetalLayer class], @selector(setFramebufferOnly:));
    if (m == NULL) return;
    typedef void (*SetIMP)(id, SEL, BOOL);
    SetIMP orig = (SetIMP)method_getImplementation(m);
    SEL sel = @selector(setFramebufferOnly:);
    method_setImplementation(m, imp_implementationWithBlock(^(id layer, BOOL value) {
        FGLayerState *state = objc_getAssociatedObject(layer, &kStateKey);
        if (settingOurs) { orig(layer, sel, value); return; }
        if (state != nil) state.gameFramebufferOnly = value;
        orig(layer, sel, value && !(state != nil && state.configured && !state.standby));
    }));
}

// The drawables' own present, present after a minimum duration and present at a time (QuartzCore's CAMetalDrawable).
static unsigned wrapDrawables(const char *image) {
    unsigned classCount = 0, wrapped = 0;
    const char **names = objc_copyClassNamesForImage(image, &classCount);
    for (unsigned c = 0; c < classCount; c++) {
        Class cls = objc_getClass(names[c]);
        if (cls == Nil || !class_conformsToProtocol(cls, @protocol(CAMetalDrawable))) continue;
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            SEL sel = method_getName(methods[i]);
            IMP orig = method_getImplementation(methods[i]);
            if (sel == @selector(present) && drawablePresent == NULL) {
                drawablePresent = (DrawablePresentIMP)orig;
                method_setImplementation(methods[i], imp_implementationWithBlock(^(id d) { drawablePresentBody(d, 0, 0); }));
                wrapped++;
            } else if (sel == @selector(presentAfterMinimumDuration:) && drawablePresentAfter == NULL) {
                drawablePresentAfter = (DrawablePresentTimeIMP)orig;
                method_setImplementation(methods[i], imp_implementationWithBlock(^(id d, CFTimeInterval t) { drawablePresentBody(d, 1, t); }));
                wrapped++;
            } else if (sel == @selector(presentAtTime:) && drawablePresentAt == NULL) {
                drawablePresentAt = (DrawablePresentTimeIMP)orig;
                method_setImplementation(methods[i], imp_implementationWithBlock(^(id d, CFTimeInterval t) { drawablePresentBody(d, 2, t); }));
                wrapped++;
            }
        }
        free(methods);
    }
    free(names);
    return wrapped;
}

__attribute__((visibility("default"))) void AlloyFG_Install(const char *driverPath) {
    @autoreleasepool {
        static dispatch_once_t once;
        __block unsigned wrapped = 0;
        dispatch_once(&once, ^{
            const char *force = getenv("ALLOY_FRAMEGEN_FORCE");
            forceGeneration = force != NULL && strcmp(force, "1") == 0;
            const char *debug = getenv("ALLOY_FRAMEGEN_DEBUG");
            debugMarks = debug != NULL && (strcmp(debug, "1") == 0 || strcmp(debug, "stats") == 0);
            greenMarks = debug != NULL && strcmp(debug, "1") == 0;
            const char *delay = getenv("ALLOY_FRAMEGEN_LOW_DELAY");
            lowDelay = delay != NULL && strcmp(delay, "1") == 0;
            const char *triple = getenv("ALLOY_FRAMEGEN_TRIPLE");
            if (triple != NULL) tripleMode = atoi(triple);
            const char *every = getenv("ALLOY_FRAMEGEN_STATS_SECONDS");
            if (every != NULL && atof(every) > 0) statsSeconds = atof(every);
            Dl_info info;
            if (dladdr((const void *)MTLCreateSystemDefaultDevice, &info) != 0 && info.dli_fname != NULL)
                wrapped += wrapImage(info.dli_fname);
            if (driverPath != NULL) wrapped += wrapImage(driverPath);
            // Metal 4: only with the queues' signalDrawable: and all three of the drawables' presents wrapped.
            if (signalWraps > 0 && dladdr((const void *)CACurrentMediaTime, &info) != 0 && info.dli_fname != NULL &&
                wrapDrawables(info.dli_fname) == 3) {
                wrapped += signalWraps;
                wrapFramebufferOnly();
            }
            if (wrapped == 0) FG_LOG("found no present methods to wrap; off\n");
        });
    }
}
