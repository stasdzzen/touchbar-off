// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>
#import <Sparkle/Sparkle.h>

// Sparkle handles the transfer, validation, installation, progress and errors.
// One explicit confirmation covers both installation and relaunch.
@interface UpdateDriver : SPUStandardUserDriver
@property BOOL approvedRelaunch;
@end

@implementation UpdateDriver
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item
                                 state:(SPUUserUpdateState *)state
                                 reply:(void (^)(SPUUserUpdateChoice))reply {
    self.approvedRelaunch = NO;
    if (item.informationOnlyUpdate || !state.userInitiated) {
        [super showUpdateFoundWithAppcastItem:item state:state reply:reply];
        return;
    }
    [super dismissUpdateInstallation];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Доступна версия %@", nil), item.displayVersionString];
    NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *summary = [NSString stringWithFormat:NSLocalizedString(@"Сейчас установлена версия %@. После обновления приложение перезапустится.", nil), current];
    alert.informativeText = item.itemDescription.length ?
        [NSString stringWithFormat:@"%@\n\n%@", item.itemDescription, summary] : summary;
    [alert addButtonWithTitle:NSLocalizedString(@"Обновить", nil)];
    [alert addButtonWithTitle:NSLocalizedString(@"Позже", nil)].keyEquivalent = @"\033";
    [NSApp activateIgnoringOtherApps:YES];
    self.approvedRelaunch = alert.runModal == NSAlertFirstButtonReturn;
    reply(self.approvedRelaunch ? SPUUserUpdateChoiceInstall : SPUUserUpdateChoiceDismiss);
}

- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {
    if (self.approvedRelaunch) {
        self.approvedRelaunch = NO;
        reply(SPUUserUpdateChoiceInstall);
    } else {
        [super showReadyToInstallAndRelaunch:reply];
    }
}
@end
