// SPDX-License-Identifier: MIT
// Personal IPA-only compatibility. No account data is inspected or copied.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *const kProbeService = @"com.ttlongdl.f4ckingshoppingyt.keychain-probe";
static NSString *const kMarker = @"F4ckingShoppingYT_IPA_KEYCHAIN_V2";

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
    // Keep the original query scope: a wildcard returned by the default probe
    // is not necessarily accepted when explicitly supplied to Security.
    // The random service/account pair identifies only our disposable item.
    // For an explicit candidate, identity already contains that exact group.
    OSStatus readStatus = errSecSuccess;
    BOOL readMatches = YES;
    if (requestedGroup) {
        NSMutableDictionary *query = [identity mutableCopy];
        query[(__bridge id)kSecReturnData] = @YES;
        CFTypeRef readRaw = NULL;
        readStatus = SecItemCopyMatching((__bridge CFDictionaryRef)query, &readRaw);
        id readData = CFBridgingRelease(readRaw);
        readMatches = readStatus == errSecSuccess &&
            [readData isKindOfClass:NSData.class] &&
            [readData isEqualToData:[@"probe" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    OSStatus deleted = SecItemDelete((__bridge CFDictionaryRef)identity);
    if (deleted != errSecSuccess && deleted != errSecItemNotFound) {
        NSLog(@"[%@] probe cleanup failed (%d); using original behavior", kMarker, (int)deleted);
        return nil;
    }
    if (!readMatches) {
        if (statusOut) *statusOut = readStatus;
        NSLog(@"[%@] explicit probe read verification failed (%d)", kMarker, (int)readStatus);
        return nil;
    }
    return group;
}

// Read only the current process's signing entitlement. SecTask is resolved
// dynamically because availability varies across iOS signing environments.
static NSString *SignedApplicationID(void) {
    using CreateTask = CFTypeRef (*)(CFAllocatorRef);
    using CopyEntitlement = CFTypeRef (*)(CFTypeRef, CFStringRef, CFErrorRef *);
    auto create = reinterpret_cast<CreateTask>(dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf"));
    auto copy = reinterpret_cast<CopyEntitlement>(dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement"));
    if (!create || !copy) return nil;
    CFTypeRef task = create(kCFAllocatorDefault);
    if (!task) return nil;
    CFTypeRef raw = copy(task, CFSTR("application-identifier"), nullptr);
    CFRelease(task);
    id value = CFBridgingRelease(raw);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

// Never use wildcard groups, Google-owned groups or unrelated/shared groups.
static BOOL IsAppSpecificGroup(NSString *group, NSString *bundleID) {
    if (!group.length || !bundleID.length || [group containsString:@"*"]) return NO;
    NSString *suffix = [@"." stringByAppendingString:bundleID];
    if (![group hasSuffix:suffix] || group.length != 10 + suffix.length) return NO;
    NSString *prefix = [group substringToIndex:10];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"] invertedSet];
    return ![prefix isEqualToString:@"EQHXZ8M8AV"] &&
        [prefix rangeOfCharacterFromSet:invalid].location == NSNotFound;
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

        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        NSString *signedID = SignedApplicationID();
        OSStatus defaultStatus = errSecSuccess;
        NSString *actual = ProbeGroup(nil, &defaultStatus);
        BOOL signedSpecific = IsAppSpecificGroup(signedID, bundleID);
        BOOL defaultSpecific = IsAppSpecificGroup(actual, bundleID);
        NSLog(@"[%@] entitlement app-specific=%d default app-specific=%d default wildcard=%d default status=%d",
              kMarker, signedSpecific, defaultSpecific, [actual containsString:@"*"], (int)defaultStatus);

        // Prefer the app identifier from the running signature; a default
        // group can have a different prefix or be a shared wildcard.
        // Don't substitute the default if it disagrees with a known App ID.
        NSString *candidate = signedSpecific ? signedID :
            (!signedID.length && defaultSpecific ? actual : nil);
        if (!candidate) {
            NSLog(@"[%@] no app-scoped signing group; original behavior retained", kMarker);
            return nil;
        }
        OSStatus status = errSecSuccess;
        NSString *verified = ProbeGroup(candidate, &status);
        if (![verified isEqualToString:candidate]) {
            NSLog(@"[%@] app-specific group unavailable (%d); original behavior retained", kMarker, (int)status);
            return nil;
        }
        cached = [candidate copy];
        NSLog(@"[%@] app-specific keychain group verified", kMarker);
        return cached;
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
