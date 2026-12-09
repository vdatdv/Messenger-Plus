// Opt-in single-conversation session test, 589.0.0 / 1127256955.
// No persistent archive, SQL modifications, native function detours,
// executable page writes, or changes to the native recall result.
#import "MSGPRecallSession.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

typedef BOOL (*DisplayFn)(id, SEL, id);
static DisplayFn originalDisplay;
static Class modelClass;
static BOOL installed, active, observing;
static int64_t viewer, thread;
static int32_t mailbox;
static NSMutableDictionary<NSString *, NSString *> *seen;
static NSMutableArray<NSString *> *order, *recalled;
static NSMutableSet<NSString *> *recalledIDs;
static __weak UIAlertController *sessionAlert;
static __weak UIViewController *boundController;
static id backgroundObserver;

// All observation/session state is confined to the main thread.
static void EndSession(void) {
    active = NO; viewer = 0; thread = 0; mailbox = 0;
    boundController = nil;
    [seen removeAllObjects]; [order removeAllObjects];
    [recalled removeAllObjects]; [recalledIDs removeAllObjects];
}

static Method OwnMethod(Class cls, SEL sel, const char *encoding) {
    if (!cls) return NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method match = NULL;
    for (unsigned int i = 0; i < count; ++i) {
        const char *actual = method_getTypeEncoding(methods[i]);
        if (method_getName(methods[i]) == sel && actual && strcmp(actual, encoding) == 0) {
            match = methods[i]; break;
        }
    }
    free(methods);
    return match;
}
static BOOL GetBool(id obj, const char *name) {
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel_registerName(name));
}
static int32_t GetInt(id obj, const char *name) {
    return ((int32_t (*)(id, SEL))objc_msgSend)(obj, sel_registerName(name));
}
static int64_t GetLong(id obj, const char *name) {
    return ((int64_t (*)(id, SEL))objc_msgSend)(obj, sel_registerName(name));
}
static id GetObject(id obj, const char *name) {
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel_registerName(name));
}
static void Observe(UIViewController *controller, id model, BOOL displayable) {
    if (!model || object_getClass(model) != modelClass || !controller.isViewLoaded ||
        !controller.view.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    int64_t user = GetLong(model, "viewerId");
    int64_t chat = GetLong(model, "threadKey");
    int32_t box = GetInt(model, "mailboxType");
    if (!user || !chat) return;
    if (viewer && viewer != user) { EndSession(); return; }
    if (boundController && boundController != controller) return;
    if (thread && (thread != chat || mailbox != box)) return;
    id value = GetObject(model, "messageId");
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 512) return;
    NSString *key = [value copy];
    if (GetBool(model, "isUnsent")) {
        NSString *old = seen[key];
        if (!old || [recalledIDs containsObject:key]) return;
        [seen removeObjectForKey:key]; [order removeObject:key];
        if (recalled.count >= 12) return;
        [recalledIDs addObject:key]; [recalled addObject:old];
        return;
    }
    if (!displayable || [recalledIDs containsObject:key] ||
        GetBool(model, "isAdminMessage") || GetBool(model, "isPlaceholder") ||
        GetBool(model, "hasAttachment") || GetBool(model, "shouldHideMessageForViewer") ||
        GetInt(model, "messageEphemeralStatus") != 0 ||
        GetLong(model, "messageExpireTimestampMs") > 0 ||
        GetInt(model, "messageVisibleTimespanSec") > 0) return;
    id text = GetObject(model, "text");
    if (![text isKindOfClass:NSString.class] || [text length] == 0 || [text length] > 2048) return;
    // Bind to the first eligible conversation after the explicit test opt-in.
    if (!thread) { viewer = user; thread = chat; mailbox = box; boundController = controller; }
    if (!seen[key]) [order addObject:key];
    seen[key] = [text copy];
    while (order.count > 100) {
        NSString *oldest = order.firstObject;
        [seen removeObjectForKey:oldest]; [order removeObjectAtIndex:0];
    }
}
static BOOL Display(id self, SEL cmd, id model) {
    BOOL result = originalDisplay(self, cmd, model);
    if (!NSThread.isMainThread || !active || observing) return result;
    observing = YES;
    @try { Observe(self, model, result); }
    @catch (__unused NSException *exception) { EndSession(); }
    @finally { observing = NO; }
    return result;
}
static BOOL Install(void) {
    if (installed) return YES;
    NSBundle *bundle = NSBundle.mainBundle;
    if (![[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"589.0.0"] ||
        ![[[bundle objectForInfoDictionaryKey:@"CFBundleVersion"] description] isEqual:@"1127256955"]) return NO;
    Class controller = objc_getClass("MSGMessageListViewController");
    modelClass = objc_getClass("MSGTempMessageListItemModel");
    Method m = OwnMethod(controller, sel_registerName("isMessageModelDisplayable:"), "B24@0:8@16");
    if (!m || !modelClass) return NO;
    const char *bools[] = {"isUnsent", "isAdminMessage", "isPlaceholder", "hasAttachment", "shouldHideMessageForViewer"};
    const char *ints[] = {"mailboxType", "messageEphemeralStatus", "messageVisibleTimespanSec"};
    const char *longs[] = {"viewerId", "threadKey", "messageExpireTimestampMs"};
    const char *objects[] = {"messageId", "text"};
    for (size_t i=0; i<sizeof(bools)/sizeof(*bools); ++i) if (!OwnMethod(modelClass, sel_registerName(bools[i]), "B16@0:8")) return NO;
    for (size_t i=0; i<sizeof(ints)/sizeof(*ints); ++i) if (!OwnMethod(modelClass, sel_registerName(ints[i]), "i16@0:8")) return NO;
    for (size_t i=0; i<sizeof(longs)/sizeof(*longs); ++i) if (!OwnMethod(modelClass, sel_registerName(longs[i]), "q16@0:8")) return NO;
    for (size_t i=0; i<sizeof(objects)/sizeof(*objects); ++i) if (!OwnMethod(modelClass, sel_registerName(objects[i]), "@16@0:8")) return NO;
    originalDisplay = (DisplayFn)method_getImplementation(m);
    if (!originalDisplay) return NO;
    method_setImplementation(m, (IMP)Display);
    installed = YES;
    return YES;
}
static void ShowAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    sessionAlert = alert;
    [presenter presentViewController:alert animated:YES completion:nil];
}
void MSGPRecallSessionPresent(UIViewController *presenter) {
    if (!NSThread.isMainThread || !presenter) return;
    if (active) {
        NSString *message = recalled.count ? [recalled componentsJoinedByString:@"\n\n——\n\n"] : @"No recalled text observed in this session.";
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Local recalled text (test)" message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"End session and clear" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) { EndSession(); }]];
        sessionAlert = alert;
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Anti-Unsend session test" message:@"Only test with your own accounts or participants who agree. After starting, open the intended test chat first. Stores only eligible displayed text in memory, not photos or disappearing messages. The session clears when the app leaves the foreground. Messenger's original recall behavior is unchanged." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIViewController *weakPresenter = presenter;
    [alert addAction:[UIAlertAction actionWithTitle:@"Start test session" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        if (!Install()) {
            dispatch_async(dispatch_get_main_queue(), ^{ UIViewController *p = weakPresenter; if (p) ShowAlert(p, @"Unavailable", @"Expected Messenger 589.0.0 display methods were not found. No hook was installed."); });
            return;
        }
        if (!backgroundObserver) {
            backgroundObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                EndSession();
                [sessionAlert dismissViewControllerAnimated:NO completion:nil];
            }];
        }
        EndSession();
        seen = [NSMutableDictionary dictionary]; order = [NSMutableArray array];
        recalled = [NSMutableArray array]; recalledIDs = [NSMutableSet set];
        active = YES;
    }]];
    sessionAlert = alert;
    [presenter presentViewController:alert animated:YES completion:nil];
}
