// Shopping identifiers and hook targets adapted from YTKACE v1.3.2.
// Copyright (c) 2026 YTKACE contributors. MIT; see LICENSE and THIRD_PARTY_NOTICES.md.
#import "ShoppingHooks.h"
#import "HookRuntime.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static id ObjectValue(id object, NSString *key) {
    if (!object || !key.length) return nil;
    @try {
        SEL sel = NSSelectorFromString(key);
        // KVC boxes scalars; never call a private scalar getter as an object IMP.
        if (![object respondsToSelector:sel]) return nil;
        NSMethodSignature *sig = [object methodSignatureForSelector:sel];
        if (sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
        return ((id (*)(id, SEL))objc_msgSend)(object, sel);
    } @catch (__unused NSException *exception) { return nil; }
}
static BOOL BoolValue(id object, NSString *key, BOOL *available) {
    if (available) *available = NO;
    if (!object) return NO;
    @try {
        SEL sel = NSSelectorFromString(key);
        if (![object respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [object methodSignatureForSelector:sel];
        const char *type = sig.methodReturnType;
        if (!sig || sig.numberOfArguments != 2 || !type ||
            (strcmp(type, @encode(BOOL)) && strcmp(type, "c"))) return NO;
        BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(object, sel);
        if (available) *available = YES;
        return value;
    } @catch (__unused NSException *exception) { return NO; }
}
static NSString *Token(id value) {
    return [value isKindOfClass:NSString.class] ? [value lowercaseString] : @"";
}
static BOOL HasAny(NSString *token, NSArray<NSString *> *markers) {
    for (NSString *marker in markers)
        if ([token containsString:marker]) return YES;
    return NO;
}
static BOOL ProductIdentifier(id value) {
    NSString *s = Token(value);
    return [s isEqualToString:@"player_overlay_product_in_video"] ||
           ([s containsString:@"player_overlay"] &&
            HasAny(s, @[@"product_in_video", @"products_in_video", @"shopping"]));
}
static BOOL TimelyIdentifier(id value) {
    NSString *s = Token(value);
    return [s containsString:@"player_overlay"] && [s containsString:@"timely_shelf"];
}
static BOOL HasObjectField(id object, NSString *key) {
    NSString *hasKey = [NSString stringWithFormat:@"has%@%@",
                       [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]];
    BOOL available = NO;
    BOOL present = BoolValue(object, hasKey, &available);
    // Protobuf getters may return default objects even when the field is absent.
    if (available) return present;
    id value = ObjectValue(object, key);
    if (!value || value == NSNull.null) return NO;
    if ([value isKindOfClass:NSArray.class]) return [(NSArray *)value count] > 0;
    if ([value isKindOfClass:NSDictionary.class]) return [(NSDictionary *)value count] > 0;
    if ([value isKindOfClass:NSString.class]) return [(NSString *)value length] > 0;
    if ([value isKindOfClass:NSData.class]) return [(NSData *)value length] > 0;
    return YES;
}
static BOOL ProductPayload(id object) {
    if (!object || [object isKindOfClass:UIView.class]) return NO;
    for (NSString *key in @[@"productsInVideoOverlayRenderer", @"productsInVideoEntity",
                            @"productsInVideoEntityModel", @"productCard", @"infoCardProduct"]) {
        if (HasObjectField(object, key)) return YES;
    }
    return HasAny(Token(NSStringFromClass([object class])),
                  @[@"productsinvideo", @"productinvideo", @"infocardproduct"]);
}
static BOOL ShoppingPayload(id object) {
    if (!object || [object isKindOfClass:UIView.class]) return NO;
    if (ProductPayload(object)) return YES;
    for (NSString *key in @[@"taggedProducts", @"creatorProduct", @"shoppingData"])
        if (HasObjectField(object, key)) return YES;
    if (HasAny(Token(NSStringFromClass([object class])),
               @[@"shopping", @"taggedproduct", @"creatorproduct", @"merchandise"])) return YES;
    return HasAny(Token(ObjectValue(object, @"elementIdentifier")), @[@"shopping_timely_shelf"]) ||
           HasAny(Token(ObjectValue(object, @"overlayIdentifier")), @[@"shopping_timely_shelf"]);
}
static BOOL HasShoppingMarker(id object) {
    id data = ObjectValue(object, @"data");
    if (![data isKindOfClass:NSData.class] || [data length] == 0 ||
        [data length] > 4 * 1024 * 1024) return NO;
    static NSData *marker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ marker = [@"shopping_timely_shelf" dataUsingEncoding:NSUTF8StringEncoding]; });
    return [data rangeOfData:marker options:0 range:NSMakeRange(0, [data length])].location != NSNotFound;
}
BOOL FSIsShoppingOverlay(id overlay) {
    if (!overlay || [overlay isKindOfClass:UIView.class]) return NO;
    id renderer = ObjectValue(overlay, @"renderer");
    if (renderer == overlay) renderer = nil;
    id identifier = ObjectValue(overlay, @"overlayIdentifier");
    id rendererID = ObjectValue(renderer, @"overlayIdentifier");
    if (ProductIdentifier(identifier) || ProductIdentifier(rendererID) ||
        ProductPayload(overlay) || ProductPayload(renderer)) return YES;
    if (!TimelyIdentifier(identifier) && !TimelyIdentifier(rendererID)) return NO;
    id elements = ObjectValue(ObjectValue(overlay, @"elementsOverlayViewController"), @"renderer");
    return ShoppingPayload(overlay) || ShoppingPayload(renderer) ||
           HasShoppingMarker(elements) || HasShoppingMarker(renderer);
}

// Only exact localized button labels or strong structural shopping identifiers.
// Never use the bare word "product", "tagged", or generic text as a substring.
static BOOL ShoppingLabel(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *label = [Token(value) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [@[@"xem sản phẩm", @"view products", @"view product", @"shop products",
              @"see products", @"see product"] containsObject:label];
}
BOOL FSIsShoppingView(UIView *view) {
    if (!view) return NO;
    NSString *ident = Token(view.accessibilityIdentifier);
    if ([ident hasPrefix:@"id.player."] || [ident hasPrefix:@"id.autoplay."] ||
        [ident hasPrefix:@"id.mdx."]) return NO;
    NSString *structural = [NSString stringWithFormat:@"%@ %@", Token(NSStringFromClass(view.class)), ident];
    if (HasAny(structural, @[@"product_in_video", @"products_in_video", @"tagged_product",
                             @"creator_product", @"shopping_timely_shelf", @"shoppingpill",
                             @"productpill", @"productcard", @"productsinvideo"])) return YES;
    if (ShoppingLabel(view.accessibilityLabel)) return YES;
    if ([view isKindOfClass:UIButton.class]) return ShoppingLabel(((UIButton *)view).currentTitle);
    if ([view isKindOfClass:UILabel.class]) return ShoppingLabel(((UILabel *)view).text);
    return NO;
}
static char SavedStateKey;
static char ModelHiddenKey;
static void SetShoppingHidden(UIView *view, BOOL hide) {
    if (!view || !NSThread.isMainThread) return;
    NSArray<NSNumber *> *saved = objc_getAssociatedObject(view, &SavedStateKey);
    if (hide) {
        if (!saved) {
            objc_setAssociatedObject(view, &SavedStateKey,
                @[@(view.hidden), @(view.userInteractionEnabled), @(view.accessibilityElementsHidden)],
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!view.hidden) view.hidden = YES;
        if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
        if (!view.accessibilityElementsHidden) view.accessibilityElementsHidden = YES;
    } else if (saved) {
        objc_setAssociatedObject(view, &SavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = saved[0].boolValue;
        view.userInteractionEnabled = saved[1].boolValue;
        view.accessibilityElementsHidden = saved[2].boolValue;
    }
}
static void Sweep(UIView *root) {
    if (!root || !NSThread.isMainThread) return;
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (pending.count && visited++ < 1200) {
        UIView *view = pending.lastObject;
        [pending removeLastObject];
        BOOL matched = FSIsShoppingView(view) || [objc_getAssociatedObject(view, &ModelHiddenKey) boolValue];
        // Root must be the player's actual overlay or a newly inserted subtree.
        SetShoppingHidden(view, matched);
        if (!matched) [pending addObjectsFromArray:view.subviews];
    }
}
static BOOL ActiveShopping(id manager) {
    // Positive evidence of the active shelf only. Never collapse generic timely shelves.
    id active = ObjectValue(manager, @"activeTimelyShelfOverlay");
    return FSIsShoppingOverlay(active);
}
static id ManagerForOwner(id owner) {
    id manager = ObjectValue(owner, @"timelyShelfStateManager");
    return manager ?: ObjectValue(ObjectValue(owner, @"delegate"), @"timelyShelfStateManager");
}
static BOOL ShoppingPanel(id command) {
    if (!command) return NO;
    @try {
        NSString *s = Token([command description]);
        return HasAny(s, @[@"paproduct_list", @"shopping_panel"]);
    } @catch (__unused NSException *exception) { return NO; }
}
static void InstallOverlayEvent(NSString *cls, NSString *selector) {
    FSInstallHook(cls, selector, @[@"v", @"@", @":", @"@", @"@"], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^(id receiver, id provider, id overlay) {
            if (!FSIsShoppingOverlay(overlay))
                ((void (*)(id, SEL, id, id))original)(receiver, sel, provider, overlay);
        });
    });
}
void FSInstallShoppingHooks(void) {
    FSInstallHook(@"YTIPlayerOverlayRenderer", @"hasProductsInVideoOverlayRenderer",
                  @[@"bool", @"@", @":"], ^IMP(__unused IMP original, __unused SEL sel) {
        return imp_implementationWithBlock(^BOOL(__unused id receiver) { return NO; });
    });
    FSInstallHook(@"YTIPlayerOverlayRenderer", @"productsInVideoOverlayRenderer",
                  @[@"@", @"@", @":"], ^IMP(__unused IMP original, __unused SEL sel) {
        return imp_implementationWithBlock(^id(__unused id receiver) { return nil; });
    });
    InstallOverlayEvent(@"YTMainAppVideoPlayerOverlayViewController", @"playerOverlayProvider:didUpdateContentForPlayerOverlay:");
    InstallOverlayEvent(@"YTTimelyShelfStateManager", @"playerOverlayProvider:didInsertPlayerOverlay:");
    InstallOverlayEvent(@"YTTimelyShelfStateManager", @"playerOverlayProvider:didUpdateContentForPlayerOverlay:");
    FSInstallHook(@"YTTimelyShelfStateManager", @"updateTimelyShelfOverlay:",
                  @[@"v", @"@", @":", @"@"], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^(id receiver, id overlay) {
            if (!FSIsShoppingOverlay(overlay))
                ((void (*)(id, SEL, id))original)(receiver, sel, overlay);
        });
    });
    FSInstallHook(@"YTTimelyShelfStateManager", @"updateTimelyShelfState:",
                  @[@"v", @"@", @":", [NSString stringWithUTF8String:@encode(NSInteger)]], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^(id receiver, NSInteger state) {
            // Hidden enum value observed in YTKACE v1.3.2.
            ((void (*)(id, SEL, NSInteger))original)(receiver, sel, ActiveShopping(receiver) ? 2 : state);
        });
    });
    FSInstallHook(@"YTMainAppVideoPlayerOverlayView", @"setTimelyShelfFrame:fromOverlayBounds:",
                  @[@"v", @"@", @":", @"@", [NSString stringWithUTF8String:@encode(CGRect)]], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^(id receiver, id shelf, CGRect bounds) {
            if (NSThread.isMainThread) {
                id view = ObjectValue(shelf, @"overlayView");
                if ([view isKindOfClass:UIView.class] && FSIsShoppingOverlay(shelf)) {
                    objc_setAssociatedObject(view, &ModelHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    SetShoppingHidden(view, YES);
                    if (!CGRectEqualToRect(((UIView *)view).frame, CGRectZero)) ((UIView *)view).frame = CGRectZero;
                    return;
                }
                if ([view isKindOfClass:UIView.class] && objc_getAssociatedObject(view, &ModelHiddenKey)) {
                    objc_setAssociatedObject(view, &ModelHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    SetShoppingHidden(view, NO);
                }
            }
            ((void (*)(id, SEL, id, CGRect))original)(receiver, sel, shelf, bounds);
        });
    });
    for (NSString *cls in @[@"YTMainAppVideoPlayerOverlayViewController", @"YTPlayerBarController", @"YTPlayerBarLayoutInput"]) {
        FSInstallHook(cls, @"timelyShelfHeight", @[[NSString stringWithUTF8String:@encode(CGFloat)], @"@", @":"],
                      ^IMP(IMP original, SEL sel) {
            return imp_implementationWithBlock(^CGFloat(id receiver) {
                return ActiveShopping(ManagerForOwner(receiver)) ? 0.0 : ((CGFloat (*)(id, SEL))original)(receiver, sel);
            });
        });
    }
    for (NSString *cls in @[@"YTMainAppControlsOverlayView", @"YTMainAppVideoPlayerOverlayView"]) {
        FSInstallHook(cls, @"didAddSubview:", @[@"v", @"@", @":", @"@"], ^IMP(IMP original, SEL sel) {
            return imp_implementationWithBlock(^(UIView *receiver, UIView *subview) {
                ((void (*)(id, SEL, id))original)(receiver, sel, subview);
                Sweep(subview);
            });
        });
    }
    FSInstallHook(@"YTMainAppVideoPlayerOverlayView", @"layoutSubviews",
                  @[@"v", @"@", @":"], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^(UIView *receiver) {
            ((void (*)(id, SEL))original)(receiver, sel);
            if (NSThread.isMainThread) for (UIView *child in receiver.subviews) Sweep(child);
        });
    });
    FSInstallHook(@"YTEngagementPanelViewControllerManager",
                  @"createNavigationControllerWithRootShowCommand:parentResponder:delegate:",
                  @[@"@", @"@", @":", @"@", @"@", @"@"], ^IMP(IMP original, SEL sel) {
        return imp_implementationWithBlock(^id(id receiver, id command, id parent, id delegate) {
            if (ShoppingPanel(command)) return nil;
            return ((id (*)(id, SEL, id, id, id))original)(receiver, sel, command, parent, delegate);
        });
    });
}
