// Single constructor. A group installs only once its target class exists, so a
// missing target degrades one feature rather than the tweak.

#import "MSGPlus.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"

#import <mach-o/dyld.h>

extern void MSGPInitChromeHooks(void);
extern void MSGPInitUniversalHooks(void);
extern void MSGPInitAppIconHooks(void);
extern void MSGPInitPlusHooks(void);
extern void MSGPInitStoryHooks(void);
extern void MSGPInitTabBarHooks(void);
extern void MSGPInitMediaHooks(void);
extern void MSGPInitCallHooks(void);
extern void MSGPInitReadReceiptHooks(void);
extern void MSGPInitTypingHooks(void);
extern void MSGPInitAntiUnsendHooks(void);
extern void MSGPInitScreenshotHooks(void);
extern void MSGPInitLinkHooks(void);
extern void MSGPInitNotificationHooks(void);

/// Safe to call repeatedly: every group latches itself with MSGP_ONCE.
static void MSGPInstallHooks(void) {
    MSGPInitChromeHooks();
    MSGPInitUniversalHooks();
    MSGPInitAppIconHooks();
    MSGPInitPlusHooks();
    MSGPInitStoryHooks();
    MSGPInitTabBarHooks();
    MSGPInitMediaHooks();
    MSGPInitCallHooks();
    MSGPInitReadReceiptHooks();
    MSGPInitTypingHooks();
    MSGPInitAntiUnsendHooks();
    MSGPInitScreenshotHooks();
    MSGPInitLinkHooks();
    MSGPInitNotificationHooks();
}

/// Called for every image already loaded, then for each new one: a one-shot
/// %ctor would see only a fraction of the app's classes.
static void MSGPImageDidLoad(const struct mach_header *header, intptr_t slide) {
    MSGPInstallHooks();
}

%ctor {
    @autoreleasepool {
        // No bundle id is hardcoded, so a re-signed IPA still activates.
        (void)MSGPPrefs.shared;

        // Before any hook, so nothing a hook logs is wiped a moment later.
        MSGPLogClearIfDue();
        MSGPDiag(@"boot", @"v%@ on %@ into %@", MSGP_VERSION,
                 MSGPDeviceDisplayName(), NSBundle.mainBundle.bundleIdentifier);

        // What is available now, then again as each framework arrives.
        MSGPInstallHooks();
        _dyld_register_func_for_add_image(&MSGPImageDidLoad);

        MSGPLog(@"loaded into %@", NSBundle.mainBundle.bundleIdentifier);
    }
}
