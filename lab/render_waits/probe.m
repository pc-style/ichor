// Loaded into `lab.render_waits` with DYLD_INSERT_LIBRARIES. It writes down when the program asked for a
// drawable and how long it waited for it.
//
//   WAITS_FRAMES=N   ends the program after N frames, if nobody quits it before
//   WAITS_STALL=N    lets the main thread sleep for 40 ms in every Nth frame
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <time.h>

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

enum { MOST = 1 << 16 };
static uint64_t asked[MOST], waited[MOST];
static unsigned count, most, stall;

// More than half a refresh at 60 Hz.
static const uint64_t LONG = 8333333;

static void finish(void) {
    if (!count) return;
    unsigned longs = 0, first = 0, run = 0, longest = 0, gaps = 0;
    for (unsigned i = 0; i < count; i++) {
        bool is_long = waited[i] > LONG;
        if (is_long && !longs) first = i;
        longs += is_long;
        run = is_long ? run + 1 : 0;
        if (run > longest) longest = run;
        // From the end of one wait to the end of the next, so what counts is when frames were handed over.
        if (i && asked[i] + waited[i] - asked[i - 1] - waited[i - 1] > 25000000) gaps++;
    }
    double seconds = (asked[count - 1] - asked[0]) / 1e9;
    printf("%u frames in %.1f s, %u long waits, the first at %u, at most %u in a row, %u gaps of more than a refresh\n", count, seconds, longs, first, longest, gaps);
    fflush(stdout);
    _exit(0);
}

static id (*next_was)(id, SEL);
static id next(id self, SEL name) {
    if (stall && count % stall == stall - 1) usleep(40000);
    uint64_t from = now();
    id drawable = next_was(self, name);
    asked[count] = from;
    waited[count] = now() - from;
    if (++count == most || count == MOST) finish();
    return drawable;
}

__attribute__((constructor)) static void start(void) {
    if (!getenv("WAITS_FRAMES")) return;
    most = atoi(getenv("WAITS_FRAMES"));
    atexit(finish);
    stall = getenv("WAITS_STALL") ? atoi(getenv("WAITS_STALL")) : 0;
    Method method = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
    next_was = (id (*)(id, SEL))method_setImplementation(method, (IMP)next);
}
