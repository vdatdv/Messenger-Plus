// Experimental outgoing typing suppression, scoped to the inspected Messenger
// 582.0.0 build. Do not assume the private C ABI is stable across versions.
#import "MSGPlus.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"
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
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (![version isEqualToString:@"582.0.0"]) return;
    void *target = dlsym(RTLD_DEFAULT, "MCQTamClientTypingIndicatorStart");
    Dl_info info = {};
    if (!target || !dladdr(target, &info) || !info.dli_fname ||
        !strstr(info.dli_fname, "/LightSpeedEngine.framework/LightSpeedEngine")) return;
    MSGP_ONCE(gTyping) {
        MSHookFunction(target, (void *)MSGPTypingStart, (void **)&MSGPOriginalTypingStart);
        MSGPDiag(@"typing", @"experimental outgoing typing hook installed");
    }
}
