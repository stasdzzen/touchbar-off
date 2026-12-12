// Isolated app bundle only. No Touch Bar, login service or keyboard tap.
#define main unused_app_main
#import "../TouchBarApp.m"
#undef main

@interface SmokeDelegate : AppDelegate
@end
@implementation SmokeDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    if ([version isEqualToString:@"11"]) {
        NSURL *marker = [[NSBundle.mainBundle.bundleURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"restarted"];
        [version writeToURL:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [NSApp terminate:nil];
        return;
    }
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        NSWindow *window = NSApp.modalWindow;
        if (!window) return;
        NSButton *button = (NSButton *)window.defaultButtonCell.controlView;
        if ([button.title isEqualToString:NSLocalizedString(@"Обновить", nil)]) {
            NSLog(@"Confirming %@", button.title);
            [timer invalidate];
            [button performClick:nil];
        } else {
            for (NSView *view in window.contentView.subviews)
                if ([view isKindOfClass:NSTextField.class]) NSLog(@"%@", [(NSTextField *)view stringValue]);
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
    [self checkUpdates:nil];
}
@end
int main(void) { @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    __attribute__((objc_precise_lifetime)) SmokeDelegate *delegate = [SmokeDelegate new];
    app.delegate = delegate;
    [app run];
} return 0; }
