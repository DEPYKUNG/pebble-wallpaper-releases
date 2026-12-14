#import "PebbleAppInternal.h"

// AppKit tracks the submenu; this view supplies the primary mouse action.
@interface PebbleRethrowMenuRow : NSView
@property (weak) NSMenuItem *item;
@end

@implementation PebbleRethrowMenuRow
- (void)drawRect:(NSRect)dirtyRect {
    BOOL selected = self.item.isHighlighted;
    if (selected) {
        [NSColor.selectedContentBackgroundColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 4, 0)
                                         xRadius:5 yRadius:5] fill];
    }
    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont menuFontOfSize:0],
        NSForegroundColorAttributeName: selected ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor
    };
    NSString *title = self.item.title;
    NSSize size = [title sizeWithAttributes:attributes];
    [title drawAtPoint:NSMakePoint(14, (NSHeight(self.bounds)-size.height)/2) withAttributes:attributes];
    [@"›" drawAtPoint:NSMakePoint(NSWidth(self.bounds)-20, (NSHeight(self.bounds)-size.height)/2)
         withAttributes:attributes];
}
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {
    if (!NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) return;
    NSMenuItem *item = self.item;
    [item.menu cancelTracking];
    [NSApp sendAction:item.action to:item.target from:item];
}
- (BOOL)accessibilityPerformPress {
    [self.item.menu cancelTracking];
    return [NSApp sendAction:self.item.action to:self.item.target from:self.item];
}
@end

@implementation PebbleApp (Menu)

- (void)configureScreenActionItems {
    BOOL multiple = self.connectedDisplayIdentifiers.count > 1;
    self.rethrowItem.submenu = multiple ? self.rethrowMenu : nil;
    self.previousItem.submenu = multiple ? self.previousMenu : nil;
    self.previousItem.action = multiple ? nil : @selector(previousPebble:);
    if (multiple) {
        PebbleRethrowMenuRow *row = [[PebbleRethrowMenuRow alloc] initWithFrame:NSMakeRect(0, 0, 145, 24)];
        row.autoresizingMask = NSViewWidthSizable;
        row.item = self.rethrowItem;
        row.accessibilityElement = YES;
        row.accessibilityRole = NSAccessibilityMenuItemRole;
        row.accessibilityLabel = @"重新抛 · 所有屏幕";
        self.rethrowItem.view = row;
    } else {
        self.rethrowItem.view = nil;
    }
}

- (NSMenuItem *)addItem:(NSString *)title action:(SEL)action toMenu:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    return item;
}

// Anything outside the generated tables names something the renderer cannot
// draw, and an unknown key would quietly fall back to a plain random stone.
- (NSString *)known:(NSString *)candidate in:(const char *const *)keys count:(NSUInteger)count {
    for (NSUInteger index = 0; index < count; index++) {
        if ([candidate isEqualToString:@(keys[index])]) return candidate;
    }
    return nil;
}

- (NSMenu *)addChoicesTitled:(NSString *)title keys:(const char *const *)keys
                      labels:(const char *const *)labels count:(NSUInteger)count
                      action:(SEL)action toMenu:(NSMenu *)menu {
    NSMenu *choices = [[NSMenu alloc] initWithTitle:title];
    [self addItem:@"随机" action:action toMenu:choices].representedObject = @"";
    [choices addItem:NSMenuItem.separatorItem];
    for (NSUInteger index = 0; index < count; index++) {
        [self addItem:@(labels[index]) action:action toMenu:choices]
            .representedObject = @(keys[index]);
    }
    [menu addItemWithTitle:title action:nil keyEquivalent:@""].submenu = choices;
    return choices;
}

- (void)addChoiceMenusTo:(NSMenu *)menu {
    self.finishMenu = [self addChoicesTitled:@"鹅卵石材质" keys:PebbleFinishKeys
        labels:PebbleFinishLabels count:PebbleFinishCount action:@selector(selectFinish:) toMenu:menu];
    [self mark:self.finish inMenu:self.finishMenu];
    self.textureMenu = [self addChoicesTitled:@"鹅卵石纹理" keys:PebbleTextureKeys
                                       labels:PebbleTextureLabels count:PebbleTextureCount
                                       action:@selector(selectTexture:) toMenu:menu];
    self.paletteMenu = [self addChoicesTitled:@"鹅卵石颜色" keys:PebbleColorKeys
                                       labels:PebbleColorLabels count:PebbleColorCount
                                       action:@selector(selectPalette:) toMenu:menu];
    self.faceMenu = [self addChoicesTitled:@"鹅卵石脸孔" keys:PebbleFaceKeys
                                    labels:PebbleFaceLabels count:PebbleFaceCount
                                    action:@selector(selectFace:) toMenu:menu];
    [self mark:self.texture inMenu:self.textureMenu];
    [self mark:self.palette inMenu:self.paletteMenu];
    [self mark:self.face inMenu:self.faceMenu];
}

- (void)mark:(NSString *)selected inMenu:(NSMenu *)menu {
    for (NSMenuItem *item in menu.itemArray) {
        if (!item.representedObject) continue;
        item.state = [item.representedObject isEqualToString:selected ?: @""] ?
            NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (NSString *)tiltTitle:(NSInteger)degrees {
    return degrees == 0 ? @"0°" : [NSString stringWithFormat:@"%+ld°", (long)degrees];
}

- (NSString *)rateTitle:(double)rate {
    return [NSString stringWithFormat:@"%g×", rate];
}

- (void)addMotionMenusTo:(NSMenu *)menu {
    self.tiltMenu = [[NSMenu alloc] initWithTitle:@"倾斜角度"];
    for (NSUInteger i = 0; i < sizeof(TiltPresets) / sizeof(TiltPresets[0]); i++) {
        NSInteger degrees = TiltPresets[i];
        [self addItem:[self tiltTitle:degrees] action:@selector(selectTilt:) toMenu:self.tiltMenu]
            .representedObject = @(degrees);
    }
    [self.tiltMenu addItem:NSMenuItem.separatorItem];
    [self addItem:@"自定…" action:@selector(showTiltSettings:) toMenu:self.tiltMenu];
    [menu addItemWithTitle:@"倾斜角度" action:nil keyEquivalent:@""].submenu = self.tiltMenu;

    self.speedMenu = [[NSMenu alloc] initWithTitle:@"旋转速度"];
    for (NSUInteger i = 0; i < sizeof(RotationRates) / sizeof(RotationRates[0]); i++) {
        double rate = RotationRates[i];
        [self addItem:[self rateTitle:rate] action:@selector(selectRotationRate:) toMenu:self.speedMenu]
            .representedObject = @(rate);
    }
    [menu addItemWithTitle:@"旋转速度" action:nil keyEquivalent:@""].submenu = self.speedMenu;
    [self syncMotionControls];
}

- (void)showTiltSettings:(id)sender {
    [self showSettings:nil];
    [self showPaneAtIndex:0];
    [self.settings makeFirstResponder:self.tiltSlider];
}

- (void)selectWallpaperMotion:(id)sender {
    self.wallpaperMotion = [sender isKindOfClass:NSSegmentedControl.class] ?
        [sender selectedSegment] : [sender tag];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setInteger:self.wallpaperMotion forKey:@"WallpaperMotion"];
    [defaults removeObjectForKey:PausedPreference];
    self.paused = NO;
    if (self.petOnlyMode || self.staticWallpaperMode) [self resumeDynamicWallpaper:nil];
    [self syncMotionControls];
    [self updateMotionRenderers:YES];
}

- (void)syncMotionControls {
    for (NSMenuItem *item in self.motionItems) item.state = !self.petOnlyMode && item.tag == self.wallpaperMotion;
    self.motionPicker.selectedSegment = self.petOnlyMode ? -1 : self.wallpaperMotion;
    self.speedPicker.enabled = self.wallpaperMotion == 2 && !self.petOnlyMode;
    for (NSMenuItem *entry in self.speedMenu.supermenu.itemArray)
        if (entry.submenu == self.speedMenu) entry.hidden = self.wallpaperMotion != 2 || self.petOnlyMode;
    NSString *tilt = [self tiltTitle:self.tiltDegrees];
    self.tiltSlider.integerValue = self.tiltDegrees;
    self.tiltValue.stringValue = tilt;
    [self.speedPicker selectItemWithTitle:[self rateTitle:self.rotationRate]];
    for (NSMenuItem *item in self.tiltMenu.supermenu.itemArray) {
        if (item.submenu == self.tiltMenu) item.title = [@"倾斜角度  " stringByAppendingString:tilt];
    }
    for (NSMenuItem *item in self.tiltMenu.itemArray) {
        if (item.representedObject) item.state = [item.representedObject isEqual:@(self.tiltDegrees)];
    }
    for (NSMenuItem *item in self.speedMenu.itemArray) {
        item.state = [item.representedObject isEqual:@(self.rotationRate)];
    }
}

- (NSString *)motionConfigScript {
    return [NSString stringWithFormat:@"window.pebbleConfig = window.pebbleConfig || {};"
            "window.pebbleConfig.tiltDegrees = %ld; window.pebbleConfig.rotationRate = %.1f; window.pebbleConfig.motion = %ld;",
            (long)self.tiltDegrees, self.rotationRate, (long)self.wallpaperMotion];
}

- (void)updateMotionRenderers:(BOOL)restartTimer {
    [self syncRendererStartupScripts];
    NSString *update = restartTimer
        ? @"document.dispatchEvent(new Event('visibilitychange'));window.pebbleRedraw?.();" : @"window.pebbleRedraw?.();";
    NSString *script = [self.motionConfigScript stringByAppendingString:update];
    [self forEachRenderer:^(WKWebView *web) {
        [self performWallpaperScript:script inWeb:web reportErrors:YES completion:nil];
    }];
}

- (void)selectTilt:(id)sender {
    NSInteger degrees = [sender isKindOfClass:NSSlider.class]
        ? [sender integerValue] : [[sender representedObject] integerValue];
    self.tiltDegrees = MAX(-TiltLimit, MIN(TiltLimit, degrees));
    [NSUserDefaults.standardUserDefaults setInteger:self.tiltDegrees forKey:TiltPreference];
    [self syncMotionControls];
    [self updateMotionRenderers:NO];
}

- (void)selectRotationRate:(id)sender {
    NSMenuItem *item = [sender isKindOfClass:NSPopUpButton.class] ? [sender selectedItem] : sender;
    self.rotationRate = [item.representedObject doubleValue];
    [NSUserDefaults.standardUserDefaults setDouble:self.rotationRate forKey:SpeedPreference];
    [self syncMotionControls];
    [self updateMotionRenderers:YES];
}

- (NSString *)backgroundConfigScript {
    NSUInteger index = PebbleBackgroundIndex(self.backgroundPreset);
    if (index == NSNotFound) index = PebbleBackgroundIndex(@"paper");
    PebbleBackground background = Backgrounds[index];
    // Startup scripts are refreshed on every stone change. Bundle assets are
    // immutable for the life of the process, so encode each texture only once.
    static NSMutableDictionary<NSString *, NSString *> *scripts;
    if (!scripts) scripts = [NSMutableDictionary dictionary];
    NSString *cached = scripts[background.key];
    if (cached) return cached;
    NSURL *texture = [NSBundle.mainBundle URLForResource:[@"background-" stringByAppendingString:background.key]
                                           withExtension:@"jpg"];
    NSData *data = texture ? [NSData dataWithContentsOfURL:texture] : nil;
    NSString *image = data ? [@"data:image/jpeg;base64," stringByAppendingString:[data base64EncodedStringWithOptions:0]] : @"";
    NSString *script = [NSString stringWithFormat:
        @"document.documentElement.dataset.pebbleBackground = '%@';"
         "document.documentElement.style.setProperty('--wallpaper-background', '#%06lX');"
         "window.pebblePaperLight=new Float32Array([%lu/255,%lu/255,%lu/255]);"
         "window.pebbleBackdrop=null;"
         "if('%@'){window.pebbleBackdrop=new Image();window.pebbleBackdrop.src='%@';}"
         "document.documentElement.style.setProperty('--wallpaper-texture',window.pebbleBackdrop?'url('+window.pebbleBackdrop.src+')':'none');",
        background.key, (unsigned long)background.rgb,
        (unsigned long)(background.rgb>>16), (unsigned long)((background.rgb>>8)&255),
        (unsigned long)(background.rgb&255), data ? @"1" : @"", image];
    scripts[background.key] = script;
    return script;
}

- (NSString *)rendererConfigScript {
    // Keys are whitelisted before injection.
    NSString *texture = self.texture ? [NSString stringWithFormat:@"'%@'", self.texture] : @"null";
    NSString *palette = self.palette ? [NSString stringWithFormat:@"'%@'", self.palette] : @"null";
    return [NSString stringWithFormat:@"window.pebbleConfig = window.pebbleConfig || {};"
            "window.pebbleConfig.texture = %@; window.pebbleConfig.palette = %@;"
            "window.pebbleConfig.finish = '%@';window.pebbleConfig.faces = %@;"
            "window.pebbleStaticPaused = %@;window.pebblePaused = %@;%@%@%@",
            texture, palette, self.finish ?: @"random",
            self.face ? [NSString stringWithFormat:@"'%@'", self.face] : @"null",
            (self.staticWallpaperMode || self.petOnlyMode) ? @"true" : @"false", self.paused ? @"true" : @"false",
            self.smartPauseScript, self.backgroundConfigScript, self.motionConfigScript];
}

- (void)storeChoice:(NSString *)choice forKey:(NSString *)key {
    [self syncPetStone];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (choice) {
        [defaults setObject:choice forKey:key];
    } else {
        [defaults removeObjectForKey:key];
    }
    [self syncSettingsControls];
    [self syncRendererStartupScripts];
    [self forEachRenderer:^(WKWebView *web) {
        [self performWallpaperScript:self.rendererConfigScript inWeb:web reportErrors:YES completion:nil];
    }];
    // The stone already on screen keeps whatever it was raised with.
    [self changePebble:nil];
}

- (void)selectFace:(id)sender {
    self.face = [self known:[self choiceFrom:sender] in:PebbleFaceKeys count:PebbleFaceCount];
    [self mark:self.face inMenu:self.faceMenu];
    [self storeChoice:self.face forKey:FacePreference];
}

- (NSString *)choiceFrom:(id)sender {
    NSMenuItem *item = [sender isKindOfClass:NSPopUpButton.class] ?
        ((NSPopUpButton *)sender).selectedItem : sender;
    return item.representedObject;
}

- (void)selectFinish:(id)sender {
    self.finish = [self known:[self choiceFrom:sender] in:PebbleFinishKeys count:PebbleFinishCount];
    [NSUserDefaults.standardUserDefaults setObject:self.finish ?: @"random" forKey:FinishPreference];
    [self mark:self.finish inMenu:self.finishMenu];
    [self syncSettingsControls];
    [self syncRendererStartupScripts];
    NSString *script = [self.rendererConfigScript stringByAppendingString:@"window.pebbleRefinish?.()"];
    [self forEachRenderer:^(WKWebView *web) {
        [self performWallpaperScript:script inWeb:web reportErrors:YES completion:nil];
    }];
}

- (void)selectTexture:(id)sender {
    self.texture = [self known:[self choiceFrom:sender]
                            in:PebbleTextureKeys count:PebbleTextureCount];
    [self mark:self.texture inMenu:self.textureMenu];
    [self storeChoice:self.texture forKey:TexturePreference];
}

- (void)selectPalette:(id)sender {
    self.palette = [self known:[self choiceFrom:sender]
                            in:PebbleColorKeys count:PebbleColorCount];
    [self mark:self.palette inMenu:self.paletteMenu];
    [self storeChoice:self.palette forKey:PalettePreference];
}

@end
