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
static UIView *recallPanel;
static UILabel *recallStatus;
static UITextView *recallText;
static NSUInteger sessionGeneration;
static BOOL panelUpdatePending;

// All observation/session state is confined to the main thread.
static void EndSession(void) {
    active = NO; viewer = 0; thread = 0; mailbox = 0;
    ++sessionGeneration;
    panelUpdatePending = NO;
    recallText.text = @"";
    [recallPanel removeFromSuperview];
    recallPanel = nil; recallText = nil; recallStatus = nil;
    boundController = nil;
    [seen removeAllObjects]; [order removeAllObjects];
    [recalled removeAllObjects]; [recalledIDs removeAllObjects];
}

// Render only on the explicitly opted-in, bound chat controller. Do not
// change the message list, its original display decisions or the native recall.
static void RefreshRecallPanel(UIViewController *controller) {
    if (!active || !controller || boundController != controller ||
        !controller.isViewLoaded || !controller.view.window ||
        UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    UIView *host = controller.view;
    if (!recallPanel || recallPanel.superview != host) {
        [recallPanel removeFromSuperview];
        UIView *panel = [[UIView alloc] init];
        panel.translatesAutoresizingMaskIntoConstraints = NO;
        panel.backgroundColor = UIColor.secondarySystemBackgroundColor;
        panel.layer.cornerRadius = 12.0;
        panel.layer.borderWidth = 1.0;
        panel.layer.borderColor = UIColor.separatorColor.CGColor;
        panel.clipsToBounds = YES;

        UILabel *status = [[UILabel alloc] init];
        status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        status.textColor = UIColor.labelColor;
        status.numberOfLines = 2;
        UIButton *end = [UIButton buttonWithType:UIButtonTypeSystem];
        [end setTitle:@"End test" forState:UIControlStateNormal];
        [end setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [end setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [end addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
            EndSession();
        }] forControlEvents:UIControlEventTouchUpInside];

        UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[status, end]];
        header.axis = UILayoutConstraintAxisHorizontal;
        header.alignment = UIStackViewAlignmentCenter;
        header.spacing = 8.0;

        UITextView *body = [[UITextView alloc] init];
        body.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        body.textColor = UIColor.labelColor;
        body.backgroundColor = UIColor.clearColor;
        body.editable = NO;
        body.selectable = NO;
        body.scrollEnabled = YES;
        body.textContainerInset = UIEdgeInsetsMake(2, 0, 2, 0);
        body.textContainer.lineFragmentPadding = 0;

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, body]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 4.0;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [panel addSubview:stack];
        [host addSubview:panel];
        UILayoutGuide *safe = host.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [panel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
            [panel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
            [panel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
            [panel.heightAnchor constraintEqualToConstant:132],
            [stack.topAnchor constraintEqualToAnchor:panel.topAnchor constant:8],
            [stack.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-8],
            [stack.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:10],
            [stack.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-10]
        ]];
        recallPanel = panel;
        recallStatus = status;
        recallText = body;
    }
    recallStatus.text = [NSString stringWithFormat:@"Recall test · %lu captured · %lu recalled",
                        (unsigned long)seen.count, (unsigned long)recalled.count];
    recallText.text = recalled.count
        ? [recalled componentsJoinedByString:@"\n\n— Recalled text —\n"]
        : @"No recalled text observed yet. Waiting for the test chat.";
    if (recalled.count) [recallText scrollRangeToVisible:NSMakeRange(recallText.text.length, 0)];
}

// Do not add views synchronously inside the host's display predicate.
static void ScheduleRecallPanel(UIViewController *controller) {
    if (panelUpdatePending) return;
    panelUpdatePending = YES;
    NSUInteger generation = sessionGeneration;
    __weak UIViewController *weakController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != sessionGeneration) return;
        panelUpdatePending = NO;
        RefreshRecallPanel(weakController);
    });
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
    if (thread && (thread != chat || mailbox != box)) {
        // The same controller might have been reused for another conversation.
        // Fail closed instead of showing the old chat's text there.
        EndSession();
        return;
    }
    id value = GetObject(model, "messageId");
    if (![value isKindOfClass:NSString.class] || [value length] == 0 || [value length] > 512) return;
    NSString *key = [value copy];
    if (GetBool(model, "isUnsent")) {
        NSString *old = seen[key];
        if (!old || [recalledIDs containsObject:key]) return;
        [seen removeObjectForKey:key]; [order removeObject:key];
        if (recalled.count >= 12) return;
        [recalledIDs addObject:key]; [recalled addObject:old];
        ScheduleRecallPanel(controller);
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
    ScheduleRecallPanel(controller);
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
        NSString *message = [NSString stringWithFormat:@"Captured: %lu\nRecalled: %lu\n\nResults are shown in the test conversation itself. If both counts are zero, the display observer has not captured an eligible message.", (unsigned long)seen.count, (unsigned long)recalled.count];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Recall session status" message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"End session and clear" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) { EndSession(); }]];
        sessionAlert = alert;
        [presenter presentViewController:alert animated:YES completion:nil];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Anti-Unsend session test" message:@"Only test with your own accounts or participants who agree. After starting, open the intended test chat first. A small panel in the chat shows eligible recalled text and capture counts. Stores only eligible displayed text in memory, not photos or disappearing messages. The session clears when the app leaves the foreground. Messenger's original recall behavior is unchanged." preferredStyle:UIAlertControllerStyleAlert];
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
