// Experimental outgoing typing suppression, scoped to the inspected Messenger
// 582.0.0 and 589.0.0 builds. Do not assume the private C ABI is stable across versions.
#import "MSGPlus.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"
#import "MSGPPrivacyCompatibility.h"
#import <substrate.h>
#import <dlfcn.h>
#import <stdint.h>
#import <string.h>

typedef int32_t (*MSGPTypingStartFn)(void *, void *);
static MSGPTypingStartFn MSGPOriginalTypingStart = NULL;

static int32_t MSGPTypingStart(void *context, void *args) {
    if (MSGPEnabled(MSGPKeyDisableTyping)) return 0;
    return MSGPOriginalTypingStart(context, args);
}

void MSGPInitTypingHooks(void) {
    if (!MSGPVerifiedPrivacyBuild()) return;
    void *target = MSGPPrivacyEngineSymbol("MCQTamClientTypingIndicatorStart");
    if (!target) return;
    MSGP_ONCE(gTyping) {
        MSHookFunction(target, (void *)MSGPTypingStart, (void **)&MSGPOriginalTypingStart);
        MSGPDiag(@"typing", @"experimental outgoing typing hook installed");
    }
}
