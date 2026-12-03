#import "skylight_bridge.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <objc/message.h>
#import <stdlib.h>
#import <string.h>

static NSString *const kSkyLightPath =
    @"/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight";
static NSString *const kWindowManagementPath =
    @"/System/Library/PrivateFrameworks/WindowManagement.framework/Versions/A/WindowManagement";
static const char *const kPerformSymbol =
    "__ZL54SLSPerformAsynchronousBridgedWindowManagementOperationP47SLSAsynchronousBridgedWindowManagementOperation";

typedef int CGSConnectionID;

// Resolved SkyLight function pointers
static CGSConnectionID (*sMainConnectionID)(void) = NULL;
static CFArrayRef (*sCopyManagedDisplaySpaces)(CGSConnectionID) = NULL;
static CFStringRef (*sCopyActiveMenuBarDisplayIdentifier)(CGSConnectionID) = NULL;
static uint64_t (*sGetActiveSpace)(CGSConnectionID) = NULL;
static bool (*sIsSymbolicHotKeyEnabled)(int) = NULL;
static int (*sGetSymbolicHotKeyValue)(int, uint16_t *, uint16_t *, uint64_t *) = NULL;
static const char *(*sSymbolicHotKeyName)(int) = NULL;
static bool (*sIsEventMatchingSymbolicHotKey)(CGSConnectionID, CGEventRef, int) = NULL;
static CFArrayRef (*sCopySpacesForWindows)(CGSConnectionID, int, CFArrayRef) = NULL;
static CFTypeRef (*sWindowQueryWindows)(CGSConnectionID, CFArrayRef, int) = NULL;
static CFTypeRef (*sWindowQueryResultCopyWindows)(CFTypeRef) = NULL;
static bool (*sWindowIteratorAdvance)(CFTypeRef) = NULL;
static uint32_t (*sWindowIteratorGetWindowID)(CFTypeRef) = NULL;
static uint64_t (*sWindowIteratorGetAttributes)(CFTypeRef) = NULL;
static int (*sNewTransition)(CGSConnectionID, const void *, int *) = NULL;
static int (*sInvokeTransition)(CGSConnectionID, int, float) = NULL;
static int (*sReleaseTransition)(CGSConnectionID, int) = NULL;
static int (*sSetSessionWorkspacePreferences)(CGSConnectionID, CFDictionaryRef) = NULL;
static CFStringRef *sSwitchOnAppActivationKey = NULL;
static void (*sPerform)(id) = NULL;

static BOOL sLoaded = NO;
static NSString *sLoadError = nil;

// Runtime configuration & callbacks (mutated on main queue)
static SGConfig sConfig = {
    .style = 0,
    .easing = 0,
    .duration_ms = 210,
    .zoom_depth = 0.10,
    .gap_px = 36.0,
    .depth_fade = 0.40,
    .wrap_around = false,
    .crossfade_on_reduce_motion = false,
    .enable_arrow_hotkeys = true,
    .enable_number_hotkeys = true,
    .modifier_mask = controlKey,
    .enable_trackpad_swipes = true,
    .follow_app_activation = false,
    .desktop_only_numbering = false,
};

static SGSpaceChangedCallback sOnSpaceChanged = NULL;
static SGTapStatusCallback sOnTapStatus = NULL;

// Pending target space (accounts for asynchronous WindowServer updates)
static NSString *sPendingDisplay = nil;
static uint64_t sPendingSpace = 0;
static CFTimeInterval sPendingUntil = 0;

// Active animation state (main queue only)
@class SGDisplayLinkDriver;
static CADisplayLink *sDisplayLink = nil;
static SGDisplayLinkDriver *sDisplayLinkDriver = nil;
static dispatch_source_t sAnimTimer = nil;
static uint64_t sAnimOldSpace = 0;
static uint64_t sAnimNewSpace = 0;
static BOOL sAnimUsesAlpha = NO;
static NSArray<NSNumber *> *sAnimHideSpaces = nil;
static NSString *sAnimDisplay = nil;
static CFTimeInterval sAnimStartTime = 0;
static double sAnimDurationSec = 0;
static SGMotionParams sAnimParams;

// Carbon hotkeys state (main queue only)
static EventHandlerRef sHotKeyHandler = NULL;
static EventHotKeyRef sHotKeyRefs[16];
static uint32_t sHotKeyCount = 0;

// Trackpad swipe CGEventTap state (main queue only)
static CFMachPortRef sEventTap = NULL;
static CFRunLoopSourceRef sEventTapSource = NULL;
static BOOL sSwipeTracking = NO;
static BOOL sSwipeHasSwitched = NO;
static BOOL sPassesEndedWithoutMotion = NO;
static dispatch_source_t sTapWatchdog = nil;

// Workspace observers
static id sSpaceObserver = nil;
static id sAppActivateObserver = nil;

static void *FindLocalSymbol(NSString *imagePath, const char *name) {
    for (uint32_t i = 0; i < _dyld_image_count(); ++i) {
        const char *imageName = _dyld_get_image_name(i);
        if (!imageName || strcmp(imageName, imagePath.fileSystemRepresentation) != 0) continue;

        const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(i);
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        const struct segment_command_64 *linkedit = NULL;
        const struct symtab_command *symtab = NULL;

        const uint8_t *cursor = (const uint8_t *)(header + 1);
        for (uint32_t c = 0; c < header->ncmds; ++c) {
            const struct load_command *command = (const struct load_command *)cursor;
            if (command->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *segment = (const struct segment_command_64 *)command;
                if (strcmp(segment->segname, SEG_LINKEDIT) == 0) linkedit = segment;
            } else if (command->cmd == LC_SYMTAB) {
                symtab = (const struct symtab_command *)command;
            }
            cursor += command->cmdsize;
        }
        if (!linkedit || !symtab) return NULL;

        uintptr_t base = linkedit->vmaddr - linkedit->fileoff + (uintptr_t)slide;
        const struct nlist_64 *symbols = (const struct nlist_64 *)(base + symtab->symoff);
        const char *strings = (const char *)(base + symtab->stroff);
        for (uint32_t s = 0; s < symtab->nsyms; ++s) {
            if (strcmp(strings + symbols[s].n_un.n_strx, name) == 0) {
                return (void *)(symbols[s].n_value + (uintptr_t)slide);
            }
        }
        return NULL;
    }
    return NULL;
}

static void RunOnMainSync(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

static char *CopyJSONString(id obj) {
    if (!obj) return strdup("null");
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:&err];
    if (!data || err) return strdup("null");
    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return strdup(str ? str.UTF8String : "null");
}

// --- Bridged SkyLight Operations ---

static BOOL PerformSpacesOp(NSString *className, NSArray<NSNumber *> *spaces) {
    if (!sLoaded || spaces.count == 0) return NO;
    Class cls = NSClassFromString(className);
    if (!cls) return NO;
    id op = ((id (*)(id, SEL, id))objc_msgSend)([cls alloc], sel_registerName("initWithSpaces:"), spaces);
    if (!op) return NO;
    sPerform(op);
    return YES;
}

static void ShowSpaces(NSArray<NSNumber *> *spaces) {
    PerformSpacesOp(@"SLSBridgedShowSpacesOperation", spaces);
}

static void HideSpaces(NSArray<NSNumber *> *spaces) {
    PerformSpacesOp(@"SLSBridgedHideSpacesOperation", spaces);
}

static void SetCurrentSpace(NSString *display, uint64_t space) {
    if (!sLoaded || !display) return;
    Class cls = NSClassFromString(@"SLSBridgedManagedDisplaySetCurrentSpaceOperation");
    if (!cls) return;
    id op = ((id (*)(id, SEL, id, uint64_t))objc_msgSend)(
        [cls alloc], sel_registerName("initWithDisplayIdentifier:spaceID:"), display, space);
    if (op) sPerform(op);
}

static void SetSpaceTransform(uint64_t space, CGAffineTransform transform) {
    if (!sLoaded || space == 0) return;
    Class cls = NSClassFromString(@"SLSBridgedSpaceSetTransformOperation");
    if (!cls) return;
    id op = ((id (*)(id, SEL, uint64_t, CGAffineTransform, unsigned))objc_msgSend)(
        [cls alloc], sel_registerName("initWithSpaceID:transform:options:"), space, transform, 0u);
    if (op) sPerform(op);
}

static void SetSpaceAlpha(uint64_t space, float alpha) {
    if (!sLoaded || space == 0) return;
    Class cls = NSClassFromString(@"SLSBridgedSpaceSetAlphaOperation");
    if (!cls) return;
    id op = ((id (*)(id, SEL, uint64_t, float))objc_msgSend)(
        [cls alloc], sel_registerName("initWithSpaceID:alpha:"), space, alpha);
    if (op) sPerform(op);
}

static CGDirectDisplayID DisplayIDForIdentifier(NSString *displayIdentifier) {
    CGDirectDisplayID displays[16];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(16, displays, &count) == kCGErrorSuccess) {
        for (uint32_t i = 0; i < count; ++i) {
            CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(displays[i]);
            if (!uuid) continue;
            NSString *ident = CFBridgingRelease(CFUUIDCreateString(NULL, uuid));
            CFRelease(uuid);
            if ([ident caseInsensitiveCompare:displayIdentifier] == NSOrderedSame) {
                return displays[i];
            }
        }
    }
    return CGMainDisplayID();
}

static CGRect DisplayBoundsForIdentifier(NSString *displayIdentifier) {
    return CGDisplayBounds(DisplayIDForIdentifier(displayIdentifier));
}

static NSScreen *ScreenForDisplayIdentifier(NSString *displayIdentifier) {
    CGDirectDisplayID targetID = DisplayIDForIdentifier(displayIdentifier);
    for (NSScreen *screen in NSScreen.screens) {
        NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
        if (num && num.unsignedIntValue == targetID) {
            return screen;
        }
    }
    return NSScreen.mainScreen ?: NSScreen.screens.firstObject;
}

// --- Display / Space parsing ---

static NSArray<NSDictionary *> *FetchManagedDisplaySpaces(void) {
    if (!sLoaded || !sCopyManagedDisplaySpaces || !sMainConnectionID) return @[];
    CFArrayRef raw = sCopyManagedDisplaySpaces(sMainConnectionID());
    return raw ? CFBridgingRelease(raw) : @[];
}

static NSString *FetchActiveMenuBarDisplay(void) {
    if (!sLoaded || !sCopyActiveMenuBarDisplayIdentifier || !sMainConnectionID) return nil;
    CFStringRef raw = sCopyActiveMenuBarDisplayIdentifier(sMainConnectionID());
    return raw ? CFBridgingRelease(raw) : nil;
}

static NSDictionary *FindDisplayEntry(NSArray<NSDictionary *> *all, NSString *preferredId) {
    if (all.count == 0) return nil;
    if (preferredId) {
        for (NSDictionary *entry in all) {
            NSString *ident = entry[@"Display Identifier"];
            if (ident && [ident isEqualToString:preferredId]) return entry;
        }
    }
    return all.firstObject;
}

static uint64_t CurrentSpaceForDisplayEntry(NSDictionary *entry) {
    NSString *ident = entry[@"Display Identifier"];
    if (ident && sPendingDisplay && [ident isEqualToString:sPendingDisplay] &&
        CACurrentMediaTime() < sPendingUntil && sPendingSpace != 0) {
        return sPendingSpace;
    }
    NSDictionary *currentDict = entry[@"Current Space"];
    NSNumber *num = currentDict[@"id64"] ?: currentDict[@"ManagedSpaceID"];
    return num ? num.unsignedLongLongValue : 0;
}

static NSArray<NSDictionary *> *ParseSpacesList(NSDictionary *entry) {
    NSArray *rawSpaces = entry[@"Spaces"];
    if (![rawSpaces isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id item in rawSpaces) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *sp = (NSDictionary *)item;
        NSNumber *sid = sp[@"id64"] ?: sp[@"ManagedSpaceID"];
        if (!sid) continue;
        NSNumber *typeNum = sp[@"type"];
        int spType = typeNum ? typeNum.intValue : 0;
        // type 0 = regular desktop, type 4 = fullscreen app space
        NSString *uuid = [sp[@"uuid"] isKindOfClass:[NSString class]] ? sp[@"uuid"] : @"";
        [out addObject:@{
            @"id": sid,
            @"type": @(spType),
            @"isFullscreen": @((BOOL)(spType == 4)),
            @"uuid": uuid,
        }];
    }
    return out;
}

// --- Animation Engine (main queue only, hardware VSync via CADisplayLink) ---

static void FinishActiveAnimation(void) {
    if (sDisplayLink) {
        [sDisplayLink invalidate];
        sDisplayLink = nil;
    }
    if (sAnimTimer) {
        dispatch_source_cancel(sAnimTimer);
        sAnimTimer = nil;
    }
    if (sAnimOldSpace != 0 || sAnimNewSpace != 0) {
        if (sAnimHideSpaces.count > 0) {
            HideSpaces(sAnimHideSpaces);
        }
        if (sAnimOldSpace != 0) {
            SetSpaceTransform(sAnimOldSpace, CGAffineTransformIdentity);
            if (sAnimUsesAlpha) SetSpaceAlpha(sAnimOldSpace, 1.0f);
        }
        if (sAnimNewSpace != 0) {
            SetSpaceTransform(sAnimNewSpace, CGAffineTransformIdentity);
            if (sAnimUsesAlpha) SetSpaceAlpha(sAnimNewSpace, 1.0f);
        }
        sAnimOldSpace = 0;
        sAnimNewSpace = 0;
        sAnimUsesAlpha = NO;
        sAnimHideSpaces = nil;
        sAnimDisplay = nil;
    }
}

static void StepActiveAnimationAtTime(CFTimeInterval sampleTime) {
    if (sAnimOldSpace == 0 && sAnimNewSpace == 0) {
        FinishActiveAnimation();
        return;
    }
    double elapsed = sampleTime - sAnimStartTime;
    double progress = (sAnimDurationSec > 0.0) ? (elapsed / sAnimDurationSec) : 1.0;
    if (progress >= 1.0) {
        FinishActiveAnimation();
        if (sPendingDisplay) {
            sPendingUntil = CACurrentMediaTime() + 0.45;
        }
        return;
    }
    if (progress < 0.0) progress = 0.0;

    SGMotionFrame frame = sg_eval_transition(progress, &sAnimParams);
    CGAffineTransform tOld = CGAffineTransformMake(
        frame.old_a, frame.old_b, frame.old_c, frame.old_d, frame.old_tx, frame.old_ty);
    CGAffineTransform tNew = CGAffineTransformMake(
        frame.new_a, frame.new_b, frame.new_c, frame.new_d, frame.new_tx, frame.new_ty);
    SetSpaceTransform(sAnimOldSpace, tOld);
    SetSpaceTransform(sAnimNewSpace, tNew);
    if (sAnimUsesAlpha) {
        SetSpaceAlpha(sAnimOldSpace, frame.old_alpha);
        SetSpaceAlpha(sAnimNewSpace, frame.new_alpha);
    }
}

@interface SGDisplayLinkDriver : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation SGDisplayLinkDriver
- (void)step:(CADisplayLink *)link {
    // Evaluate at targetTimestamp so each frame lands cleanly on the upcoming display scanout
    CFTimeInterval sample = (link.targetTimestamp > sAnimStartTime) ? link.targetTimestamp : CACurrentMediaTime();
    StepActiveAnimationAtTime(sample);
}
@end

typedef struct {
    uint32_t unknown;
    uint32_t type;
    uint32_t option;
    uint32_t window;
    float *backgroundColor;
} SGTransitionSpec;

static void PerformCrossFade(NSString *displayId, uint64_t targetSpace, NSArray<NSNumber *> *others, double durationSec) {
    SGTransitionSpec spec = {0, 1, 0, 0, NULL};
    int transition = 0;
    BOOL hasFreeze = (sNewTransition && sNewTransition(sMainConnectionID(), &spec, &transition) == 0 && transition != 0);

    ShowSpaces(@[@(targetSpace)]);
    SetCurrentSpace(displayId, targetSpace);
    HideSpaces(others);

    sPendingDisplay = [displayId copy];
    sPendingSpace = targetSpace;
    sPendingUntil = CACurrentMediaTime() + durationSec + 0.45;

    if (hasFreeze) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (sInvokeTransition) {
                sInvokeTransition(sMainConnectionID(), transition, (float)durationSec);
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((durationSec + 0.1) * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                               if (sReleaseTransition) {
                                   sReleaseTransition(sMainConnectionID(), transition);
                               }
                           });
        });
    }
}

static BOOL SwitchToSpaceOnDisplay(NSDictionary *entry, uint64_t targetSpace, int32_t explicitDirection) {
    if (!sLoaded || !entry || targetSpace == 0) return NO;

    // Immediately settle any in-flight animation before starting the next one
    FinishActiveAnimation();

    NSString *displayId = entry[@"Display Identifier"];
    if (!displayId) return NO;

    uint64_t currentSpace = CurrentSpaceForDisplayEntry(entry);
    if (currentSpace == targetSpace) return NO;

    NSArray<NSDictionary *> *spaces = ParseSpacesList(entry);
    NSMutableArray<NSNumber *> *others = [NSMutableArray array];
    NSInteger currentIdx = -1;
    NSInteger targetIdx = -1;
    for (NSUInteger i = 0; i < spaces.count; ++i) {
        uint64_t sid = [spaces[i][@"id"] unsignedLongLongValue];
        if (sid == currentSpace) currentIdx = (NSInteger)i;
        if (sid == targetSpace) targetIdx = (NSInteger)i;
        if (sid != targetSpace) [others addObject:@(sid)];
    }

    uint32_t effectiveStyle = sConfig.style;
    if (sConfig.crossfade_on_reduce_motion && NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        effectiveStyle = 3; // CrossFade
    }

    double durationSec = (double)sConfig.duration_ms / 1000.0;
    if (effectiveStyle == 4 || durationSec <= 0.001) {
        // Instant cut
        ShowSpaces(@[@(targetSpace)]);
        SetCurrentSpace(displayId, targetSpace);
        HideSpaces(others);
        sPendingDisplay = [displayId copy];
        sPendingSpace = targetSpace;
        sPendingUntil = CACurrentMediaTime() + 0.5;
        if (sOnSpaceChanged) sOnSpaceChanged();
        return YES;
    }

    if (effectiveStyle == 3) {
        PerformCrossFade(displayId, targetSpace, others, durationSec);
        if (sOnSpaceChanged) sOnSpaceChanged();
        return YES;
    }

    // ZoomSlide (0), DepthDeck (1), or Slide (2)
    int32_t direction = explicitDirection;
    if (direction == 0) {
        direction = (targetIdx > currentIdx) ? 1 : -1;
    }

    CGRect bounds = DisplayBoundsForIdentifier(displayId);
    SGMotionParams params;
    params.style = effectiveStyle;
    params.easing = sConfig.easing;
    params.direction = direction;
    params.zoom_depth = (effectiveStyle == 0 || effectiveStyle == 1) ? sConfig.zoom_depth : 0.0;
    params.gap_px = (effectiveStyle == 0) ? sConfig.gap_px : 0.0;
    params.depth_fade = (effectiveStyle == 0 || effectiveStyle == 1) ? sConfig.depth_fade : 0.0;
    params.display_x = bounds.origin.x;
    params.display_y = bounds.origin.y;
    params.display_w = bounds.size.width > 0 ? bounds.size.width : 1440.0;
    params.display_h = bounds.size.height > 0 ? bounds.size.height : 900.0;

    BOOL usesAlpha = (effectiveStyle == 1 || (effectiveStyle == 0 && params.depth_fade > 0.001)) &&
                     (NSClassFromString(@"SLSBridgedSpaceSetAlphaOperation") != nil);

    // Position and tint targetSpace BEFORE showing it so it never flashes at 0
    SGMotionFrame f0 = sg_eval_transition(0.0, &params);
    CGAffineTransform tNew0 = CGAffineTransformMake(f0.new_a, f0.new_b, f0.new_c, f0.new_d, f0.new_tx, f0.new_ty);
    SetSpaceTransform(targetSpace, tNew0);
    if (usesAlpha) {
        SetSpaceAlpha(targetSpace, f0.new_alpha);
    }

    // Show the new Space AND make it current IMMEDIATELY so input is reactive at t = 0
    ShowSpaces(@[@(targetSpace)]);
    SetCurrentSpace(displayId, targetSpace);

    sPendingDisplay = [displayId copy];
    sPendingSpace = targetSpace;
    sPendingUntil = CACurrentMediaTime() + durationSec + 0.45;

    sAnimOldSpace = currentSpace;
    sAnimNewSpace = targetSpace;
    sAnimUsesAlpha = usesAlpha;
    sAnimHideSpaces = [others copy];
    sAnimDisplay = [displayId copy];
    sAnimStartTime = CACurrentMediaTime();
    sAnimDurationSec = durationSec;
    sAnimParams = params;

    // Prefer hardware VSync CADisplayLink on macOS 14+ for glass-smooth ProMotion 120 Hz / 60 Hz pacing
    NSScreen *screen = ScreenForDisplayIdentifier(displayId);
    if (@available(macOS 14.0, *)) {
        if (screen) {
            if (!sDisplayLinkDriver) {
                sDisplayLinkDriver = [[SGDisplayLinkDriver alloc] init];
            }
            CADisplayLink *link = [screen displayLinkWithTarget:sDisplayLinkDriver selector:@selector(step:)];
            if (link) {
                [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
                sDisplayLink = link;
                if (sOnSpaceChanged) sOnSpaceChanged();
                return YES;
            }
        }
    }

    // Fallback: 120 Hz main-queue timer
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    uint64_t intervalNs = NSEC_PER_SEC / 120;
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), intervalNs, 1 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        StepActiveAnimationAtTime(CACurrentMediaTime());
    });
    sAnimTimer = timer;
    dispatch_resume(timer);

    if (sOnSpaceChanged) sOnSpaceChanged();
    return YES;
}

static BOOL MoveDirectionOnMain(int32_t direction) {
    if (!sLoaded || direction == 0) return NO;
    NSArray<NSDictionary *> *all = FetchManagedDisplaySpaces();
    NSDictionary *entry = FindDisplayEntry(all, FetchActiveMenuBarDisplay());
    if (!entry) return NO;

    NSArray<NSDictionary *> *spaces = ParseSpacesList(entry);
    if (spaces.count < 2) return NO;

    uint64_t current = CurrentSpaceForDisplayEntry(entry);
    NSInteger idx = -1;
    for (NSUInteger i = 0; i < spaces.count; ++i) {
        if ([spaces[i][@"id"] unsignedLongLongValue] == current) {
            idx = (NSInteger)i;
            break;
        }
    }
    if (idx < 0) idx = 0;

    NSInteger nextIdx = idx + (direction > 0 ? 1 : -1);
    if (nextIdx < 0 || nextIdx >= (NSInteger)spaces.count) {
        if (!sConfig.wrap_around) return NO;
        nextIdx = (nextIdx + (NSInteger)spaces.count) % (NSInteger)spaces.count;
    }

    uint64_t target = [spaces[(NSUInteger)nextIdx][@"id"] unsignedLongLongValue];
    return SwitchToSpaceOnDisplay(entry, target, direction > 0 ? 1 : -1);
}

static BOOL GoToSpaceNumberOnMain(int32_t number) {
    if (!sLoaded || number < 1) return NO;
    NSArray<NSDictionary *> *all = FetchManagedDisplaySpaces();
    NSDictionary *entry = FindDisplayEntry(all, FetchActiveMenuBarDisplay());
    if (!entry) return NO;

    NSArray<NSDictionary *> *spaces = ParseSpacesList(entry);
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    for (NSDictionary *sp in spaces) {
        if (sConfig.desktop_only_numbering && [sp[@"isFullscreen"] boolValue]) continue;
        [candidates addObject:sp];
    }
    if (number > (int32_t)candidates.count) return NO;

    uint64_t target = [candidates[(NSUInteger)(number - 1)][@"id"] unsignedLongLongValue];
    return SwitchToSpaceOnDisplay(entry, target, 0);
}

// --- Carbon Global HotKeys (main queue only) ---

static const OSType kHotKeySignature = 0x53474C44; // 'SGLD'
static const uint32_t kHotKeyLeft = 100;
static const uint32_t kHotKeyRight = 101;
// 1..9 use IDs 1..9

static const uint32_t kNumberKeyCodes[9] = {
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3,
    kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6,
    kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
};

static OSStatus HotKeyCallback(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    (void)nextHandler;
    (void)userData;
    EventHotKeyID hkID;
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
                                        NULL, sizeof(hkID), NULL, &hkID);
    if (status != noErr) return status;

    uint32_t ident = hkID.id;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (ident == kHotKeyLeft) {
            MoveDirectionOnMain(-1);
        } else if (ident == kHotKeyRight) {
            MoveDirectionOnMain(1);
        } else if (ident >= 1 && ident <= 9) {
            GoToSpaceNumberOnMain((int32_t)ident);
        }
    });
    return noErr;
}

static void UnregisterAllHotKeys(void) {
    for (uint32_t i = 0; i < sHotKeyCount; ++i) {
        if (sHotKeyRefs[i]) {
            UnregisterEventHotKey(sHotKeyRefs[i]);
            sHotKeyRefs[i] = NULL;
        }
    }
    sHotKeyCount = 0;
}

static void RegisterOneHotKey(uint32_t keyCode, uint32_t modifiers, uint32_t ident) {
    if (sHotKeyCount >= 16) return;
    EventHotKeyID hkID = {.signature = kHotKeySignature, .id = ident};
    EventHotKeyRef ref = NULL;
    if (RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr && ref) {
        sHotKeyRefs[sHotKeyCount++] = ref;
    }
}

static void RefreshHotKeysOnMain(void) {
    if (!sHotKeyHandler) {
        EventTypeSpec spec = {.eventClass = kEventClassKeyboard, .eventKind = kEventHotKeyPressed};
        InstallEventHandler(GetApplicationEventTarget(), HotKeyCallback, 1, &spec, NULL, &sHotKeyHandler);
    }
    UnregisterAllHotKeys();
    uint32_t mods = sConfig.modifier_mask;
    if (mods == 0) return;

    if (sConfig.enable_arrow_hotkeys) {
        RegisterOneHotKey(kVK_LeftArrow, mods, kHotKeyLeft);
        RegisterOneHotKey(kVK_RightArrow, mods, kHotKeyRight);
    }
    if (sConfig.enable_number_hotkeys) {
        for (uint32_t i = 0; i < 9; ++i) {
            RegisterOneHotKey(kNumberKeyCodes[i], mods, i + 1);
        }
    }
}

// --- Trackpad Swipe CGEventTap (main queue only) ---

static const CGEventField kFieldEventType = (CGEventField)55;
static const CGEventField kFieldHidType = (CGEventField)110;
static const CGEventField kFieldSwipeMotion = (CGEventField)123;
static const CGEventField kFieldProgress = (CGEventField)124;
static const CGEventField kFieldVelocityX = (CGEventField)129;
static const CGEventField kFieldVelocityY = (CGEventField)130;
static const CGEventField kFieldPhase = (CGEventField)132;

static const int64_t kGestureEventType = 29;
static const int64_t kDockControlEventType = 30;
static const int64_t kDockSwipeHidType = 23;
static const int64_t kHorizontalMotion = 1;

static BOOL IsAppExposeActive(void) {
    NSArray<NSRunningApplication *> *docks =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    NSRunningApplication *dock = docks.firstObject;
    if (!dock) return NO;

    AXUIElementRef app = AXUIElementCreateApplication(dock.processIdentifier);
    if (!app) return NO;
    AXUIElementSetMessagingTimeout(app, 0.04f);

    CFTypeRef childrenRef = NULL;
    BOOL isAppExpose = NO;
    if (AXUIElementCopyAttributeValue(app, kAXChildrenAttribute, &childrenRef) == kAXErrorSuccess && childrenRef) {
        NSArray *children = CFBridgingRelease(childrenRef);
        for (id child in children) {
            CFTypeRef identRef = NULL;
            if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)child, kAXIdentifierAttribute, &identRef) == kAXErrorSuccess && identRef) {
                NSString *ident = CFBridgingRelease(identRef);
                if ([ident isKindOfClass:[NSString class]] && [ident isEqualToString:@"appexpose"]) {
                    isAppExpose = YES;
                    break;
                }
            }
        }
    }
    CFRelease(app);
    return isAppExpose;
}

static CGEventRef EventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    (void)proxy;
    (void)userInfo;

    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        sSwipeTracking = NO;
        sSwipeHasSwitched = NO;
        if (sEventTap) {
            CGEventTapEnable(sEventTap, true);
        }
        return event;
    }

    int64_t evType = CGEventGetIntegerValueField(event, kFieldEventType);
    if (evType == kGestureEventType) {
        return sSwipeTracking ? NULL : event;
    }

    if (evType != kDockControlEventType) {
        return event;
    }

    if (CGEventGetIntegerValueField(event, kFieldHidType) != kDockSwipeHidType ||
        CGEventGetIntegerValueField(event, kFieldSwipeMotion) != kHorizontalMotion ||
        CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) != 0) {
        return event;
    }

    int64_t phase = CGEventGetIntegerValueField(event, kFieldPhase);
    double progress = CGEventGetDoubleValueField(event, kFieldProgress);
    double velocity = CGEventGetDoubleValueField(event, kFieldVelocityX);

    switch (phase) {
        case 1: // began
            if (IsAppExposeActive()) {
                sSwipeTracking = NO;
                sSwipeHasSwitched = NO;
                return event;
            }
            sSwipeTracking = YES;
            sSwipeHasSwitched = NO;
            return NULL;

        case 2: // changed
            if (!sSwipeTracking) return event;
            if (!sSwipeHasSwitched && progress != 0.0) {
                sSwipeHasSwitched = YES;
                int32_t dir = (progress > 0.0) ? 1 : -1;
                dispatch_async(dispatch_get_main_queue(), ^{
                    MoveDirectionOnMain(dir);
                });
            }
            return NULL;

        case 4: { // ended
            if (!sSwipeTracking) return event;
            int32_t dir = (!sSwipeHasSwitched && velocity != 0.0) ? ((velocity > 0.0) ? 1 : -1) : 0;
            sSwipeTracking = NO;
            sSwipeHasSwitched = NO;
            if (dir != 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    MoveDirectionOnMain(dir);
                });
            }
            if (sPassesEndedWithoutMotion) {
                CGEventSetDoubleValueField(event, kFieldProgress, 0.0);
                CGEventSetDoubleValueField(event, kFieldVelocityX, 0.0);
                CGEventSetDoubleValueField(event, kFieldVelocityY, 0.0);
                return event;
            }
            return NULL;
        }

        case 8: // cancelled
            if (!sSwipeTracking) return event;
            sSwipeTracking = NO;
            sSwipeHasSwitched = NO;
            return NULL;

        default: // mayBegin (128) or unknown
            return sSwipeTracking ? NULL : event;
    }
}

static void StopGestureTapOnMain(void) {
    if (sTapWatchdog) {
        dispatch_source_cancel(sTapWatchdog);
        sTapWatchdog = nil;
    }
    if (sEventTap) {
        CGEventTapEnable(sEventTap, false);
        if (sEventTapSource) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), sEventTapSource, kCFRunLoopCommonModes);
            CFRelease(sEventTapSource);
            sEventTapSource = NULL;
        }
        CFMachPortInvalidate(sEventTap);
        CFRelease(sEventTap);
        sEventTap = NULL;
    }
    sSwipeTracking = NO;
    sSwipeHasSwitched = NO;
}

static void StartGestureTapOnMain(void) {
    if (sEventTap) return;
    sPassesEndedWithoutMotion = (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27);
    CGEventMask mask = ((CGEventMask)1 << kGestureEventType) | ((CGEventMask)1 << kDockControlEventType);
    CFMachPortRef tap = CGEventTapCreate(
        kCGSessionEventTap,
        kCGHeadInsertEventTap,
        kCGEventTapOptionDefault,
        mask,
        EventTapCallback,
        NULL
    );
    if (!tap) {
        if (sOnTapStatus) sOnTapStatus(false, AXIsProcessTrusted());
        return;
    }
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CGEventTapEnable(tap, true);
    sEventTap = tap;
    sEventTapSource = source;

    // Watchdog re-enables tap if macOS disabled it
    dispatch_source_t wd = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(wd, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(wd, ^{
        if (sEventTap && !CGEventTapIsEnabled(sEventTap)) {
            CGEventTapEnable(sEventTap, true);
        }
    });
    sTapWatchdog = wd;
    dispatch_resume(wd);

    if (sOnTapStatus) sOnTapStatus(true, AXIsProcessTrusted());
}

// --- App Activation Follow (Cmd+Tab) ---

static void FollowAppActivation(pid_t pid) {
    if (!sLoaded || !sConfig.follow_app_activation || pid <= 0) return;
    if (pid == getpid()) return;

    CFArrayRef windowList = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
    if (!windowList) return;
    NSArray *windows = CFBridgingRelease(windowList);

    NSMutableArray<NSNumber *> *candidateIds = [NSMutableArray array];
    for (NSDictionary *info in windows) {
        NSNumber *ownerPid = info[(NSString *)kCGWindowOwnerPID];
        NSNumber *layer = info[(NSString *)kCGWindowLayer];
        NSNumber *wid = info[(NSString *)kCGWindowNumber];
        if (!ownerPid || ownerPid.intValue != pid || !wid) continue;
        // Normal windows only (layer 0)
        if (!layer || layer.intValue != 0) continue;
        [candidateIds addObject:wid];
    }
    if (candidateIds.count == 0) return;

    // Query window attributes to filter out hidden/minimized windows (bit 0x2 = shown)
    NSMutableSet<NSNumber *> *shownIds = [NSMutableSet set];
    if (sWindowQueryWindows && sWindowQueryResultCopyWindows && sWindowIteratorAdvance &&
        sWindowIteratorGetWindowID && sWindowIteratorGetAttributes) {
        CFTypeRef query = sWindowQueryWindows(sMainConnectionID(), (__bridge CFArrayRef)candidateIds, (int)candidateIds.count);
        if (query) {
            CFTypeRef iter = sWindowQueryResultCopyWindows(query);
            CFRelease(query);
            if (iter) {
                while (sWindowIteratorAdvance(iter)) {
                    uint64_t attrs = sWindowIteratorGetAttributes(iter);
                    if ((attrs & 0x2) != 0) {
                        [shownIds addObject:@(sWindowIteratorGetWindowID(iter))];
                    }
                }
                CFRelease(iter);
            }
        }
    }

    NSArray<NSDictionary *> *displays = FetchManagedDisplaySpaces();
    NSMutableSet<NSNumber *> *activeSpaces = [NSMutableSet set];
    for (NSDictionary *d in displays) {
        uint64_t cur = CurrentSpaceForDisplayEntry(d);
        if (cur != 0) [activeSpaces addObject:@(cur)];
    }

    for (NSNumber *wid in candidateIds) {
        if (shownIds.count > 0 && ![shownIds containsObject:wid]) continue;
        if (!sCopySpacesForWindows) break;
        CFArrayRef spRef = sCopySpacesForWindows(sMainConnectionID(), 7, (__bridge CFArrayRef)@[wid]);
        if (!spRef) continue;
        NSArray<NSNumber *> *winSpaces = CFBridgingRelease(spRef);
        if (winSpaces.count == 0) continue;

        // Already visible on an active space?
        for (NSNumber *sid in winSpaces) {
            if ([activeSpaces containsObject:sid]) return;
        }

        // Switch the display owning this window's space
        uint64_t targetSid = winSpaces.firstObject.unsignedLongLongValue;
        for (NSDictionary *d in displays) {
            NSArray<NSDictionary *> *spList = ParseSpacesList(d);
            for (NSDictionary *sp in spList) {
                if ([sp[@"id"] unsignedLongLongValue] == targetSid) {
                    SwitchToSpaceOnDisplay(d, targetSid, 0);
                    return;
                }
            }
        }
    }
}

static void SetupWorkspaceObserversOnMain(void) {
    NSNotificationCenter *nc = NSWorkspace.sharedWorkspace.notificationCenter;
    if (!sSpaceObserver) {
        sSpaceObserver = [nc addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification
                                         object:nil
                                          queue:NSOperationQueue.mainQueue
                                     usingBlock:^(NSNotification *note) {
                                         (void)note;
                                         if (sOnSpaceChanged) sOnSpaceChanged();
                                     }];
    }
    if (!sAppActivateObserver) {
        sAppActivateObserver = [nc addObserverForName:NSWorkspaceDidActivateApplicationNotification
                                               object:nil
                                                queue:NSOperationQueue.mainQueue
                                           usingBlock:^(NSNotification *note) {
                                               NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
                                               if (app) {
                                                   FollowAppActivation(app.processIdentifier);
                                               }
                                           }];
    }
}

// --- Public C FFI ---

bool sg_init(char *error_buf, int error_buf_len) {
    __block BOOL ok = NO;
    __block NSString *errStr = nil;

    RunOnMainSync(^{
        if (sLoaded) {
            ok = YES;
            return;
        }

        void *skyLight = dlopen(kSkyLightPath.fileSystemRepresentation, RTLD_NOW);
        if (!skyLight) {
            errStr = @"Cannot load SkyLight.framework.";
            sLoadError = errStr;
            return;
        }
        if (!dlopen(kWindowManagementPath.fileSystemRepresentation, RTLD_NOW) ||
            !NSClassFromString(@"WMClientWindowManager")) {
            errStr = @"Cannot load WindowManagement.framework (WMClientWindowManager).";
            sLoadError = errStr;
            return;
        }

        sMainConnectionID = dlsym(skyLight, "SLSMainConnectionID");
        sCopyManagedDisplaySpaces = dlsym(skyLight, "SLSCopyManagedDisplaySpaces");
        sCopyActiveMenuBarDisplayIdentifier = dlsym(skyLight, "SLSCopyActiveMenuBarDisplayIdentifier");
        sGetActiveSpace = dlsym(skyLight, "SLSGetActiveSpace");
        sIsSymbolicHotKeyEnabled = dlsym(skyLight, "SLSIsSymbolicHotKeyEnabled");
        sGetSymbolicHotKeyValue = dlsym(skyLight, "SLSGetSymbolicHotKeyValue");
        sSymbolicHotKeyName = dlsym(skyLight, "SLSSymbolicHotKeyName");
        sIsEventMatchingSymbolicHotKey = dlsym(skyLight, "SLSIsEventMatchingSymbolicHotKey");
        sCopySpacesForWindows = dlsym(skyLight, "SLSCopySpacesForWindows");
        sWindowQueryWindows = dlsym(skyLight, "SLSWindowQueryWindows");
        sWindowQueryResultCopyWindows = dlsym(skyLight, "SLSWindowQueryResultCopyWindows");
        sWindowIteratorAdvance = dlsym(skyLight, "SLSWindowIteratorAdvance");
        sWindowIteratorGetWindowID = dlsym(skyLight, "SLSWindowIteratorGetWindowID");
        sWindowIteratorGetAttributes = dlsym(skyLight, "SLSWindowIteratorGetAttributes");
        sNewTransition = dlsym(skyLight, "SLSNewTransition");
        sInvokeTransition = dlsym(skyLight, "SLSInvokeTransition");
        sReleaseTransition = dlsym(skyLight, "SLSReleaseTransition");
        sSetSessionWorkspacePreferences = dlsym(skyLight, "SLSSessionSetCurrentSessionWorkspacePreferences");
        sSwitchOnAppActivationKey = dlsym(skyLight, "kCGSWorkspaceSwitchOnAppActivationKey");
        sPerform = FindLocalSymbol(kSkyLightPath, kPerformSymbol);

        NSMutableArray<NSString *> *missing = [NSMutableArray array];
        if (!sMainConnectionID) [missing addObject:@"SLSMainConnectionID"];
        if (!sCopyManagedDisplaySpaces) [missing addObject:@"SLSCopyManagedDisplaySpaces"];
        if (!sCopyActiveMenuBarDisplayIdentifier) [missing addObject:@"SLSCopyActiveMenuBarDisplayIdentifier"];
        if (!sPerform) [missing addObject:@"SLSPerformAsynchronousBridgedWindowManagementOperation"];
        for (NSString *clsName in @[
                 @"SLSBridgedShowSpacesOperation",
                 @"SLSBridgedHideSpacesOperation",
                 @"SLSBridgedManagedDisplaySetCurrentSpaceOperation",
                 @"SLSBridgedSpaceSetTransformOperation",
             ]) {
            if (!NSClassFromString(clsName)) [missing addObject:clsName];
        }

        if (missing.count > 0) {
            errStr = [NSString stringWithFormat:@"Missing SkyLight symbols: %@",
                                                [missing componentsJoinedByString:@", "]];
            sLoadError = errStr;
            return;
        }

        sLoaded = YES;
        sLoadError = nil;
        SetupWorkspaceObserversOnMain();
        ok = YES;
    });

    if (!ok && error_buf && error_buf_len > 0) {
        const char *msg = errStr ? errStr.UTF8String : "Unknown SkyLight initialization error";
        strlcpy(error_buf, msg, (size_t)error_buf_len);
    }
    return ok;
}

void sg_set_callbacks(SGSpaceChangedCallback on_space_changed, SGTapStatusCallback on_tap_status) {
    RunOnMainSync(^{
        sOnSpaceChanged = on_space_changed;
        sOnTapStatus = on_tap_status;
    });
}

void sg_apply_config(const SGConfig *config) {
    if (!config) return;
    SGConfig copy = *config;
    RunOnMainSync(^{
        sConfig = copy;
        if (sLoaded) {
            RefreshHotKeysOnMain();
            if (sConfig.enable_trackpad_swipes) {
                StartGestureTapOnMain();
            } else {
                StopGestureTapOnMain();
            }
        }
    });
}

void sg_shutdown(void) {
    RunOnMainSync(^{
        FinishActiveAnimation();
        StopGestureTapOnMain();
        UnregisterAllHotKeys();
        if (sHotKeyHandler) {
            RemoveEventHandler(sHotKeyHandler);
            sHotKeyHandler = NULL;
        }
        NSNotificationCenter *nc = NSWorkspace.sharedWorkspace.notificationCenter;
        if (sSpaceObserver) {
            [nc removeObserver:sSpaceObserver];
            sSpaceObserver = nil;
        }
        if (sAppActivateObserver) {
            [nc removeObserver:sAppActivateObserver];
            sAppActivateObserver = nil;
        }
    });
}

char *sg_copy_displays_json(void) {
    __block char *result = NULL;
    RunOnMainSync(^{
        NSArray<NSDictionary *> *all = FetchManagedDisplaySpaces();
        NSString *activeDisplay = FetchActiveMenuBarDisplay();
        NSMutableArray<NSDictionary *> *out = [NSMutableArray array];

        for (NSUInteger i = 0; i < all.count; ++i) {
            NSDictionary *entry = all[i];
            NSString *ident = entry[@"Display Identifier"] ?: @"Main";
            uint64_t current = CurrentSpaceForDisplayEntry(entry);
            NSArray<NSDictionary *> *spaces = ParseSpacesList(entry);
            CGRect bounds = DisplayBoundsForIdentifier(ident);
            BOOL isActive = (activeDisplay && [ident isEqualToString:activeDisplay]) ||
                            (!activeDisplay && i == 0) || all.count == 1;

            [out addObject:@{
                @"identifier": ident,
                @"isActive": @(isActive),
                @"currentSpaceId": @(current),
                @"width": @(bounds.size.width),
                @"height": @(bounds.size.height),
                @"spaces": spaces,
            }];
        }
        result = CopyJSONString(out);
    });
    return result;
}

char *sg_copy_diagnostics_json(void) {
    __block char *result = NULL;
    RunOnMainSync(^{
        NSOperatingSystemVersion ver = NSProcessInfo.processInfo.operatingSystemVersion;
        NSString *osVer = [NSString stringWithFormat:@"%ld.%ld.%ld",
                                                     (long)ver.majorVersion,
                                                     (long)ver.minorVersion,
                                                     (long)ver.patchVersion];
        NSDictionary *diag = @{
            @"skylightLoaded": @(sLoaded),
            @"loadError": sLoadError ?: [NSNull null],
            @"macosVersion": osVer,
            @"hasAccessibility": @((BOOL)AXIsProcessTrusted()),
            @"gestureTapRunning": @((BOOL)(sEventTap != NULL && CGEventTapIsEnabled(sEventTap))),
            @"reduceMotion": @(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion),
            @"macosSwitchOnActivate": @(sg_get_macos_switch_on_activate()),
            @"hotkeysRegistered": @(sHotKeyCount),
        };
        result = CopyJSONString(diag);
    });
    return result;
}

static uint64_t CarbonModifiersToCGFlags(uint32_t mods) {
    uint64_t flags = 0;
    if (mods & controlKey) flags |= kCGEventFlagMaskControl;
    if (mods & optionKey) flags |= kCGEventFlagMaskAlternate;
    if (mods & cmdKey) flags |= kCGEventFlagMaskCommand;
    if (mods & shiftKey) flags |= kCGEventFlagMaskShift;
    return flags;
}

char *sg_copy_shortcut_clashes_json(uint32_t modifier_mask, bool arrows, bool numbers) {
    __block char *result = NULL;
    RunOnMainSync(^{
        NSMutableArray<NSDictionary *> *clashes = [NSMutableArray array];
        if (!sLoaded || !sGetSymbolicHotKeyValue || !sIsSymbolicHotKeyEnabled || !sIsEventMatchingSymbolicHotKey) {
            result = CopyJSONString(clashes);
            return;
        }

        uint64_t cgFlags = CarbonModifiersToCGFlags(modifier_mask);
        NSMutableArray<NSDictionary *> *bindings = [NSMutableArray array];
        if (arrows) {
            [bindings addObject:@{@"label": @"Left Arrow", @"keyCode": @(kVK_LeftArrow)}];
            [bindings addObject:@{@"label": @"Right Arrow", @"keyCode": @(kVK_RightArrow)}];
        }
        if (numbers) {
            for (int i = 0; i < 9; ++i) {
                [bindings addObject:@{
                    @"label": [NSString stringWithFormat:@"Desktop %d", i + 1],
                    @"keyCode": @(kNumberKeyCodes[i]),
                }];
            }
        }

        for (NSDictionary *b in bindings) {
            uint16_t bKey = [b[@"keyCode"] unsignedShortValue];
            CGEventRef ev = CGEventCreateKeyboardEvent(NULL, bKey, true);
            if (!ev) continue;
            CGEventSetFlags(ev, (CGEventFlags)cgFlags);

            for (int hk = 0; hk < 256; ++hk) {
                uint16_t ch = 0, kc = 0;
                uint64_t fl = 0;
                if (sGetSymbolicHotKeyValue(hk, &ch, &kc, &fl) != 0 || kc == 0xFFFF) continue;
                if (kc != bKey) continue;
                if (!sIsSymbolicHotKeyEnabled(hk)) continue;
                if (sIsEventMatchingSymbolicHotKey(sMainConnectionID(), ev, hk)) {
                    const char *name = sSymbolicHotKeyName ? sSymbolicHotKeyName(hk) : NULL;
                    NSString *nameStr = (name && name[0]) ? [NSString stringWithUTF8String:name]
                                                          : [NSString stringWithFormat:@"macOS Shortcut #%d", hk];
                    [clashes addObject:@{
                        @"binding": b[@"label"],
                        @"systemShortcutId": @(hk),
                        @"systemShortcutName": nameStr,
                    }];
                    break;
                }
            }
            CFRelease(ev);
        }
        result = CopyJSONString(clashes);
    });
    return result;
}

void sg_free_string(char *ptr) {
    free(ptr);
}

bool sg_move_direction(int32_t direction) {
    __block BOOL ok = NO;
    RunOnMainSync(^{
        ok = MoveDirectionOnMain(direction);
    });
    return ok;
}

bool sg_go_to_space_number(int32_t number) {
    __block BOOL ok = NO;
    RunOnMainSync(^{
        ok = GoToSpaceNumberOnMain(number);
    });
    return ok;
}

bool sg_switch_to_space_id(const char *display_id, uint64_t space_id) {
    NSString *dispStr = display_id ? [NSString stringWithUTF8String:display_id] : nil;
    __block BOOL ok = NO;
    RunOnMainSync(^{
        NSArray<NSDictionary *> *all = FetchManagedDisplaySpaces();
        NSDictionary *entry = FindDisplayEntry(all, dispStr ?: FetchActiveMenuBarDisplay());
        if (entry) {
            ok = SwitchToSpaceOnDisplay(entry, space_id, 0);
        }
    });
    return ok;
}

bool sg_has_accessibility_permission(void) {
    return AXIsProcessTrusted();
}

void sg_request_accessibility_permission(void) {
    RunOnMainSync(^{
        NSDictionary *opts = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    });
}

bool sg_is_gesture_tap_running(void) {
    __block BOOL running = NO;
    RunOnMainSync(^{
        running = (sEventTap != NULL && CGEventTapIsEnabled(sEventTap));
    });
    return running;
}

bool sg_get_macos_switch_on_activate(void) {
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("AppleSpacesSwitchOnActivate"), kCFPreferencesAnyApplication);
    if (!val) return true; // macOS default is true
    BOOL result = YES;
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)val);
    }
    CFRelease(val);
    return result;
}

bool sg_set_macos_switch_on_activate(bool enabled) {
    __block BOOL ok = NO;
    RunOnMainSync(^{
        CFPreferencesSetAppValue(CFSTR("AppleSpacesSwitchOnActivate"),
                                 enabled ? kCFBooleanTrue : kCFBooleanFalse,
                                 kCFPreferencesAnyApplication);
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
        if (sLoaded && sSetSessionWorkspacePreferences && sSwitchOnAppActivationKey && sMainConnectionID) {
            NSDictionary *prefs = @{(__bridge NSString *)*sSwitchOnAppActivationKey: @(enabled)};
            ok = (sSetSessionWorkspacePreferences(sMainConnectionID(), (__bridge CFDictionaryRef)prefs) == 0);
        } else {
            ok = YES;
        }
    });
    return ok;
}

bool sg_get_reduce_motion(void) {
    __block BOOL val = NO;
    RunOnMainSync(^{
        val = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    });
    return val;
}

void sg_open_accessibility_settings(void) {
    RunOnMainSync(^{
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
        [NSWorkspace.sharedWorkspace openURL:url];
    });
}

void sg_open_keyboard_shortcuts_settings(void) {
    RunOnMainSync(^{
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.Keyboard-Settings.extension"];
        [NSWorkspace.sharedWorkspace openURL:url];
    });
}
