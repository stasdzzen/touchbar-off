// Реальные AppKit views, fake backend: геометрия меню и состояния без ввода.
#define main app_entry_for_menu_test
#import "../TouchBarApp.m"
#undef main
#import "FakeKeyboardBackend.h"
#include <assert.h>

@interface MenuPanel : NSObject
@property BOOL accept;
@property int displayID;
@end
@implementation MenuPanel
- (int)getDFRDisplayID { return self.displayID; }
- (BOOL)turnOn { return self.accept; }
- (BOOL)turnOff { return self.accept; }
@end

@interface FakeLogin : NSObject
@property SMAppServiceStatus status;
@end
@implementation FakeLogin
- (BOOL)registerAndReturnError:(NSError **)error { (void)error; self.status = SMAppServiceStatusEnabled; return YES; }
- (BOOL)unregisterAndReturnError:(NSError **)error { (void)error; self.status = SMAppServiceStatusNotRegistered; return YES; }
@end

@interface MenuDelegate : AppDelegate
@property BOOL answer;
@property int confirmations;
@property int menuOpens;
@property int settingsOpened;
@property int panelErrors;
@property int keyboardErrors;
@end
@implementation MenuDelegate
- (BOOL)confirmPanelOn { self.confirmations++; return self.answer; }
- (NSArray<NSValue *> *)screenFrames {
    return @[[NSValue valueWithRect:NSMakeRect(0,0,800,600)], [NSValue valueWithRect:NSMakeRect(-640,0,640,480)]];
}
- (void)presentCleaningWindows {}
- (void)showMenuAtButton:(NSStatusBarButton *)button { (void)button; self.menuOpens++; }
- (void)openLoginSettings { self.settingsOpened++; }
- (void)showError:(NSString *)message { (void)message; self.panelErrors++; }
- (void)showKeyboardError:(NSString *)message { (void)message; self.keyboardErrors++; }
@end

static NSArray<NSValue *> *Frames(AppDelegate *app) {
    NSMutableArray<NSValue *> *frames = [NSMutableArray new];
    for (TBToggleRow *row in @[app.panelRow, app.keyboardRow, app.screenRow]) {
        [row layoutSubtreeIfNeeded];
        for (NSView *view in @[row, row.control, row.label, row.detail]) {
            [frames addObject:[NSValue valueWithRect:view.frame]];
        }
    }
    return frames;
}

static void StableGeometry(AppDelegate *app, NSSize size, NSArray<NSValue *> *frames) {
    [app.menu update];
    assert(NSEqualSizes(app.menu.size, size));
    assert([Frames(app) isEqualToArray:frames]);
    assert([app.panelRow.label.stringValue isEqualToString:@"Touch Bar"]);
    assert([app.keyboardRow.label.stringValue isEqualToString:NSLocalizedString(@"Чистка клавиатуры", nil)]);
    // Все menu item titles постоянны; меняются только поля фиксированного размера.
    for (NSMenuItem *item in app.menu.itemArray) {
        if (item.view) assert(item.title.length == 0);
    }
    for (TBToggleRow *row in @[app.panelRow, app.keyboardRow, app.screenRow]) {
        assert(NSMaxX(row.label.frame) <= NSMinX(row.control.frame));
        assert(NSMaxX(row.detail.frame) <= NSMinX(row.control.frame));
        assert(NSMaxX(row.control.frame) <= NSWidth(row.bounds));
        assert([row.control.accessibilityLabel isEqualToString:row.label.stringValue]);
        NSSize text = [row.detail.stringValue sizeWithAttributes:@{NSFontAttributeName: row.detail.font}];
        assert(text.width <= NSWidth(row.detail.bounds) - 4);
    }
}

// Фон для offscreen артефакта. Содержимое — те же AppKit rows, что в NSMenu.
@interface MenuPreview : NSView
@end
@implementation MenuPreview
- (void)drawRect:(NSRect)dirtyRect {
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(dirtyRect);
}
@end

static void Render(NSString *appearanceName, NSString *suffix, BOOL enabled, BOOL locked) {
    FakeKeyboardBackend *backend = [FakeKeyboardBackend new];
    backend.permission = backend.create = backend.enableOnStart = YES;
    MenuDelegate *app = [MenuDelegate new];
    app.keyboardLock = [[TBKeyboardLock alloc] initWithBackend:backend];
    app.ready = YES;
    app.enabled = enabled;
    [app createMenu];
    if (locked) assert([app.keyboardLock lock]);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    MenuPreview *preview = [[MenuPreview alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    window.contentView = preview;
    window.appearance = [NSAppearance appearanceNamed:appearanceName];
    NSMenuItem *modes = app.menu.itemArray.firstObject;
    NSView *surface = modes.view;
    assert([surface isKindOfClass:TBMenuSurface.class]);
    modes.view = nil;
    surface.frame = preview.bounds;
    [preview addSubview:surface];
    [window.appearance performAsCurrentDrawingAppearance:^{
        [preview layoutSubtreeIfNeeded];
        NSBitmapImageRep *bitmap = [preview bitmapImageRepForCachingDisplayInRect:preview.bounds];
        assert(bitmap);
        [preview cacheDisplayInRect:preview.bounds toBitmapImageRep:bitmap];
        assert(NSEqualRects(app.panelRow.frame, NSMakeRect(0, 104, 304, 52)));
        assert(NSEqualRects(app.keyboardRow.frame, NSMakeRect(0, 52, 304, 52)));
        assert(NSEqualRects(app.screenRow.frame, NSMakeRect(0, 0, 304, 52)));
        NSString *file = [NSString stringWithFormat:@"build/tests/menu-%@-%@.png", suffix, locked ? @"on" : @"off"];
        assert([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES]);
    }];
    [app.keyboardLock unlock];
    [window close];
}

static void PressEscape(FakeKeyboardBackend *backend) {
    CGEventRef key = CGEventCreateKeyboardEvent(NULL, 53, true);
    assert(key && backend.handler(kCGEventKeyDown, key) == NULL);
    CFRelease(key);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

static void TestMaintenance(void) {
    TBMaintenance *cleanup = [TBMaintenance new];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *domain = [@"local.maccleanup.fixture." stringByAppendingString:NSUUID.UUID.UUIDString];
    cleanup.domains = @[domain, [domain stringByAppendingString:@".old"]];
    cleanup.library = [fm.temporaryDirectory URLByAppendingPathComponent:domain];
    cleanup.temporary = [cleanup.library URLByAppendingPathComponent:@"tmp"];
    cleanup.defaults = [[NSUserDefaults alloc] initWithSuiteName:domain];
    NSURL *sentinel = [cleanup.library URLByAppendingPathComponent:@"Caches/other.app"];
    for (NSString *name in cleanup.domains) {
        [cleanup.defaults setPersistentDomain:@{@"TouchBarEnabled":@YES} forName:name];
        for (NSString *folder in @[@"Caches", @"HTTPStorages", @"Application Support", @"tmp"]) {
            NSURL *dir = [[cleanup.library URLByAppendingPathComponent:folder] URLByAppendingPathComponent:name];
            assert([fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil]);
            assert([@"fixture" writeToURL:[dir URLByAppendingPathComponent:@"data"] atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        }
    }
    assert([@"keep" writeToURL:sentinel atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    for (int remove = 0; remove <= 1; remove++) {
        NSAlert *alert = [cleanup confirmationForRemoval:remove bundleURL:NSBundle.mainBundle.bundleURL];
        assert(alert.buttons.count == 2 && alert.buttons[1].hasDestructiveAction);
        assert([alert.buttons[0].keyEquivalent isEqualToString:@"\r"]);
        assert(!alert.buttons[1].keyEquivalent.length);
        assert(alert.buttons[0].hasDestructiveAction == NO);
    }
    assert(![cleanup clearData].count);
    assert(![cleanup clearData].count);
    assert([fm fileExistsAtPath:sentinel.path]);
    for (NSString *name in cleanup.domains) {
        assert(![cleanup.defaults persistentDomainForName:name].count);
        for (NSString *folder in @[@"Caches", @"HTTPStorages", @"Application Support", @"tmp"])
            assert(![fm fileExistsAtPath:[[cleanup.library URLByAppendingPathComponent:folder] URLByAppendingPathComponent:name].path]);
    }
    assert([fm removeItemAtURL:cleanup.library error:nil]);
    puts("OK: isolated current and legacy domains, caches, temporary items, confirmation defaults and unrelated files.");
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    TestMaintenance();
    AppDelegate *recovery = [AppDelegate new];
    NSAlert *confirmation = recovery.accessResetConfirmation;
    assert(confirmation.buttons.count == 2 && confirmation.buttons[1].hasDestructiveAction);
    assert([confirmation.buttons[0].keyEquivalent isEqualToString:@"\r"]);
    assert(!confirmation.buttons[1].keyEquivalent.length);
    NSTask *task = recovery.accessResetTask;
    assert([task.executableURL.path isEqualToString:@"/usr/bin/tccutil"]);
    assert(([task.arguments isEqual:@[@"reset", @"Accessibility", @"com.dzzen.maccleanup"]]));
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *language = [defaults stringForKey:@"TestLanguage"];
    if (language) {
        BOOL english = [language isEqualToString:@"en"];
        NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
        assert([name isEqualToString:(english ? @"Mac Cleanup" : @"Чистка мака")]);
        assert([NSLocalizedString(@"Чистка экрана", nil) isEqualToString:(english ? @"Clean Screen" : @"Чистка экрана")]);
        NSLog(@"%@ / %@", name, NSLocalizedString(@"Чистка экрана", nil));
    }
    NSUserDefaults *isolated = [[NSUserDefaults alloc] initWithSuiteName:@"local.maccleanup.tests.migration"];
    [isolated removeObjectForKey:@"TouchBarEnabled"];
    [isolated setBool:NO forKey:@"ConfirmTouchBarOn"];
    ImportPanelSettings(isolated, @{@"TouchBarEnabled":@YES, @"ConfirmTouchBarOn":@YES, @"Locked":@YES});
    assert([isolated boolForKey:@"TouchBarEnabled"] && ![isolated boolForKey:@"ConfirmTouchBarOn"]);
    assert(![isolated objectForKey:@"Locked"]);
    [isolated removePersistentDomainForName:@"local.maccleanup.tests.migration"];
    id previous = [defaults objectForKey:@"TouchBarEnabled"];
    FakeKeyboardBackend *backend = [FakeKeyboardBackend new];
    backend.permission = backend.create = backend.enableOnStart = YES;
    MenuDelegate *app = [MenuDelegate new];
    app.keyboardLock = [[TBKeyboardLock alloc] initWithBackend:backend];
    MenuPanel *panel = [MenuPanel new];
    panel.accept = YES;
    panel.displayID = 3;
    app.brightnessClient = panel;
    [app createMenu];
    assert(backend.permissionCalls > 0 && backend.startCalls == 0);
    backend.permission = NO;
    [app menuNeedsUpdate:app.menu];
    assert([app.keyboardRow.detail.stringValue isEqualToString:NSLocalizedString(@"Нужен доступ", nil)]);
    assert([app.screenRow.detail.stringValue isEqualToString:app.keyboardRow.detail.stringValue]);
    backend.permission = YES;
    [app applicationDidBecomeActive:[NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:nil]];
    assert([app.keyboardRow.detail.stringValue isEqualToString:NSLocalizedString(@"Клавиши работают", nil)]);
    assert(backend.startCalls == 0);
    [app.menu update];
    NSSize size = app.menu.size;
    NSArray<NSValue *> *frames = Frames(app);
    assert(!app.toggle.enabled && !app.keyboardLock.isLocked);
    StableGeometry(app, size, frames);
    app.ready = YES;
    for (int panelState = 0; panelState < 2; panelState++) {
        for (int keyboardState = 0; keyboardState < 2; keyboardState++) {
            app.toggle.state = panelState ? NSControlStateValueOn : NSControlStateValueOff;
            [app togglePanel:app.toggle];
            app.keyboardToggle.state = keyboardState ? NSControlStateValueOn : NSControlStateValueOff;
            [app toggleKeyboard:app.keyboardToggle];
            assert(app.enabled == (BOOL)panelState && app.keyboardLock.isLocked == (BOOL)keyboardState);
            assert(app.toggle.state == (panelState ? NSControlStateValueOn : NSControlStateValueOff));
            assert(app.keyboardToggle.state == (keyboardState ? NSControlStateValueOn : NSControlStateValueOff));
            StableGeometry(app, size, frames);
        }
    }
    // AppKit уже переместил thumb: отказ возвращает фактическое состояние.
    panel.accept = NO;
    app.toggle.state = NSControlStateValueOff;
    [app togglePanel:app.toggle];
    assert(app.panelErrors == 1 && app.enabled && app.toggle.state == NSControlStateValueOn);
    StableGeometry(app, size, frames);
    panel.displayID = 0;
    app.toggle.state = NSControlStateValueOff;
    [app togglePanel:app.toggle];
    assert(app.panelErrors == 2 && app.toggle.state == NSControlStateValueOn);
    assert(!app.toggle.enabled && app.panelMissing);
    [app menuNeedsUpdate:app.menu];
    assert(app.panelErrors == 2 && !app.toggle.enabled);
    panel.displayID = 3;
    panel.accept = YES;
    [app menuNeedsUpdate:app.menu];
    assert(app.toggle.enabled && app.enabled && !app.panelRejected);
    app.ready = NO;
    [app updateUI];
    assert(!app.toggle.enabled);
    StableGeometry(app, size, frames);

    [app.keyboardLock unlock];
    for (int failure = 0; failure < 3; failure++) {
        backend.permission = failure != 0;
        backend.create = failure != 1;
        backend.enableOnStart = failure != 2;
        app.keyboardToggle.state = NSControlStateValueOn;
        [app toggleKeyboard:app.keyboardToggle];
        assert(!app.keyboardLock.isLocked && app.keyboardToggle.state == NSControlStateValueOff);
        NSString *stage = @[@"accessibility", @"create", @"enable"][failure];
        assert([app.keyboardLock.failureStage isEqualToString:stage]);
        assert([app.cleaningDiagnostic containsString:stage]);
        assert([app.cleaningDiagnostic containsString:failure ? @"AX=yes" : @"AX=no"]);
        StableGeometry(app, size, frames);
    }
    assert(app.keyboardErrors == 3);
    backend.permission = backend.create = backend.enableOnStart = YES;
    app.keyboardToggle.state = NSControlStateValueOn;
    [app toggleKeyboard:app.keyboardToggle];
    backend.active = NO;
    [app menuNeedsUpdate:app.menu];
    assert(app.keyboardToggle.state == NSControlStateValueOff);
    StableGeometry(app, size, frames);
    app.ready = YES;
    assert([app.keyboardLock lock]);
    for (NSNumber *type in @[@(NSEventTypeLeftMouseUp), @(NSEventTypeRightMouseUp)]) {
        NSEvent *event = [NSEvent mouseEventWithType:type.integerValue location:NSZeroPoint modifierFlags:0
            timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:0];
        BOOL previousMode = app.enabled;
        [app handleStatusEvent:event button:nil];
        assert(app.menuOpens == 1 && app.keyboardLock.isLocked);
        assert((previousMode != app.enabled) == (event.type == NSEventTypeRightMouseUp));
    }
    [app.keyboardLock unlock];
    assert([app applyEnabled:NO]);
    id protection = [defaults objectForKey:@"ConfirmTouchBarOn"];
    if (!app.protectionItem.state) [app toggleProtection:nil];
    MenuDelegate *restart = [MenuDelegate new];
    [restart createMenu];
    assert(restart.protectionItem.state == NSControlStateValueOn);
    assert(![app applyEnabled:YES] && !app.enabled && app.confirmations == 1);
    app.answer = YES;
    assert([app applyEnabled:YES] && app.confirmations == 2);
    [app restorePanel];
    assert(app.confirmations == 2 && app.protectionItem.state);
    [app toggleProtection:nil];
    assert(![defaults boolForKey:@"ConfirmTouchBarOn"]);
    if (protection) [defaults setObject:protection forKey:@"ConfirmTouchBarOn"];
    else [defaults removeObjectForKey:@"ConfirmTouchBarOn"];

    backend.permission = NO;
    app.screenRow.control.state = NSControlStateValueOn;
    [app toggleScreen:app.screenRow.control];
    assert(!app.screenRow.control.state);
    assert(!app.windows.count && !app.keyboardLock.isLocked);
    backend.permission = YES;
    [app startCleaning:nil];
    assert(app.windows.count == 2 && app.keyboardLock.isLocked);
    assert(!app.updateItem.enabled);
    [app updateHold:YES now:1];
    [app updateHold:NO now:3];
    [app updateHold:YES now:4];
    [app updateHold:YES now:6.99];
    assert(app.windows.count == 2 && app.keyboardLock.isLocked);
    [app updateHold:YES now:7];
    assert(!app.windows.count && !app.keyboardLock.isLocked);
    [app startCleaning:nil];
    [app checkUpdates:app.updateItem];
    assert(!app.updater);
    CleaningWindow *window = app.windows.firstObject;
    [window hideButton];
    [window revealButton];
    assert(!window.finish.hidden);
    [window.finish performClick:nil];
    assert(app.updateItem.enabled && !app.updater);
    assert(!app.windows.count && !app.keyboardLock.isLocked);
    assert([app.keyboardLock lock]);
    PressEscape(backend);
    assert(app.keyboardLock.isLocked);
    assert(!app.updateItem.enabled);
    [app checkUpdates:app.updateItem];
    assert(!app.updater);
    [app startCleaning:nil];
    PressEscape(backend);
    assert(!app.windows.count && app.keyboardLock.isLocked && !app.screenRow.control.state);
    [app.keyboardLock unlock];
    app.screenRow.control.state = NSControlStateValueOn;
    [app toggleScreen:app.screenRow.control];
    assert(app.windows.count == 2 && app.screenRow.control.state);
    PressEscape(backend);
    assert(!app.windows.count && !app.keyboardLock.isLocked && !app.screenRow.control.state);
    [app startCleaning:nil];
    [app unlockKeyboardForLifecycle:nil];
    assert(!app.windows.count && !app.keyboardLock.isLocked);
    [app startCleaning:nil];
    backend.active = NO;
    assert(!app.keyboardLock.isLocked && !app.windows.count);

    FakeLogin *login = [FakeLogin new];
    app.loginService = (id)login;
    [app toggleLogin:nil];
    assert(login.status == SMAppServiceStatusEnabled && app.loginItem.state == NSControlStateValueOn);
    [app toggleLogin:nil];
    assert(login.status == SMAppServiceStatusNotRegistered && app.loginItem.state == NSControlStateValueOff);
    login.status = SMAppServiceStatusRequiresApproval;
    [app menuNeedsUpdate:app.menu];
    assert([app.loginItem.title isEqualToString:NSLocalizedString(@"Разрешить автозапуск…", nil)]);
    [app toggleLogin:nil];
    assert(app.settingsOpened == 1 && login.status == SMAppServiceStatusRequiresApproval);
    login.status = SMAppServiceStatusEnabled;
    [app menuNeedsUpdate:app.menu];
    assert(app.loginItem.state == NSControlStateValueOn);
    StableGeometry(app, size, frames);
    for (NSString *appearance in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        NSString *suffix = [appearance isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark";
        Render(appearance, suffix, NO, NO);
        Render(appearance, suffix, YES, YES);
    }
    if (previous) [defaults setObject:previous forKey:@"TouchBarEnabled"];
    else [defaults removeObjectForKey:@"TouchBarEnabled"];
    puts("OK: NSSwitch states/errors, постоянные NSMenu size и frames во всех состояниях; AppKit PNG light/dark без DFR/event tap.");
} return 0; }
