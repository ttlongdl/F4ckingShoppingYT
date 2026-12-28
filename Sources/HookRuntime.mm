#import "HookRuntime.h"
#import <string.h>

static NSMutableSet<NSString *> *Installed(void) {
    static NSMutableSet<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = [NSMutableSet new]; });
    return keys;
}

static const char *Unqualified(const char *type) {
    while (*type && strchr("rnNoORV", *type)) ++type;
    return type;
}
static BOOL Matches(const char *actual, NSString *expected) {
    actual = Unqualified(actual);
    if ([expected isEqualToString:@"bool"])
        return strcmp(actual, @encode(BOOL)) == 0 || strcmp(actual, "c") == 0;
    if ([expected isEqualToString:@"@"])
        return actual[0] == '@' && actual[1] != '?';
    return strcmp(actual, expected.UTF8String) == 0;
}

BOOL FSInstallHook(NSString *className, NSString *selectorName,
                   NSArray<NSString *> *signature, FSReplacementFactory factory) {
    Class cls = NSClassFromString(className);
    if (!cls || !factory || signature.count < 3) return NO;
    SEL sel = NSSelectorFromString(selectorName);
    NSString *key = [NSString stringWithFormat:@"%@/%@", className, selectorName];
    @synchronized (Installed()) {
        if ([Installed() containsObject:key]) return YES;
        Method method = class_getInstanceMethod(cls, sel);
        if (!method) return NO;
        const char *types = method_getTypeEncoding(method);
        if (!types) return NO;
        @try {
            NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:types];
            if (sig.numberOfArguments + 1 != signature.count ||
                !Matches(sig.methodReturnType, signature[0])) return NO;
            for (NSUInteger i = 0; i < sig.numberOfArguments; ++i) {
                if (!Matches([sig getArgumentTypeAtIndex:i], signature[i + 1])) return NO;
            }
        } @catch (__unused NSException *exception) { return NO; }
        IMP original = method_getImplementation(method);
        if (!original) return NO;
        IMP replacement = factory(original, sel);
        if (!replacement) return NO;
        // Add a local override for inherited selectors; never edit a superclass's
        // method just because a subclass inherited it.
        if (!class_addMethod(cls, sel, replacement, types)) {
            class_replaceMethod(cls, sel, replacement, types);
        }
        [Installed() addObject:key];
        return YES;
    }
}
NSUInteger FSInstalledHookCount(void) {
    @synchronized (Installed()) { return Installed().count; }
}
