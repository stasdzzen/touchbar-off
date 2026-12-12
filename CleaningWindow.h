// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>

@interface CleaningWindow : NSWindow
@property NSButton *finish;
- (instancetype)initWithRect:(NSRect)rect target:(id)target;
@end

@implementation CleaningWindow
- (instancetype)initWithRect:(NSRect)rect target:(id)target {
    if ((self = [super initWithContentRect:rect styleMask:NSWindowStyleMaskBorderless
                                  backing:NSBackingStoreBuffered defer:NO])) {
        self.releasedWhenClosed = NO;
        self.backgroundColor = NSColor.blackColor;
        self.hasShadow = NO;
        self.level = NSStatusWindowLevel + 1;
        self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.acceptsMouseMovedEvents = YES;
        self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        _finish = [NSButton buttonWithTitle:NSLocalizedString(@"Завершить чистку", nil) target:target action:@selector(finishCleaning:)];
        _finish.controlSize = NSControlSizeLarge;
        [_finish sizeToFit];
        _finish.frameOrigin = NSMakePoint(floor((NSWidth(rect) - NSWidth(_finish.frame))/2), 60);
        [self.contentView addSubview:_finish];
    }
    return self;
}
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)hideButton { self.finish.hidden = YES; }
- (void)revealButton {
    self.finish.hidden = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideButton) object:nil];
    // Скрываем только кнопку. Время чистки не ограничено.
    [self performSelector:@selector(hideButton) withObject:nil afterDelay:4];
}
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeMouseMoved || event.type == NSEventTypeLeftMouseDown ||
        event.type == NSEventTypeRightMouseDown) {
        BOOL hidden = self.finish.hidden;
        [self revealButton];
        if (hidden && event.type == NSEventTypeLeftMouseDown) return;
    }
    [super sendEvent:event];
}
@end
