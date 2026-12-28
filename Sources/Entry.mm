#import "ShoppingHooks.h"
#import "HookRuntime.h"

static void Install(void) {
    NSUInteger before = FSInstalledHookCount();
    FSInstallShoppingHooks();
    NSUInteger after = FSInstalledHookCount();
    if (after != before || before == 0)
        NSLog(@"[F4ckingShoppingYT 0.1.0] Installed %lu shopping hooks", (unsigned long)after);
}
__attribute__((constructor)) static void Entry(void) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *executable = [bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
        // Allow a re-signed YouTube clone, but never load into an app extension.
        if (![bundle.bundlePath.pathExtension isEqualToString:@"app"]) return;
        if (![bundle.bundleIdentifier isEqualToString:@"com.google.ios.youtube"] &&
            ![executable isEqualToString:@"YouTube"]) return;
        Install();
        // Bounded retry for classes loaded after the dylib. No perpetual timer.
        for (NSNumber *delay in @[@1, @3, @8])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ Install(); });
    }
}
