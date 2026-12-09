// Experimental local-only typing privacy setting override.
// The exact classes and encodings below were inspected in LightSpeedCore
// of Messenger 589.0.0 (1127256955). No executable memory patching, C
// function detours, account mutations, or database writes are performed.
#import "MSGPlus.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"
#import <objc/runtime.h>
#import <string.h>

typedef BOOL (*MSGPBoolGetter)(id, SEL);
static MSGPBoolGetter gOriginalDataGetter;
static MSGPBoolGetter gOriginalStoredGetter;

static BOOL MSGPNativeTypingData(id self, SEL cmd) {
    if (MSGPEnabled(MSGPKeyDisableTyping)) return YES;
    return gOriginalDataGetter(self, cmd);
}

static BOOL MSGPNativeTypingStored(id self, SEL cmd) {
    if (MSGPEnabled(MSGPKeyDisableTyping)) return YES;
    return gOriginalStoredGetter(self, cmd);
}

// Only touch a method actually defined on the expected class, with the exact
// ABI observed offline, not an inherited or guessed selector.
static Method MSGPFindNativeGetter(Class cls, SEL selector) {
    if (!cls) return NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method found = NULL;
    for (unsigned int i = 0; i < count; ++i) {
        if (method_getName(methods[i]) == selector &&
            strcmp(method_getTypeEncoding(methods[i]), "B16@0:8") == 0) {
            found = methods[i];
            break;
        }
    }
    free(methods);
    return found;
}

void MSGPInitNativeTypingHooks(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    if (![[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"589.0.0"] ||
        ![[[bundle objectForInfoDictionaryKey:@"CFBundleVersion"] description] isEqualToString:@"1127256955"]) return;

    // Keep the disabled configuration free of runtime changes. Restart after
    // enabling; after installation the off state immediately passes through.
    if (!MSGPEnabled(MSGPKeyDisableTyping)) return;

    Class data = objc_getClass("MPESettingsData");
    Class settings = objc_getClass("MPESettings");
    Method dataGetter = MSGPFindNativeGetter(data, sel_registerName("isTypingIndicatorsDisabled"));
    Method storedGetter = MSGPFindNativeGetter(settings, sel_registerName("_isTypingIndicatorsDisabledFromPersistentStorage"));
    if (!dataGetter || !storedGetter) return;

    MSGP_ONCE(gNativeTyping) {
        gOriginalDataGetter = (MSGPBoolGetter)method_getImplementation(dataGetter);
        gOriginalStoredGetter = (MSGPBoolGetter)method_getImplementation(storedGetter);
        if (!gOriginalDataGetter || !gOriginalStoredGetter) return;
        method_setImplementation(dataGetter, (IMP)MSGPNativeTypingData);
        method_setImplementation(storedGetter, (IMP)MSGPNativeTypingStored);
        MSGPDiag(@"typing", @"native privacy getters overridden; outgoing behavior unverified");
    }
}
