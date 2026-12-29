// SPDX-License-Identifier: MIT
// Personal IPA-only compatibility. No account data is inspected or copied.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *const kProbeService = @"com.ttlongdl.f4ckingshoppingyt.keychain-probe";
static NSString *const kMarker = @"F4ckingShoppingYT_IPA_KEYCHAIN_V1";

// Ask Security.framework which group a new, unique, non-secret item belongs to.
// Delete exactly this probe, never an existing account or service.
static NSString *ProbeGroup(NSString *requestedGroup, OSStatus *statusOut) {
    NSMutableDictionary *identity = [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kProbeService,
        (__bridge id)kSecAttrAccount: NSUUID.UUID.UUIDString
    } mutableCopy];
    if (requestedGroup) identity[(__bridge id)kSecAttrAccessGroup] = requestedGroup;
    NSMutableDictionary *add = [identity mutableCopy];
    add[(__bridge id)kSecValueData] = [@"probe" dataUsingEncoding:NSUTF8StringEncoding];
    add[(__bridge id)kSecReturnAttributes] = @YES;
    CFTypeRef raw = NULL;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)add, &raw);
    id attributes = CFBridgingRelease(raw);
    if (statusOut) *statusOut = status;
    if (status != errSecSuccess) return nil;
    id value = [attributes isKindOfClass:NSDictionary.class]
        ? attributes[(__bridge id)kSecAttrAccessGroup] : nil;
    NSString *group = [value isKindOfClass:NSString.class] ? value : nil;
    if (group.length) identity[(__bridge id)kSecAttrAccessGroup] = group;
    OSStatus deleted = SecItemDelete((__bridge CFDictionaryRef)identity);
    if (deleted != errSecSuccess && deleted != errSecItemNotFound) {
        NSLog(@"[%@] probe cleanup failed (%d); using original behavior", kMarker, (int)deleted);
        return nil;
    }
    return group;
}

static NSString *AppSpecificGroup(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    static NSString *cached;
    static NSUInteger attempts;
    static NSTimeInterval lastAttempt;
    @synchronized (lock) {
        if (cached) return cached;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (attempts >= 4 || (attempts && now - lastAttempt < 1.0)) return nil;
        ++attempts;
        lastAttempt = now;
        OSStatus defaultStatus = errSecSuccess;
        NSString *actual = ProbeGroup(nil, &defaultStatus);
        NSString *team = [[actual componentsSeparatedByString:@"."] firstObject];
        NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"] invertedSet];
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        if (team.length == 10 && ![team isEqualToString:@"EQHXZ8M8AV"] &&
            [team rangeOfCharacterFromSet:invalid].location == NSNotFound &&
            [bundleID isEqualToString:@"com.google.ios.youtube"]) {
            NSString *expected = [NSString stringWithFormat:@"%@.%@", team, bundleID];
            // Never point account data at a wildcard/shared group. Explicitly
            // validate that this signing identity can actually use its own group.
            OSStatus explicitStatus = errSecSuccess;
            NSString *verified = [actual isEqualToString:expected] ? actual : ProbeGroup(expected, &explicitStatus);
            if ([verified isEqualToString:expected]) {
                cached = [expected copy];
                NSLog(@"[%@] app-specific keychain group verified", kMarker);
                return cached;
            }
            NSLog(@"[%@] app-specific group unavailable (%d)", kMarker, (int)explicitStatus);
        } else {
            NSLog(@"[%@] default group probe unavailable or unexpected (%d)", kMarker, (int)defaultStatus);
        }
        return nil;
    }
}

static BOOL InstallClassMethod(Class cls, SEL sel) {
    if (!cls) return NO;
    Class meta = object_getClass(cls);
    Method method = class_getClassMethod(cls, sel);
    if (!meta || !method) return NO;
    const char *types = method_getTypeEncoding(method);
    if (!types) return NO;
    NSMethodSignature *sig = nil;
    @try { sig = [NSMethodSignature signatureWithObjCTypes:types]; }
    @catch (__unused NSException *exception) { return NO; }
    if (sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@' ||
        sig.methodReturnType[1] == '?') return NO;
    IMP original = method_getImplementation(method);
    if (!original) return NO;
    id (^replacement)(id) = ^id(id receiver) {
        NSString *allowed = AppSpecificGroup();
        if (allowed) return allowed;
        // If signing cannot supply an app-scoped group, retain upstream behavior.
        return ((id (*)(id, SEL))original)(receiver, sel);
    };
    IMP imp = imp_implementationWithBlock(replacement);
    if (!imp) return NO;
    if (!class_addMethod(meta, sel, imp, types)) class_replaceMethod(meta, sel, imp, types);
    return YES;
}

static void InstallLoginHooks(void) {
    static NSMutableSet<NSString *> *installed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ installed = [NSMutableSet new]; });
    @synchronized (installed) {
        for (NSString *name in @[@"SSOKeychainHelper", @"SSOKeychainCore"]) {
            Class cls = NSClassFromString(name);
            for (NSString *selector in @[@"accessGroup", @"sharedAccessGroup"]) {
                NSString *key = [NSString stringWithFormat:@"%@/%@", name, selector];
                if ([installed containsObject:key]) continue;
                if (InstallClassMethod(cls, NSSelectorFromString(selector))) {
                    [installed addObject:key];
                    NSLog(@"[%@] installed %@", kMarker, key);
                }
            }
        }
    }
}

__attribute__((constructor)) static void InitIPASideloadLogin(void) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        if (![bundle.bundlePath.pathExtension isEqualToString:@"app"] ||
            ![bundle.bundleIdentifier isEqualToString:@"com.google.ios.youtube"] ||
            ![[bundle objectForInfoDictionaryKey:@"CFBundleExecutable"] isEqualToString:@"YouTube"]) return;
        Dl_info info = {};
        if (!dladdr((const void *)&InitIPASideloadLogin, &info) || !info.dli_fname) return;
        NSString *image = [[NSString stringWithUTF8String:info.dli_fname] stringByResolvingSymlinksInPath];
        NSString *frameworks = [[bundle.bundlePath stringByAppendingPathComponent:@"Frameworks"] stringByResolvingSymlinksInPath];
        if (![image isEqualToString:[frameworks stringByAppendingPathComponent:@"F4ckingShoppingYT.dylib"]]) return;
        InstallLoginHooks();
        for (NSNumber *delay in @[@1, @3, @8]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ InstallLoginHooks(); });
        }
    }
}
