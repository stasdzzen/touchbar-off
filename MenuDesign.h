// Copyright (c) 2026 Dzzen.com. SPDX-License-Identifier: MIT
#import <Cocoa/Cocoa.h>

// The symbols are decorative. Only the native switch handles input.
@interface TBToggleRow : NSView
@property NSSwitch *control;
@property NSTextField *label;
@property NSTextField *detail;
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol target:(id)target action:(SEL)action;
@end

@implementation TBToggleRow
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol target:(id)target action:(SEL)action {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 304, 52)])) {
        self.autoresizingMask = NSViewWidthSizable;
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(12, 14, 24, 24)];
        icon.contentTintColor = NSColor.labelColor;
        icon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightRegular];
        [icon setAccessibilityElement:NO];
        [self addSubview:icon];

        _control = [NSSwitch new];
        [_control sizeToFit];
        _control.frameOrigin = NSMakePoint(292 - NSWidth(_control.frame), floor((52 - NSHeight(_control.frame)) / 2));
        _control.autoresizingMask = NSViewMinXMargin;
        _control.target = target;
        _control.action = action;
        _control.accessibilityLabel = title;
        [self addSubview:_control];
        _label = [NSTextField labelWithString:title];
        _label.frame = NSMakeRect(44, 25, 188, 19);
        _label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        _detail = [NSTextField labelWithString:@""];
        _detail.frame = NSMakeRect(44, 8, 188, 16);
        _detail.font = [NSFont systemFontOfSize:11];
        _detail.textColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
            (void)appearance;
            CGFloat alpha = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.70;
            return [NSColor.labelColor colorWithAlphaComponent:alpha];
        }];
        for (NSTextField *field in @[_label, _detail]) {
            field.autoresizingMask = NSViewWidthSizable;
            field.lineBreakMode = NSLineBreakByTruncatingTail;
            [self addSubview:field];
        }
    }
    return self;
}
@end

@interface TBControlGroup : NSView
@end
@implementation TBControlGroup
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    [NSColor.separatorColor setFill];
    for (NSInteger i = 1; i < 3; i++)
        NSRectFillUsingOperation(NSMakeRect(44, 52*i, NSWidth(self.bounds)-56, 1 / MAX(1, self.window.backingScaleFactor)), NSCompositingOperationSourceOver);
}
@end

@interface TBMenuSurface : NSView
- (instancetype)initWithRows:(NSArray<TBToggleRow *> *)rows;
@end

@implementation TBMenuSurface
- (instancetype)initWithRows:(NSArray<TBToggleRow *> *)rows {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, 320, 200)])) {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"Mac Cleanup";
        NSTextField *title = [NSTextField labelWithString:name];
        title.font = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
        title.frame = NSMakeRect(16, 171, 192, 20);
        [self addSubview:title];
        NSString *build = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
        NSTextField *version = [NSTextField labelWithString:build];
        version.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
        version.textColor = NSColor.secondaryLabelColor;
        version.alignment = NSTextAlignmentRight;
        version.frame = NSMakeRect(232, 172, 72, 18);
        version.autoresizingMask = NSViewMinXMargin;
        [self addSubview:version];

        NSRect frame = NSMakeRect(8, 4, 304, 156);
        TBControlGroup *group = [[TBControlGroup alloc] initWithFrame:NSMakeRect(0,0,304,156)];
        group.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        for (NSUInteger i = 0; i < rows.count; i++) {
            rows[i].frameOrigin = NSMakePoint(0, 104 - 52*(NSInteger)i);
            [group addSubview:rows[i]];
        }
        NSView *surface;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
        if (@available(macOS 26.0, *)) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:frame];
            glass.style = NSGlassEffectViewStyleRegular;
            glass.cornerRadius = 16;
            glass.contentView = group;
            surface = glass;
        } else
#endif
        {
            NSVisualEffectView *frost = [[NSVisualEffectView alloc] initWithFrame:frame];
            frost.material = NSVisualEffectMaterialPopover;
            frost.blendingMode = NSVisualEffectBlendingModeWithinWindow;
            frost.wantsLayer = YES;
            frost.layer.cornerRadius = 16;
            frost.layer.masksToBounds = YES;
            [frost addSubview:group];
            surface = frost;
        }
        surface.autoresizingMask = NSViewWidthSizable;
        [self addSubview:surface];
    }
    return self;
}
@end
