// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>
#import "KeyboardLock.h"
#import <ServiceManagement/ServiceManagement.h>
#include <dlfcn.h>
#import "CleaningWindow.h"
#import "UpdateDriver.h"

// Сигнатуры сверены с Objective-C runtime на macOS 26.6.2.
@interface NSObject (DFRBrightnessAPI)
- (void)scheduleWithDispatchQueue:(dispatch_queue_t)queue;
- (void)unscheduleWithDispatchQueue:(dispatch_queue_t)queue;
- (int)getDFRDisplayID;
- (BOOL)turnOff;
- (BOOL)turnOn;
@end

#import "MenuDesign.h"
#import "Maintenance.h"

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
@property SPUUpdater *updater;
@property NSMenuItem *updateItem;
@property NSMenuItem *resetItem;
@property NSMenuItem *removeItem;
@property BOOL maintaining;
@property NSMenuItem *loginItem;
@property SMAppService *loginService;
@end

static void ImportPanelSettings(NSUserDefaults *defaults, NSDictionary *previous) {
    for (NSString *key in @[@"TouchBarEnabled", @"ConfirmTouchBarOn"]) {
        if (![defaults objectForKey:key] && [previous[key] isKindOfClass:NSNumber.class])
            [defaults setBool:[previous[key] boolValue] forKey:key];
    }
}

@implementation AppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"ImportedPanelSettings161"]) {
        ImportPanelSettings(defaults, [defaults persistentDomainForName:@"local.touchbaroff.menubar"]);
        [defaults setBool:YES forKey:@"ImportedPanelSettings161"];
    }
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
    self.panelRow = [[TBToggleRow alloc] initWithTitle:@"Touch Bar" symbol:@"power" target:self action:@selector(togglePanel:)];
    self.toggle = self.panelRow.control;
    self.keyboardRow = [[TBToggleRow alloc] initWithTitle:NSLocalizedString(@"Чистка клавиатуры", nil) symbol:@"keyboard" target:self action:@selector(toggleKeyboard:)];
    self.keyboardToggle = self.keyboardRow.control;
    if (!self.keyboardLock) self.keyboardLock = [TBKeyboardLock new];
    __weak AppDelegate *weakSelf = self;
    self.keyboardLock.stateChanged = ^{ [weakSelf updateKeyboardUI]; };

    self.screenRow = [[TBToggleRow alloc] initWithTitle:NSLocalizedString(@"Чистка экрана", nil)
        symbol:@"display" target:self action:@selector(toggleScreen:)];
    self.screenRow.detail.stringValue = NSLocalizedString(@"Выход по Esc или мышью", nil);
    self.screenRow.control.accessibilityHelp = self.screenRow.detail.stringValue;
    self.screenRow.control.toolTip = NSLocalizedString(@"Чёрный экран и блокировка всех клавиатур. Двигайте мышью, чтобы увидеть кнопку выхода.", nil);
    NSMenuItem *modes = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    modes.view = [[TBMenuSurface alloc] initWithRows:@[self.panelRow, self.keyboardRow, self.screenRow]];
    [self.menu addItem:modes];

    [self.menu addItem:NSMenuItem.separatorItem];
    NSString *settings = NSLocalizedString(@"Настройки", nil);
    if (@available(macOS 14.0, *)) {
        [self.menu addItem:[NSMenuItem sectionHeaderWithTitle:settings]];
    } else {
        NSMenuItem *heading = [self.menu addItemWithTitle:settings action:nil keyEquivalent:@""];
        heading.enabled = NO;
    }
    self.protectionItem = [self.menu addItemWithTitle:NSLocalizedString(@"Защита Touch Bar", nil) action:@selector(toggleProtection:) keyEquivalent:@""];
    self.protectionItem.image = [NSImage imageWithSystemSymbolName:@"shield" accessibilityDescription:nil];
    self.protectionItem.target = self;
    self.protectionItem.toolTip = NSLocalizedString(@"Запрашивать подтверждение перед включением Touch Bar", nil);
    self.protectionItem.state = [NSUserDefaults.standardUserDefaults boolForKey:@"ConfirmTouchBarOn"] ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Запускать при входе", nil) action:@selector(toggleLogin:) keyEquivalent:@""];
    self.loginItem.image = [NSImage imageWithSystemSymbolName:@"arrow.right.to.line" accessibilityDescription:nil];
    self.loginItem.target = self;
    [self.menu addItem:self.loginItem];
    [self updateLoginItem];
    [self.menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *updates = [self.menu addItemWithTitle:NSLocalizedString(@"Проверить обновления…", nil) action:@selector(checkUpdates:) keyEquivalent:@""];
    updates.image = [NSImage imageWithSystemSymbolName:@"arrow.triangle.2.circlepath" accessibilityDescription:nil];
    updates.target = self;
    self.updateItem = updates;
    self.resetItem = [self.menu addItemWithTitle:NSLocalizedString(@"Сбросить настройки…", nil) action:@selector(resetSettings:) keyEquivalent:@""];
    self.resetItem.image = [NSImage imageWithSystemSymbolName:@"arrow.counterclockwise" accessibilityDescription:nil];
    self.resetItem.target = self;
    self.removeItem = [self.menu addItemWithTitle:NSLocalizedString(@"Удалить приложение…", nil) action:@selector(uninstall:) keyEquivalent:@""];
    self.removeItem.image = [NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:nil];
    self.removeItem.target = self;
    [self.menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *website = [[NSMenuItem alloc] initWithTitle:@"Dzzen.com" action:@selector(openWebsite:) keyEquivalent:@""];
    website.image = [NSImage imageWithSystemSymbolName:@"arrow.up.right.square" accessibilityDescription:nil];
    website.target = self;
    [self.menu addItem:website];
    [self.menu addItem:NSMenuItem.separatorItem];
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
    if (self.maintaining) return;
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
    self.updateItem.enabled = !locked;
    self.keyboardToggle.state = locked ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL allowed = self.keyboardLock.hasAccessibility;
    self.keyboardRow.detail.stringValue = locked ? NSLocalizedString(@"Заблокирована", nil) :
        (allowed ? NSLocalizedString(@"Клавиши работают", nil) : NSLocalizedString(@"Нужен доступ", nil));
    self.screenRow.detail.stringValue = allowed ? NSLocalizedString(@"Выход по Esc или мышью", nil) :
        NSLocalizedString(@"Нужен доступ", nil);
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
    BOOL busy = self.updater.sessionInProgress;
    self.resetItem.enabled = self.removeItem.enabled = !busy && !self.windows.count;
    self.keyboardToggle.enabled = !busy;
    self.screenRow.control.enabled = !busy;
    if (self.ready) {
        if (self.panelMissing) [self restorePanel];
        else if ([self.brightnessClient getDFRDisplayID] <= 0) self.panelMissing = YES;
    }
    [self updateUI];
    [self updateKeyboardUI];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    (void)notification;
    [self updateKeyboardUI];
}

- (void)toggleKeyboard:(id)sender {
    (void)sender;
    if (self.keyboardToggle.state == NSControlStateValueOff) [self.keyboardLock unlock];
    else if (![self.keyboardLock lock]) [self showKeyboardError:self.keyboardLock.status];
    [self updateKeyboardUI];
}

- (NSString *)cleaningDiagnostic {
    NSBundle *bundle = NSBundle.mainBundle;
    return [NSString stringWithFormat:@"%@ %@ · %@ · AX=%@ · stage=%@",
        bundle.bundleIdentifier, [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
        NSProcessInfo.processInfo.operatingSystemVersionString, self.keyboardLock.hasAccessibility ? @"yes" : @"no",
        self.keyboardLock.failureStage ?: @"unknown"];
}

- (void)showKeyboardError:(NSString *)message {
    [self.menu cancelTracking];
    [NSApp activateIgnoringOtherApps:YES];
    BOOL denied = !self.keyboardLock.hasAccessibility;
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Клавиатура не заблокирована", nil);
    NSString *reason = denied ?
        NSLocalizedString(@"macOS не подтвердила доступ для этой копии. В разделе «Универсальный доступ» добавьте Mac Cleanup.app из «Программ» кнопкой «+» и разрешите доступ. Затем откройте меню снова.", nil) :
        NSLocalizedString(@"Универсальный доступ есть, но macOS не включила блокировку. Клавиши работают. Скопируйте диагностику, если ошибка повторяется.", nil);
    alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", reason, self.cleaningDiagnostic];
    [alert addButtonWithTitle:NSLocalizedString(@"Понятно", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Скопировать диагностику", nil)];
    if (denied) [alert addButtonWithTitle:NSLocalizedString(@"Открыть настройки", nil)];
    NSModalResponse result = alert.runModal;
    if (result == NSAlertThirdButtonReturn && denied) {
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
        [NSWorkspace.sharedWorkspace openURL:url];
    } else if (result == NSAlertSecondButtonReturn) {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:self.cleaningDiagnostic forType:NSPasteboardTypeString];
    }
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
        self.screenRow.control.state = NSControlStateValueOff;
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

// Create the updater only in response to an explicit menu action.
- (void)checkUpdates:(NSMenuItem *)item {
    if (self.keyboardLock.isLocked || self.windows.count) return;
    if (!self.updater) {
        NSBundle *bundle = NSBundle.mainBundle;
        UpdateDriver *driver = [[UpdateDriver alloc] initWithHostBundle:bundle delegate:nil];
        SPUUpdater *updater = [[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle userDriver:driver delegate:nil];
        NSError *error = nil;
        if (![updater startUpdater:&error]) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = NSLocalizedString(@"Не удалось проверить обновления", nil);
            alert.informativeText = error.localizedDescription ?: @"";
            [alert runModal];
            return;
        }
        self.updater = updater;
    }
    if (self.updater.canCheckForUpdates) [self.updater checkForUpdates];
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

- (void)resetSettings:(id)sender { (void)sender; [self performMaintenance:NO]; }
- (void)uninstall:(id)sender { (void)sender; [self performMaintenance:YES]; }

- (void)maintenanceError:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.messageText = NSLocalizedString(@"Не удалось завершить действие", nil);
    alert.informativeText = message;
    [alert addButtonWithTitle:NSLocalizedString(@"Понятно", nil)];
    [alert runModal];
}

- (TBMaintenance *)maintenanceContext { return [TBMaintenance new]; }

- (void)performMaintenance:(BOOL)remove {
    if (self.maintaining || self.updater.sessionInProgress || self.windows.count) return;
    TBMaintenance *cleanup = self.maintenanceContext;
    NSURL *url = NSBundle.mainBundle.bundleURL;
    if (![url.pathExtension isEqual:@"app"] || ![cleanup.domains.firstObject isEqual:NSBundle.mainBundle.bundleIdentifier] ||
        ![NSFileManager.defaultManager isExecutableFileAtPath:NSBundle.mainBundle.executablePath]) {
        [self maintenanceError:NSLocalizedString(@"Откройте установленную копию приложения и повторите попытку.", nil)];
        return;
    }
    NSAlert *alert = [cleanup confirmationForRemoval:remove bundleURL:url];
    if (alert.runModal != NSAlertSecondButtonReturn || self.updater.sessionInProgress) return;
    self.maintaining = YES;
    [self.keyboardLock unlock];
    NSError *error = nil;
    SMAppServiceStatus login = self.loginService.status;
    BOOL registered = login == SMAppServiceStatusEnabled || login == SMAppServiceStatusRequiresApproval;
    if (registered && ![self.loginService unregisterAndReturnError:&error]) {
        self.maintaining = NO;
        [self maintenanceError:error.localizedDescription ?: NSLocalizedString(@"Не удалось изменить автозапуск", nil)];
        return;
    }
    if (remove && ![NSFileManager.defaultManager trashItemAtURL:url resultingItemURL:nil error:&error]) {
        NSString *message = error.localizedDescription ?: NSLocalizedString(@"Не удалось переместить приложение в Корзину.", nil);
        if (login == SMAppServiceStatusEnabled && ![self.loginService registerAndReturnError:nil])
            message = [message stringByAppendingFormat:@"\n%@", NSLocalizedString(@"Проверьте объекты входа в настройках macOS.", nil)];
        self.maintaining = NO;
        [self maintenanceError:message];
        return;
    }
    self.statusItem.visible = NO;
    NSArray *failures = [cleanup clearData];
    if (failures.count) {
        [self maintenanceError:[NSString stringWithFormat:NSLocalizedString(@"Не удалось очистить следующие данные\n%@", nil),
                                [failures componentsJoinedByString:@"\n"]]];
    }
    if (remove || failures.count) {
        [NSApp terminate:nil];
        return;
    }
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.createsNewApplicationInstance = YES;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:config
        completionHandler:^(NSRunningApplication *app, NSError *launchError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!app || launchError) [self maintenanceError:NSLocalizedString(@"Настройки сброшены. Откройте приложение вручную.", nil)];
                [NSApp terminate:nil];
            });
        }];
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
