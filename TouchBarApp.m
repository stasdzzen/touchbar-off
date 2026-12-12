// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>
#import "KeyboardLock.h"
#import <ServiceManagement/ServiceManagement.h>
#include <dlfcn.h>
#import "CleaningWindow.h"

// Сигнатуры сверены с Objective-C runtime на macOS 26.6.2.
@interface NSObject (DFRBrightnessAPI)
- (void)scheduleWithDispatchQueue:(dispatch_queue_t)queue;
- (void)unscheduleWithDispatchQueue:(dispatch_queue_t)queue;
- (int)getDFRDisplayID;
- (BOOL)turnOff;
- (BOOL)turnOn;
@end

// Постоянная геометрия: изменение состояния меняет текст, но не размер меню.
@interface TBToggleRow : NSView
@property NSSwitch *control;
@property NSTextField *label;
@property NSTextField *detail;
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol color:(NSColor *)color target:(id)target action:(SEL)action;
@end

@implementation TBToggleRow
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol color:(NSColor *)color target:(id)target action:(SEL)action {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 320, 64)])) {
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(15, 15, 34, 34)];
        icon.wantsLayer = YES;
        icon.layer.cornerRadius = 10;
        icon.contentTintColor = NSColor.whiteColor;
        icon.layer.backgroundColor = color.CGColor;
        icon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightMedium];
        [self addSubview:icon];

        _control = [NSSwitch new];
        [_control sizeToFit];
        _control.frameOrigin = NSMakePoint(304 - NSWidth(_control.frame), floor((64 - NSHeight(_control.frame)) / 2));
        _control.autoresizingMask = NSViewMinXMargin;
        _control.target = target;
        _control.action = action;
        _control.accessibilityLabel = title;
        [self addSubview:_control];
        _label = [NSTextField labelWithString:title];
        _label.frame = NSMakeRect(59, 33, 187, 19);
        _label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        _label.textColor = NSColor.labelColor;
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_label];
        _detail = [NSTextField labelWithString:@""];
        _detail.frame = NSMakeRect(59, 13, 187, 17);
        _detail.font = [NSFont systemFontOfSize:12];
        _detail.textColor = NSColor.secondaryLabelColor;
        _detail.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_detail];
    }
    return self;
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property NSStatusItem *statusItem;
@property NSMenu *menu;
@property NSSwitch *toggle;
@property NSSwitch *keyboardToggle;
@property TBToggleRow *panelRow;
@property TBToggleRow *keyboardRow;
@property TBKeyboardLock *keyboardLock;
@property id brightnessClient;
@property BOOL enabled;
@property BOOL ready;
@property BOOL panelMissing;
@property BOOL panelRejected;
@property TBToggleRow *screenRow;
@property NSMenuItem *protectionItem;
@property NSArray<CleaningWindow *> *windows;
@property BOOL restoreKeyboardLock;
@property NSMenuItem *loginItem;
@property SMAppService *loginService;
@end

@implementation AppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    // По умолчанию сохраняем выбранное владельцем гашение панели.
    self.enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"TouchBarEnabled"];
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSImage *icon = [[NSBundle mainBundle] imageForResource:@"MenuIcon"];
    icon.size = NSMakeSize(20, 18);
    icon.template = YES;
    self.statusItem.button.image = icon;
    if (!icon) self.statusItem.button.title = @"TB";
    self.statusItem.button.accessibilityLabel = @"Touch Bar";
    self.loginService = SMAppService.mainAppService;
    [self createMenu];
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(statusClick:);
    [self.statusItem.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(finishCleaning:)
        name:NSApplicationDidChangeScreenParametersNotification object:nil];

    // Lifecycle клавиатуры независим от наличия клиента Touch Bar.
    NSNotificationCenter *workspaceCenter = [[NSWorkspace sharedWorkspace] notificationCenter];
    [workspaceCenter addObserver:self selector:@selector(unlockKeyboardForLifecycle:) name:NSWorkspaceWillSleepNotification object:nil];
    [workspaceCenter addObserver:self selector:@selector(unlockKeyboardForLifecycle:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];

    void *framework = dlopen("/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness", RTLD_NOW | RTLD_LOCAL);
    Class clientClass = framework ? NSClassFromString(@"DFRBrightnessClient") : Nil;
    self.brightnessClient = clientClass ? [[clientClass alloc] init] : nil;
    for (NSString *name in @[@"scheduleWithDispatchQueue:", @"unscheduleWithDispatchQueue:", @"getDFRDisplayID", @"turnOff", @"turnOn"]) {
        if (![self.brightnessClient respondsToSelector:NSSelectorFromString(name)]) {
            self.brightnessClient = nil;
            [self updateUI];
            return;
        }
    }
    [self updateUI];
    [self.brightnessClient scheduleWithDispatchQueue:dispatch_get_main_queue()];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        self.ready = YES;
        [self restorePanel];
    });
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(woke:) name:NSWorkspaceDidWakeNotification object:nil];
}

// Можно создать настоящее меню в тесте с fake backend, без DFR и event tap.
- (void)createMenu {
    self.menu = [NSMenu new];
    self.menu.autoenablesItems = NO;
    self.menu.delegate = self;
    self.menu.minimumWidth = 340; // Запас под колонку галочек AppKit.

    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"Mac Cleanup";
    NSMenuItem *heading = [self.menu addItemWithTitle:name action:nil keyEquivalent:@""];
    heading.enabled = NO;
    heading.image = [NSBundle.mainBundle imageForResource:@"AppIcon"];
    heading.image.size = NSMakeSize(20, 20);

    self.panelRow = [[TBToggleRow alloc] initWithTitle:@"Touch Bar" symbol:@"power" color:NSColor.systemIndigoColor target:self action:@selector(togglePanel:)];
    self.toggle = self.panelRow.control;
    NSMenuItem *control = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    control.view = self.panelRow;
    [self.menu addItem:control];

    self.keyboardRow = [[TBToggleRow alloc] initWithTitle:NSLocalizedString(@"Чистка клавиатуры", nil) symbol:@"keyboard" color:[NSColor colorWithSRGBRed:0 green:0.53 blue:0.55 alpha:1] target:self action:@selector(toggleKeyboard:)];
    self.keyboardToggle = self.keyboardRow.control;
    NSMenuItem *keyboardControl = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    keyboardControl.view = self.keyboardRow;
    [self.menu addItem:keyboardControl];
    if (!self.keyboardLock) self.keyboardLock = [TBKeyboardLock new];
    __weak AppDelegate *weakSelf = self;
    self.keyboardLock.stateChanged = ^{ [weakSelf updateKeyboardUI]; };

    self.screenRow = [[TBToggleRow alloc] initWithTitle:NSLocalizedString(@"Чистка экрана", nil)
        symbol:@"display" color:NSColor.systemBlueColor target:self action:@selector(toggleScreen:)];
    self.screenRow.detail.stringValue = NSLocalizedString(@"Выход по Esc или мышью", nil);
    self.screenRow.control.accessibilityHelp = self.screenRow.detail.stringValue;
    self.screenRow.control.toolTip = NSLocalizedString(@"Чёрный экран и блокировка всех клавиатур. Двигайте мышью, чтобы увидеть кнопку выхода.", nil);
    NSMenuItem *screen = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    screen.view = self.screenRow;
    [self.menu addItem:screen];

    [self.menu addItem:NSMenuItem.separatorItem];
    self.protectionItem = [self.menu addItemWithTitle:NSLocalizedString(@"Защита Touch Bar", nil) action:@selector(toggleProtection:) keyEquivalent:@""];
    self.protectionItem.target = self;
    self.protectionItem.toolTip = NSLocalizedString(@"Запрашивать подтверждение перед включением Touch Bar", nil);
    self.protectionItem.state = [NSUserDefaults.standardUserDefaults boolForKey:@"ConfirmTouchBarOn"] ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Запускать при входе", nil) action:@selector(toggleLogin:) keyEquivalent:@""];
    self.loginItem.target = self;
    [self.menu addItem:self.loginItem];
    [self updateLoginItem];
    [self.menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *updates = [self.menu addItemWithTitle:NSLocalizedString(@"Проверить обновления…", nil) action:@selector(checkUpdates:) keyEquivalent:@""];
    updates.image = [NSImage imageWithSystemSymbolName:@"arrow.triangle.2.circlepath" accessibilityDescription:nil];
    updates.target = self;
    NSMenuItem *website = [[NSMenuItem alloc] initWithTitle:@"Dzzen.com" action:@selector(openWebsite:) keyEquivalent:@""];
    website.image = [NSImage imageWithSystemSymbolName:@"arrow.up.right.square" accessibilityDescription:nil];
    website.target = self;
    [self.menu addItem:website];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Закрыть приложение", nil) action:@selector(quit:) keyEquivalent:@"q"];
    quit.image = [NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:nil];
    quit.target = self;
    [self.menu addItem:quit];
    [self updateUI];
    [self updateKeyboardUI];
}

- (void)updateUI {
    self.toggle.state = self.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.toggle.enabled = self.ready && !self.panelMissing;
    NSString *detail = self.enabled ? NSLocalizedString(@"Включён", nil) : NSLocalizedString(@"Выключен", nil);
    if (!self.ready) detail = self.brightnessClient ? NSLocalizedString(@"Подключение…", nil) : NSLocalizedString(@"Недоступен", nil);
    else if (self.panelMissing) detail = NSLocalizedString(@"Панель не найдена", nil);
    else if (self.panelRejected) detail = NSLocalizedString(@"Команда отклонена", nil);
    self.panelRow.detail.stringValue = detail;
    self.toggle.accessibilityHelp = NSLocalizedString(@"Включить или погасить панель. Выбор сохраняется.", nil);
    [self updateStatusItem];
}

- (void)restorePanel {
    [self applyEnabled:self.enabled interactive:NO];
}

- (BOOL)applyEnabled:(BOOL)enabled {
    return [self applyEnabled:enabled interactive:YES];
}

- (BOOL)applyEnabled:(BOOL)enabled interactive:(BOOL)interactive {
    self.panelMissing = self.ready && [self.brightnessClient getDFRDisplayID] <= 0;
    if (!self.ready || self.panelMissing) {
        [self updateUI];
        if (interactive) [self showError:NSLocalizedString(@"Дисплей Touch Bar пока недоступен. Откройте меню ещё раз.", nil)];
        return NO;
    }
    if (interactive && enabled && !self.enabled && self.protectionItem.state == NSControlStateValueOn && ![self confirmPanelOn]) {
        [self updateUI];
        return NO;
    }
    self.panelRejected = !(enabled ? [self.brightnessClient turnOn] : [self.brightnessClient turnOff]);
    if (self.panelRejected) {
        [self updateUI];
        if (interactive) [self showError:NSLocalizedString(@"macOS отклонила команду. Предыдущее положение переключателя сохранено.", nil)];
        return NO;
    }
    self.enabled = enabled;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"TouchBarEnabled"];
    [self updateUI];
    return YES;
}

- (void)togglePanel:(id)sender {
    (void)sender;
    [self applyEnabled:self.toggle.state == NSControlStateValueOn];
}

- (void)updateStatusItem {
    NSStatusBarButton *button = self.statusItem.button;
    if (!button) return;
    BOOL locked = self.keyboardToggle.state == NSControlStateValueOn;
    button.toolTip = [NSString stringWithFormat:@"Touch Bar — %@\n%@%@",
        self.panelRow.detail.stringValue, locked ? NSLocalizedString(@"Клавиатура заблокирована", nil) : NSLocalizedString(@"Клавиатура доступна", nil),
        self.toggle.enabled ? NSLocalizedString(@"\nПравый клик переключает Touch Bar", nil) : @""];
    button.accessibilityLabel = button.toolTip;
}

- (void)updateKeyboardUI {
    BOOL locked = self.keyboardLock.isLocked;
    if (!locked && self.windows.count) [self finishCleaning:nil];
    self.keyboardToggle.state = locked ? NSControlStateValueOn : NSControlStateValueOff;
    self.keyboardRow.detail.stringValue = locked ? NSLocalizedString(@"Заблокирована", nil) : NSLocalizedString(@"Клавиши работают", nil);
    self.keyboardToggle.accessibilityHelp = NSLocalizedString(@"Выключите трекпадом или мышью, чтобы снова печатать.", nil);
    self.keyboardRow.detail.toolTip = self.keyboardLock.status;
    self.keyboardToggle.toolTip = self.keyboardLock.status;
    [self updateStatusItem];
}

- (void)statusClick:(NSStatusBarButton *)button {
    [self handleStatusEvent:NSApp.currentEvent button:button];
}

- (void)handleStatusEvent:(NSEvent *)event button:(NSStatusBarButton *)button {
    if (event.type == NSEventTypeRightMouseUp ||
        (event.type == NSEventTypeLeftMouseUp && (event.modifierFlags & NSEventModifierFlagControl))) {
        [self applyEnabled:!self.enabled];
        return;
    }
    [self showMenuAtButton:button];
}

- (void)showMenuAtButton:(NSStatusBarButton *)button {
    [button highlight:YES];
    CGFloat y = button.isFlipped ? NSMaxY(button.bounds) + 2 : NSMinY(button.bounds) - 2;
    [self.menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, y) inView:button];
    [button highlight:NO];
}

- (void)updateLoginItem {
    SMAppServiceStatus status = self.loginService.status;
    self.loginItem.state = status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginItem.title = status == SMAppServiceStatusRequiresApproval ?
        NSLocalizedString(@"Разрешить автозапуск…", nil) : NSLocalizedString(@"Запускать при входе", nil);
}

- (void)openLoginSettings {
    [SMAppService openSystemSettingsLoginItems];
}

- (void)toggleLogin:(id)sender {
    (void)sender;
    SMAppServiceStatus status = self.loginService.status;
    if (status == SMAppServiceStatusRequiresApproval) {
        [self openLoginSettings];
        return;
    }
    NSError *error = nil;
    BOOL success = status == SMAppServiceStatusEnabled ?
        [self.loginService unregisterAndReturnError:&error] : [self.loginService registerAndReturnError:&error];
    [self updateLoginItem];
    if (self.loginService.status == SMAppServiceStatusRequiresApproval) {
        [self openLoginSettings];
    } else if (!success) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = NSLocalizedString(@"Не удалось изменить автозапуск", nil);
        alert.informativeText = error.localizedDescription ?: NSLocalizedString(@"Проверьте объекты входа в настройках macOS.", nil);
        [alert addButtonWithTitle:NSLocalizedString(@"Понятно", nil)];
        [alert runModal];
    }
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
    [self updateLoginItem];
    if (self.ready) {
        if (self.panelMissing) [self restorePanel];
        else if ([self.brightnessClient getDFRDisplayID] <= 0) self.panelMissing = YES;
    }
    [self updateUI];
    [self updateKeyboardUI];
}

- (void)toggleKeyboard:(id)sender {
    (void)sender;
    if (self.keyboardToggle.state == NSControlStateValueOff) [self.keyboardLock unlock];
    else if (![self.keyboardLock lock]) [self showKeyboardError:self.keyboardLock.status];
    [self updateKeyboardUI];
}

- (void)showKeyboardError:(NSString *)message {
    [self.menu cancelTracking];
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Клавиатура не заблокирована", nil);
    alert.informativeText = [message stringByAppendingString:
        NSLocalizedString(@".\n\nПроверьте разрешение для «Чистки мака» в разделе «Системные настройки → Конфиденциальность и безопасность → Универсальный доступ». Затем повторите попытку.", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Понятно", nil)];
    [alert runModal];
}

- (void)unlockKeyboardForLifecycle:(NSNotification *)notification {
    (void)notification;
    [self.keyboardLock unlockWithStatus:NSLocalizedString(@"Клавиатура доступна: блокировка снята при сне или смене сессии", nil)];
}

- (void)woke:(NSNotification *)notification {
    (void)notification;
    // Повторяем последний выбор после пробуждения, без постоянного опроса.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.ready) [self restorePanel];
    });
}

- (void)toggleProtection:(id)sender {
    (void)sender;
    BOOL protect = ![NSUserDefaults.standardUserDefaults boolForKey:@"ConfirmTouchBarOn"];
    [NSUserDefaults.standardUserDefaults setBool:protect forKey:@"ConfirmTouchBarOn"];
    self.protectionItem.state = protect ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)confirmPanelOn {
    [self.menu cancelTracking];
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Включить Touch Bar?", nil);
    alert.informativeText = NSLocalizedString(@"Защита останется включённой. При следующем включении панели приложение снова запросит подтверждение.", nil);
    [alert addButtonWithTitle:NSLocalizedString(@"Отмена", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Включить", nil)];
    return alert.runModal == NSAlertSecondButtonReturn;
}

- (NSArray<NSValue *> *)screenFrames {
    NSMutableArray *frames = [NSMutableArray array];
    for (NSScreen *screen in NSScreen.screens) [frames addObject:[NSValue valueWithRect:screen.frame]];
    return frames;
}

- (void)toggleScreen:(NSSwitch *)sender {
    if (sender.state == NSControlStateValueOn) {
        [self.menu cancelTracking];
        [self startCleaning:sender];
    } else {
        [self finishCleaning:sender];
    }
    sender.state = self.windows.count ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)startCleaning:(id)sender {
    (void)sender;
    NSArray<NSValue *> *frames = self.screenFrames;
    if (self.windows.count || !frames.count) return;
    self.restoreKeyboardLock = self.keyboardLock.isLocked;
    if (!self.restoreKeyboardLock && ![self.keyboardLock lock]) {
        [self showKeyboardError:self.keyboardLock.status];
        return;
    }
    if (!self.keyboardLock.isLocked) return;
    NSMutableArray *windows = [NSMutableArray array];
    for (NSValue *frame in frames) {
        CleaningWindow *window = [[CleaningWindow alloc] initWithRect:frame.rectValue target:self];
        if (window) [windows addObject:window];
    }
    self.windows = windows;
    if (windows.count != frames.count || !self.keyboardLock.isLocked) {
        [self finishCleaning:nil];
        return;
    }
    self.screenRow.control.state = NSControlStateValueOn;
    __weak AppDelegate *weakSelf = self;
    __weak CleaningWindow *session = self.windows.firstObject;
    self.keyboardLock.screenEscape = ^{
        // Запоздалое событие не должно закрыть следующую сессию.
        if (session && weakSelf.windows.firstObject == session) [weakSelf finishCleaning:nil];
    };
    [self presentCleaningWindows];
}

- (void)presentCleaningWindows {
    [NSApp activateIgnoringOtherApps:YES];
    for (CleaningWindow *window in self.windows) {
        [window orderFrontRegardless];
        [window revealButton];
    }
    [self.windows.firstObject makeKeyWindow];
    if (!self.windows.firstObject.visible) [self finishCleaning:nil];
}

- (void)finishCleaning:(id)sender {
    (void)sender;
    NSArray *windows = self.windows;
    self.windows = nil;
    self.keyboardLock.screenEscape = nil;
    self.screenRow.control.state = NSControlStateValueOff;
    for (CleaningWindow *window in windows) {
        [NSObject cancelPreviousPerformRequestsWithTarget:window];
        [window orderOut:nil];
    }
    if (windows && !self.restoreKeyboardLock && self.keyboardLock.isLocked) [self.keyboardLock unlock];
}

static NSString *ReleaseVersion(NSData *data) {
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id tag = [json isKindOfClass:NSDictionary.class] ? json[@"tag_name"] : nil;
    if (![tag isKindOfClass:NSString.class] || [tag length] > 40) return nil;
    if ([tag hasPrefix:@"v"]) tag = [tag substringFromIndex:1];
    return [tag rangeOfString:@"^[0-9]+[.][0-9]+[.][0-9]+$" options:NSRegularExpressionSearch].location == NSNotFound ? nil : tag;
}

- (void)checkUpdates:(NSMenuItem *)item {
    if (!item.enabled) return;
    item.enabled = NO;
    NSString *title = item.title;
    item.title = NSLocalizedString(@"Проверяем обновления…", nil);
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/stasdzzen/touchbar-off/releases/latest"];
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *version = !error && [(NSHTTPURLResponse *)response statusCode] == 200 ? ReleaseVersion(data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            item.enabled = YES;
            item.title = title;
            if (self.windows.count) return;
            NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            BOOL newer = version && [version compare:current options:NSNumericSearch] == NSOrderedDescending;
            NSAlert *alert = [NSAlert new];
            alert.messageText = !version ? NSLocalizedString(@"Не удалось проверить обновления", nil) :
                (newer ? NSLocalizedString(@"Доступно обновление", nil) : NSLocalizedString(@"Новых версий нет", nil));
            alert.informativeText = version ? [NSString stringWithFormat:NSLocalizedString(@"Установлено %@ · На GitHub %@", nil), current, version] :
                NSLocalizedString(@"Проверьте подключение к интернету и попробуйте ещё раз.", nil);
            [alert addButtonWithTitle:NSLocalizedString(@"Закрыть", nil)];
            if (newer) [alert addButtonWithTitle:NSLocalizedString(@"Открыть на GitHub", nil)];
            if (alert.runModal == NSAlertSecondButtonReturn)
                [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/stasdzzen/touchbar-off/releases/latest"]];
        });
    }] resume];
}

- (void)openWebsite:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:@"https://dzzen.com/?utm_source=touchbar-off&utm_medium=app&utm_campaign=menu"];
    [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)showError:(NSString *)message {
    [self.menu cancelTracking];
    [NSApp activateIgnoringOtherApps:YES];
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Не удалось переключить Touch Bar", nil);
    alert.informativeText = message;
    [alert addButtonWithTitle:NSLocalizedString(@"Понятно", nil)];
    [alert runModal];
}

- (void)quit:(id)sender {
    (void)sender;
    [self.keyboardLock unlock];
    [NSApp terminate:nil];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.keyboardLock unlock];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    // Не включаем мерцающую панель при закрытии приложения.
    [self.brightnessClient unscheduleWithDispatchQueue:dispatch_get_main_queue()];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
