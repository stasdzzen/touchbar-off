// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>

@interface TBMaintenance : NSObject
@property NSURL *library;
@property NSURL *temporary;
@property NSArray<NSString *> *domains;
@property NSUserDefaults *defaults;
- (NSArray<NSString *> *)clearData;
- (NSAlert *)confirmationForRemoval:(BOOL)remove bundleURL:(NSURL *)url;
@end

@implementation TBMaintenance
- (instancetype)init {
    if ((self = [super init])) {
        NSFileManager *fm = NSFileManager.defaultManager;
        _library = [fm URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
        _temporary = fm.temporaryDirectory;
        _domains = @[@"com.dzzen.maccleanup", @"local.touchbaroff.menubar"];
        _defaults = NSUserDefaults.standardUserDefaults;
    }
    return self;
}

- (NSAlert *)confirmationForRemoval:(BOOL)remove bundleURL:(NSURL *)url {
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = remove ? NSLocalizedString(@"Удалить приложение?", nil) : NSLocalizedString(@"Сбросить настройки?", nil);
    NSString *scope = NSLocalizedString(@"Автозапуск будет отключён. Настройки и кеши текущей и прежней версий для вашей учётной записи будут удалены безвозвратно.", nil);
    NSString *detail = remove ?
        [NSString stringWithFormat:NSLocalizedString(@"Эта копия переместится в Корзину и станет недоступна другим пользователям этого Mac. Запись в «Универсальном доступе» можно удалить вручную.\n\n%@", nil), url.path] :
        NSLocalizedString(@"Приложение перезапустится с исходными настройками и погасит Touch Bar. Системные разрешения сохранятся.", nil);
    alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", scope, detail];
    NSButton *cancel = [alert addButtonWithTitle:NSLocalizedString(@"Отмена", nil)];
    cancel.keyEquivalent = @"\r";
    NSButton *confirm = [alert addButtonWithTitle:remove ? NSLocalizedString(@"Удалить", nil) : NSLocalizedString(@"Сбросить", nil)];
    confirm.hasDestructiveAction = YES;
    confirm.keyEquivalent = @"";
    return alert;
}

// Only fixed, per-app children. Never traverse a symlink in a parent directory.
- (NSArray<NSString *> *)clearData {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *failed = [NSMutableArray array];
    for (NSString *domain in self.domains) {
        [self.defaults removePersistentDomainForName:domain];
        NSArray *paths = @[
            [@"Caches" stringByAppendingPathComponent:domain],
            [@"HTTPStorages" stringByAppendingPathComponent:domain],
            [@"HTTPStorages" stringByAppendingPathComponent:[domain stringByAppendingString:@".binarycookies"]],
            [@"Saved Application State" stringByAppendingPathComponent:[domain stringByAppendingString:@".savedState"]],
            [@"Application Support" stringByAppendingPathComponent:domain],
            domain
        ];
        for (NSString *relative in paths) {
            NSURL *root = [relative isEqual:domain] ? self.temporary : self.library;
            NSURL *url = [root.URLByResolvingSymlinksInPath URLByAppendingPathComponent:relative];
            NSURL *parent = url.URLByDeletingLastPathComponent;
            if (![parent.URLByResolvingSymlinksInPath.path isEqual:parent.path]) {
                [failed addObject:relative];
                continue;
            }
            NSError *error = nil;
            if (![fm removeItemAtURL:url error:&error] &&
                !([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileNoSuchFileError))
                [failed addObject:relative];
        }
    }
    if (![self.defaults synchronize]) [failed addObject:NSLocalizedString(@"Настройки", nil)];
    return failed;
}
@end
