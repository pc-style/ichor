// Says which of the calls in `calls.txt`, given as the first argument, and which of the symbols on the standard
// input the running macOS does not have. It ends with 0 when none is missing.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/runtime.h>

// The objects whose classes are private to Metal and its driver, by the names in `calls.txt`.
static NSDictionary *made(void) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) return @{};
    MTLRenderPipelineDescriptor *pipeline = [MTLRenderPipelineDescriptor new];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLTextureDescriptor *look = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:8 height:8 mipmapped:NO];
    look.usage = MTLTextureUsageRenderTarget;
    look.storageMode = MTLStorageModePrivate;
    pass.colorAttachments[0].texture = [device newTextureWithDescriptor:look];
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    [blit endEncoding];
    id<MTLRenderCommandEncoder> render = [commands renderCommandEncoderWithDescriptor:pass];
    [render endEncoding];
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = device;
    layer.drawableSize = CGSizeMake(8, 8);
    return @{
        @"@device": device, @"@queue": queue, @"@commands": commands, @"@blit": blit, @"@render": render,
        @"@buffer": [device newBufferWithLength:16 options:0], @"@event": [device newSharedEvent],
        @"@library": [device newLibraryWithSource:@"kernel void f() {}" options:nil error:nil],
        @"@colors": pipeline.colorAttachments, @"@color": pipeline.colorAttachments[0],
        @"@targets": pass.colorAttachments, @"@target": pass.colorAttachments[0], @"@drawable": [layer nextDrawable],
    };
}

int main(int count, char **words) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        int missing = 0, calls = 0, symbols = 0;
        NSDictionary *objects = made();
        NSString *list = [NSString stringWithContentsOfFile:@(words[1]) encoding:NSUTF8StringEncoding error:nil];
        for (NSString *line in [list componentsSeparatedByString:@"\n"]) {
            if (line.length == 0 || [line hasPrefix:@"#"]) continue;
            NSArray *parts = [line componentsSeparatedByString:@" "];
            NSString *name = [parts[0] substringFromIndex:1];
            Protocol *protocol = [line hasPrefix:@"="] ? NSProtocolFromString(name) : nil;
            Class cls = [name hasPrefix:@"@"] ? [objects[name] class] : NSClassFromString(name);
            if (!cls && !protocol) { printf("no class: %s\n", name.UTF8String); missing++; continue; }
            for (NSUInteger i = 1; i < parts.count; i++) {
                SEL sel = NSSelectorFromString(parts[i]);
                calls++;
                BOOL has = protocol ? protocol_getMethodDescription(protocol, sel, YES, YES).name != NULL
                    : [line hasPrefix:@"+"] ? [cls respondsToSelector:sel] : [cls instancesRespondToSelector:sel];
                // Some classes only stand for private ones, which a new object names.
                if (!has && !protocol && [line hasPrefix:@"-"] && ![name hasPrefix:@"@"]) has = [[cls alloc] respondsToSelector:sel];
                if (!has) { printf("no call: %c[%s %s]\n", [line characterAtIndex:0], name.UTF8String, [parts[i] UTF8String]); missing++; }
            }
        }
        char symbol[1024];
        while (scanf("%1023s", symbol) == 1) {
            const char *name = symbol[0] == '_' ? symbol + 1 : symbol;
            symbols++;
            if (!dlsym(RTLD_DEFAULT, name)) { printf("no symbol: %s\n", name); missing++; }
        }
        printf("macOS %s: %d calls and %d symbols looked up, %d missing\n",
               [[NSProcessInfo processInfo] operatingSystemVersionString].UTF8String, calls, symbols, missing);
        return missing != 0;
    }
}
