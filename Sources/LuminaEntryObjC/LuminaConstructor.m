#import "LuminaEntryObjC.h"
#import <TargetConditionals.h>
#import <os/log.h>

NSString *const LuminaKitEntryStatusNotification = @"com.luminakit.entry.didLoad";

static BOOL gLuminaDidLoad = NO;

BOOL LuminaKitEntryDidLoad(void) {
    return gLuminaDidLoad;
}

__attribute__((constructor))
static void LuminaKitMinimalEntryConstructor(void) {
    @autoreleasepool {
        gLuminaDidLoad = YES;
#if TARGET_OS_IPHONE
        os_log_t logger = os_log_create("com.luminakit", "Entry");
        os_log_info(logger, "LuminaKit minimal M0 entry loaded (no host hooks active).");
        dispatch_async(dispatch_get_main_queue(), ^{
            Class bootstrapClass = NSClassFromString(@"LKBootstrap");
            SEL sel = NSSelectorFromString(@"bootstrap");
            if (bootstrapClass && [bootstrapClass respondsToSelector:sel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [bootstrapClass performSelector:sel];
#pragma clang diagnostic pop
            }
        });
#endif
    }
}
