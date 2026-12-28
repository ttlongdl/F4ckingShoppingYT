#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// Each replacement factory captures its own original IMP and selector.
// Signature is a compact list of ObjC types (return, self, _cmd, arguments).
typedef IMP (^FSReplacementFactory)(IMP original, SEL selector);
BOOL FSInstallHook(NSString *className, NSString *selectorName,
                   NSArray<NSString *> *signature, FSReplacementFactory factory);
NSUInteger FSInstalledHookCount(void);
