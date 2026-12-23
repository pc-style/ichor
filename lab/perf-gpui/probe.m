// Loaded into both programs on a Mac with DYLD_INSERT_LIBRARIES, so that one clock reads both and neither
// renderer needs a patch. It notes when a program asks Metal for something, and when the GPU and the display
// were done with it. `mac.sh` builds and loads it, and `lab/perf-gpui-mac` reads its log.
//
//   PROBE_LOG=FILE   where the log goes when the program ends. Without it the probe does nothing.
//   PROBE_WAIT=1     waits for the GPU after each frame, so that no frame disturbs the next.
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdatomic.h>
#import <time.h>

// A line of the log: what happened, the command buffer it belongs to, and from when to when in nanoseconds.
typedef struct { const char *what; uint64_t frame, from, to; } Note;
enum { NOTES = 1 << 20 };
static Note notes[NOTES];
static atomic_uint used;

// The command buffer that is committed next. Both programs draw on the main thread only.
static uint64_t frame = 1;
// The program has begun to fill the buffers of that frame.
static bool filling;
static bool waits;

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void note(const char *what, uint64_t which, uint64_t from, uint64_t to) {
    unsigned i = atomic_fetch_add(&used, 1);
    if (i < NOTES) notes[i] = (Note){what, which, from, to};
}

static IMP hook(id object, SEL name, IMP ours) {
    Method method = class_getInstanceMethod(object_getClass(object), name);
    if (!method) {
        fprintf(stderr, "probe: %s has no %s\n", object_getClassName(object), sel_getName(name));
        exit(2);
    }
    return method_setImplementation(method, ours);
}

// Both renderers ask each buffer for its memory right before they copy into it. The first time in a frame is
// the start of the upload.
static void *(*contents_was)(id, SEL);
static void *contents(id self, SEL name) {
    if (!filling && pthread_main_np()) {
        filling = true;
        uint64_t at = now();
        note("fill", frame, at, at);
    }
    return contents_was(self, name);
}

// Both ask for a command buffer when everything is copied. That is the end of the upload.
static id (*commands_was)(id, SEL);
static id commands(id self, SEL name) {
    if (filling) {
        uint64_t at = now();
        note("record", frame, at, at);
    }
    return commands_was(self, name);
}

static void (*commit_was)(id, SEL);
static void commit(id<MTLCommandBuffer> self, SEL name) {
    uint64_t which = frame++;
    [self addCompletedHandler:^(id<MTLCommandBuffer> done) {
        note("gpu", which, (uint64_t)(done.GPUStartTime * 1e9), (uint64_t)(done.GPUEndTime * 1e9));
    }];
    uint64_t from = now();
    commit_was(self, name);
    uint64_t to = now();
    note("commit", which, from, to);
    filling = false;
    if (waits) {
        [self waitUntilCompleted];
        note("wait", which, to, now());
    }
}

static void (*present_was)(id, SEL, id);
static void present(id self, SEL name, id<MTLDrawable> drawable) {
    uint64_t which = frame;
    // Metal gives 0 for a picture that never reached the display.
    [drawable addPresentedHandler:^(id<MTLDrawable> shown) {
        uint64_t at = (uint64_t)(shown.presentedTime * 1e9);
        note("shown", which, at, at);
    }];
    present_was(self, name, drawable);
}

// GPUI asks for the next drawable on another thread, where the wait costs no frame time.
static id (*next_was)(id, SEL);
static id next(id self, SEL name) {
    uint64_t which = frame, from = now();
    id drawable = next_was(self, name);
    note(pthread_main_np() ? "acquire" : "prefetch", which, from, now());
    return drawable;
}

static void finish(void) {
    FILE *log = fopen(getenv("PROBE_LOG"), "w");
    if (!log) return;
    unsigned count = atomic_load(&used);
    if (count > NOTES) fprintf(stderr, "probe: %u notes did not fit\n", count - NOTES);
    for (unsigned i = 0; i < count && i < NOTES; i++)
        fprintf(log, "%s %llu %llu %llu\n", notes[i].what, notes[i].frame, notes[i].from, notes[i].to);
    fclose(log);
}

__attribute__((constructor)) static void start(void) {
    if (!getenv("PROBE_LOG")) return;
    waits = getenv("PROBE_WAIT") != NULL;
    // Metal's classes differ from one GPU to the next, so their names come from objects.
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLBuffer> buffer = [device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> command_buffer = [queue commandBuffer];
    if (!command_buffer || !buffer) {
        fprintf(stderr, "probe: this machine has no Metal\n");
        exit(2);
    }
    contents_was = (void *(*)(id, SEL))hook(buffer, @selector(contents), (IMP)contents);
    commit_was = (void (*)(id, SEL))hook(command_buffer, @selector(commit), (IMP)commit);
    present_was = (void (*)(id, SEL, id))hook(command_buffer, @selector(presentDrawable:), (IMP)present);
    commands_was = (id (*)(id, SEL))hook(queue, @selector(commandBuffer), (IMP)commands);
    next_was = (id (*)(id, SEL))hook([CAMetalLayer layer], @selector(nextDrawable), (IMP)next);
    atexit(finish);
}
