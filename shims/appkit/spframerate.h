// Settings > Display > High Frame Rate (NSUserDefaults "sp_high_frame_rate"), shared by the CoreGraphics
// shim (the refresh rate the client is told) and the AppKit shim's present hooks (sphover.m), which pace
// presents to 60 when it's off. Unset, it's on for an iPad, which has always run uncapped (120 fps on
// ProMotion), and off for an iPhone, which iOS held to 60 until the Info.plist's
// CADisableMinimumFrameDurationOnPhone opted out: an iPhone keeps its 60 unless the player asks for more,
// since the extra frames cost heat. visionOS keeps what it had: told 60, never paced.
// UIKit is reached through the runtime: the CoreGraphics shim doesn't link it.
#pragma once
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#include <objc/message.h>

static NSString *const sp_high_frame_rate_key = @"sp_high_frame_rate";

// UIScreen's maximumFramesPerSecond: 120 on ProMotion, 60 elsewhere (and when there's no screen).
static inline NSInteger sp_screen_max_fps(void) {
    Class cls = NSClassFromString(@"UIScreen");
    id screen = cls ? ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("mainScreen")) : nil;
    NSInteger fps = screen ? ((NSInteger (*)(id, SEL))objc_msgSend)(screen, sel_registerName("maximumFramesPerSecond")) : 0;
    return fps > 0 ? fps : 60;
}

static inline BOOL sp_high_frame_rate(void) {
#if TARGET_OS_VISION
    return YES;
#else
    id saved = [NSUserDefaults.standardUserDefaults objectForKey:sp_high_frame_rate_key];
    if (saved) return [saved boolValue];
    Class cls = NSClassFromString(@"UIDevice");
    id device = cls ? ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("currentDevice")) : nil;
    NSInteger idiom = device ? ((NSInteger (*)(id, SEL))objc_msgSend)(device, sel_registerName("userInterfaceIdiom")) : 0;
    return idiom != 0;  // UIUserInterfaceIdiomPhone is 0
#endif
}

// The display mode's refresh rate as the client sees it: the screen's own rate when high frame rate is
// on, else 60, so the game's frame-rate limit and vsync choices match what's actually allowed.
static inline double sp_display_refresh_rate(void) {
#if TARGET_OS_VISION
    return 60;
#else
    return sp_high_frame_rate() ? (double)sp_screen_max_fps() : 60;
#endif
}
