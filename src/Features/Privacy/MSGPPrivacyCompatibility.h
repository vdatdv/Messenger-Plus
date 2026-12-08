#pragma once
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <string.h>

// Only versions/builds that were inspected offline. Do not assume the ABI or
// deletion SQL will remain stable on other builds.
static inline BOOL MSGPVerifiedPrivacyBuild(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *version = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *build = [[bundle objectForInfoDictionaryKey:@"CFBundleVersion"] description];
    return ([version isEqualToString:@"582.0.0"] && [build isEqualToString:@"1084662339"]) ||
           ([version isEqualToString:@"589.0.0"] && [build isEqualToString:@"1127256955"]);
}

static inline BOOL MSGPPrivacyEngineOwnsSymbol(void *symbol) {
    Dl_info info = {};
    return symbol && dladdr(symbol, &info) && info.dli_fname &&
           strstr(info.dli_fname, "/LightSpeedEngine.framework/LightSpeedEngine");
}

// The app embeds its own SQLite; RTLD_DEFAULT may return Apple's SQLite.
// Never force-load the framework from a dyld callback.
static inline void *MSGPPrivacyEngineSymbol(const char *name) {
    void *symbol = dlsym(RTLD_DEFAULT, name);
    if (MSGPPrivacyEngineOwnsSymbol(symbol)) return symbol;
    NSString *path = [NSBundle.mainBundle.privateFrameworksPath
        stringByAppendingPathComponent:@"LightSpeedEngine.framework/LightSpeedEngine"];
    if (!path.length) return NULL;
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_NOLOAD | RTLD_FIRST);
    if (!handle) return NULL;
    symbol = dlsym(handle, name);
    BOOL valid = MSGPPrivacyEngineOwnsSymbol(symbol);
    dlclose(handle);
    return valid ? symbol : NULL;
}
