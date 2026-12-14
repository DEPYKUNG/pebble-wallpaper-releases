#import "PebbleAppInternal.h"

static NSString *const PetFilingFolderKey = @"PetFilingFolder";
static NSString *const PetEnabledKey=@"DesktopPetEnabled";

@interface PebblePetController (PetSceneChecks)
- (NSRect)campFrame;
- (BOOL)updateExpression:(NSTimeInterval)now delta:(CGFloat)dt pointer:(NSPoint)pointer reduced:(BOOL)reduced;
- (NSRect)podcastShortcutFrame;
- (CGFloat)headbandOffset;
- (BOOL)containsPodcastShortcut:(NSPoint)point;
@end

@implementation PebbleApp (Pet)
- (void)configurePetMenu:(NSMenu *)menu {
    NSMenuItem *entry=[menu addItemWithTitle:@"桌宠" action:nil keyEquivalent:@""];
    NSMenu *petMenu=[NSMenu new];entry.submenu=petMenu;
    self.petEnabledItem=[self addItem:@"开启桌宠" action:@selector(togglePet:) toMenu:petMenu];
    self.petRoamingItem=[self addItem:@"自由活动" action:@selector(togglePetRoaming:) toMenu:petMenu];
    [self addItem:@"回到落脚点" action:@selector(summonPet:) toMenu:petMenu];
    [self addItem:@"打个水漂" action:@selector(skipPet:) toMenu:petMenu];
    [self addItem:@"说句话" action:@selector(sayPet:) toMenu:petMenu];
    [self addItem:@"选择收纳文件夹…" action:@selector(choosePetFilingFolder:) toMenu:petMenu];
    [self addItem:@"桌宠设置…" action:@selector(showPetSettings:) toMenu:petMenu];
    [self syncPetControls];
}
- (void)showPetSettings:(id)sender {
    [self showSettings:sender];[self showPaneAtIndex:PetPaneIndex];
}
- (void)updatePetPresentation {
    if (self.testPreviewPath || self.shotPath || self.settingsPreview) return;
    BOOL enabled=self.petPreview ? !self.petPreviewDismissed : [NSUserDefaults.standardUserDefaults boolForKey:PetEnabledKey];
    if (!enabled) {
        self.petGeneration++;[self.pet invalidate];self.pet=nil;
        [self forEachRenderer:^(WKWebView *web){[web evaluateJavaScript:@"window.pebbleReleasePet?.()" completionHandler:nil];}];[self syncPetControls];return;
    }
    if (!self.pet) {
        self.pet=[[PebblePetController alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
        __weak PebbleApp *weakSelf=self;
        self.pet.syncStone=^{[weakSelf syncPetFromWallpaper:nil];};
        self.pet.collectStone=^{
            PebbleApp *app=weakSelf;
            if (!app.petStoneSnapshot) return;
            [app storeFavoriteStone:app.petStoneSnapshot source:app.pet.skippedWithCurrentStone ? @"skip" : @"pet"];
            [app.pet showMessage:@"已收藏这颗石头。" priority:PebblePetMessageInteraction duration:4];
        };
        self.pet.earnBadge = ^BOOL(NSString *badge) {
            PebbleApp *app = weakSelf;
            return app && !app.petPreview && [app earnStoneBadge:badge forStone:app.petStoneSnapshot];
        };
        self.pet.dismissPet=^{[weakSelf togglePet:nil];};
        self.pet.openSettings=^{[weakSelf showPetSettings:nil];};
        self.pet.interactionEnded=^{
            [weakSelf syncPetControls];
#if __has_include(<Sparkle/Sparkle.h>)
            [weakSelf installPendingUpdateIfIdle];
#endif
        };
        [self syncPetStone];
    }
    // Privacy/power boundaries apply even when wallpaper smart pause is disabled.
    [self.pet setSuspended:self.screenLocked || self.displaysAsleep || self.sessionInactive || !NSScreen.screens.count];
    [self syncPetControls];
}
- (void)restoreFavoritePet:(NSButton *)sender {
    if ((NSUInteger)sender.tag >= self.favorites.count) return;
    self.petFavoriteStone = self.favorites[sender.tag];
    self.petGeneration++;
    [self summonPet:nil];
}

- (void)syncPetFromWallpaper:(id)sender {
    self.petFavoriteStone = nil;
    self.petGeneration++;
    [self syncPetStone];
}

- (void)syncPetStone {
    if (!self.pet || self.petSyncScheduled) return;
    self.petSyncScheduled=YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        self.petSyncScheduled=NO;
        PebblePetController *pet=self.pet;if(!pet)return;
        NSNumber *display=(pet.panel.screen ?: NSScreen.mainScreen).deviceDescription[@"NSScreenNumber"];
        WKWebView *web=(WKWebView *)self.desktopWindows[display].contentView;
        if (!web) web=(WKWebView *)self.desktopWindows.allValues.firstObject.contentView;
        if (!web || web.loading) return; // didFinishNavigation will request a fresh sprite.
        NSUInteger generation=++self.petGeneration;
        NSString *script = self.petFavoriteStone
            ? [NSString stringWithFormat:@"(()=>{const stone=%@;return {stone,...window.pebbleFavoritePet(stone,true)}})()",
                [self jsonForPebble:self.petFavoriteStone]]
            : @"({stone:window.pebbleSnapshot?.(),...window.pebblePetFrame?.(true)})";
        [self performWallpaperScript:script inWeb:web reportErrors:NO completion:^(id result,NSError *error){
            if (generation!=self.petGeneration || self.pet!=pet || error) return;
            if (![result isKindOfClass:NSDictionary.class]) return;
            id encoded=result[@"png"];
            NSData *data=[encoded isKindOfClass:NSString.class]?[[NSData alloc] initWithBase64EncodedString:encoded options:0]:nil;
            NSDictionary *previous = self.petStoneSnapshot;
            NSDictionary *stone = PebbleNormalizeStone(result[@"stone"], self.stoneTextures);
            self.petStoneSnapshot = stone;
            if (![pet setStonePNG:data face:result[@"face"]]) {
                self.petStoneSnapshot = previous;
                NSLog(@"Desktop pet sprite unavailable; keeping the last valid image.");
            } else if (![PebbleStoneIdentity(stone) isEqual:PebbleStoneIdentity(previous)]) {
                pet.skippedWithCurrentStone = NO;
            }
            [self syncPetControls];
            if (self.petPreview) {
                for(NSWindow *window in self.desktopWindows.allValues)[window orderOut:nil];
                for(NSPanel *panel in self.desktopControls.allValues)[panel orderOut:nil];
            }
        }];
    });
}
- (void)togglePet:(id)sender {
    BOOL enabled=self.pet!=nil || (!self.petPreview && [NSUserDefaults.standardUserDefaults boolForKey:PetEnabledKey]);
    if (self.petPreview) self.petPreviewDismissed=enabled;
    else [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:PetEnabledKey];
    [self updatePetPresentation];
}
- (void)togglePetRoaming:(id)sender {
    BOOL enabled=self.pet ? !self.pet.roaming : [NSUserDefaults.standardUserDefaults boolForKey:@"DesktopPetQuiet"];
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"DesktopPetQuiet"];
    self.pet.roaming=enabled;[self syncPetControls];
}
- (void)selectPetSize:(id)sender {
    NSInteger size=[sender isKindOfClass:NSPopUpButton.class]?[(NSPopUpButton *)sender indexOfSelectedItem]:[sender tag];
    size=MAX(0,MIN(2,size));[NSUserDefaults.standardUserDefaults setInteger:size forKey:@"DesktopPetSize"];
    self.pet.sizeIndex=size;[self syncPetControls];
}
- (void)summonPet:(id)sender {
    if (!self.pet) {
        if(self.petPreview)self.petPreviewDismissed=NO;
        else [NSUserDefaults.standardUserDefaults setBool:YES forKey:PetEnabledKey];
        [self updatePetPresentation];
    }
    [self.pet summon:sender];[self syncPetStone];
}
- (void)choosePetFilingFolder:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"选择石头的收纳文件夹";
    panel.prompt = @"选定";
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:PetFilingFolderKey];
    if (path.length) panel.directoryURL = [NSURL fileURLWithPath:path isDirectory:YES];
    [NSApp activateIgnoringOtherApps:YES];
    if ([panel runModal] == NSModalResponseOK && panel.URL.isFileURL)
        [NSUserDefaults.standardUserDefaults setObject:panel.URL.path forKey:PetFilingFolderKey];
}

- (void)finishPetFiling:(NSURL *)file toFolder:(NSURL *)folder folderIdentifier:(id)folderIdentifier {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *currentFolder = [NSURL fileURLWithPath:folder.path isDirectory:YES];
    id currentFolderIdentifier = nil;
    if (![currentFolder getResourceValue:&currentFolderIdentifier forKey:NSURLFileResourceIdentifierKey error:nil] ||
        ![currentFolderIdentifier isEqual:folderIdentifier]) {
        [self showWallpaperError:@"收纳文件夹已变动，请重新选择。"];
        return;
    }
    NSURL *destination = [currentFolder URLByAppendingPathComponent:file.lastPathComponent];
    NSError *error = nil;
    if (![files moveItemAtURL:file toURL:destination error:&error]) {
        [self showWallpaperError:error.localizedDescription ?: @"无法收纳这个文件。"];
        return;
    }
    id movedIdentifier = nil;
    [destination getResourceValue:&movedIdentifier forKey:NSURLFileResourceIdentifierKey error:nil];
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"石头已把文件收好";
    alert.informativeText = destination.path;
    [alert addButtonWithTitle:@"完成"];
    if (movedIdentifier) [alert addButtonWithTitle:@"撤销"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([alert runModal] != NSAlertSecondButtonReturn || !movedIdentifier) return;
    NSURL *current = [NSURL fileURLWithPath:destination.path];
    id currentIdentifier = nil;
    if (![current getResourceValue:&currentIdentifier forKey:NSURLFileResourceIdentifierKey error:nil] ||
        ![movedIdentifier isEqual:currentIdentifier]) {
        [self showWallpaperError:@"收纳后的文件已变动，无法撤销。"];
        return;
    }
    if (![files moveItemAtURL:current toURL:file error:&error]) {
        [self showWallpaperError:error.localizedDescription ?: @"无法把文件移回桌面。"];
        return;
    }
    [self.pet showMessage:@"已移回桌面。" priority:PebblePetMessageInteraction duration:4];
}

- (void)pebbleTrashDesktopFile:(NSPasteboard *)pasteboard userData:(NSString *)userData error:(NSString **)error {
    [self carryDesktopFileFromPasteboard:pasteboard filing:NO error:error];
}

- (void)pebbleFileAway:(NSPasteboard *)pasteboard userData:(NSString *)userData error:(NSString **)error {
    [self carryDesktopFileFromPasteboard:pasteboard filing:YES error:error];
}

- (void)carryDesktopFileFromPasteboard:(NSPasteboard *)pasteboard filing:(BOOL)filing error:(NSString **)error {
    NSArray<NSURL *> *urls = [pasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    if (!urls.count) {
        id names = [pasteboard propertyListForType:@"NSFilenamesPboardType"];
        if ([names isKindOfClass:NSArray.class] && [names count] == 1 &&
            [[names firstObject] isKindOfClass:NSString.class] && [[names firstObject] hasPrefix:@"/"])
            urls = @[[NSURL fileURLWithPath:[names firstObject]]];
    }
    NSURL *file = urls.count == 1 ? urls.firstObject : nil;
    NSURL *desktop = [NSFileManager.defaultManager URLsForDirectory:NSDesktopDirectory
        inDomains:NSUserDomainMask].firstObject;
    NSString *parent = file.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath.path;
    if (!file.isFileURL || ![parent isEqualToString:desktop.URLByResolvingSymlinksInPath.path] ||
        ![file checkResourceIsReachableAndReturnError:nil]) {
        if (error) *error = @"请在 Finder 桌面上选中一个文件，再使用这项服务。";
        return;
    }
    id fileIdentifier = nil;
    if (![file getResourceValue:&fileIdentifier forKey:NSURLFileResourceIdentifierKey error:nil] || !fileIdentifier) {
        if (error) *error = @"暂时无法确认桌面文件，请重试。";
        return;
    }
    NSURL *folder = nil;
    id folderIdentifier = nil;
    if (filing) {
        NSString *path = [NSUserDefaults.standardUserDefaults stringForKey:PetFilingFolderKey];
        if (!path.length) {
            [self choosePetFilingFolder:nil];
            path = [NSUserDefaults.standardUserDefaults stringForKey:PetFilingFolderKey];
            if (!path.length) return;
        }
        folder = [[NSURL fileURLWithPath:path isDirectory:YES] URLByResolvingSymlinksInPath];
        NSNumber *directory = nil;
        NSString *source = file.URLByResolvingSymlinksInPath.path;
        if ([folder.path isEqualToString:parent] || [folder.path isEqualToString:source] ||
            [folder.path hasPrefix:[source stringByAppendingString:@"/"]] ||
            ![folder getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil] || !directory.boolValue ||
            ![folder getResourceValue:&folderIdentifier forKey:NSURLFileResourceIdentifierKey error:nil] || !folderIdentifier) {
            if (error) *error = @"请选择仍可访问的其他文件夹作为收纳位置。";
            return;
        }
        if ([NSFileManager.defaultManager fileExistsAtPath:[folder URLByAppendingPathComponent:file.lastPathComponent].path]) {
            if (error) *error = @"收纳文件夹已有同名文件。";
            return;
        }
    }
    NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:file.path];
    if (![self.pet carryTrashIcon:icon fromPoint:NSEvent.mouseLocation completion:^{
        NSURL *current = [NSURL fileURLWithPath:file.path];
        id currentIdentifier = nil;
        if (![current getResourceValue:&currentIdentifier forKey:NSURLFileResourceIdentifierKey error:nil] ||
            ![fileIdentifier isEqual:currentIdentifier]) {
            [self showWallpaperError:@"桌面上的文件已经变动，请重新选中它。"];
            return;
        }
        if (folder) {
            [self finishPetFiling:current toFolder:folder folderIdentifier:folderIdentifier];
            return;
        }
        [NSWorkspace.sharedWorkspace recycleURLs:@[current] completionHandler:^(NSDictionary *moved,NSError *failure) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (failure || !moved.count) {
                    [self showWallpaperError:failure.localizedDescription ?: @"无法把文件移到废纸篓。"];
                } else {
                    [self.pet showMessage:@"已送到废纸篓。" priority:PebblePetMessageInteraction duration:4];
                }
            });
        }];
    }]) {
        if (error) *error = @"请先打开桌宠，等石头空闲后再试。";
    }
}

- (void)syncPetControls {
    BOOL enabled=self.pet!=nil || (!self.petPreview && !self.settingsPreview && !self.shotPath && !self.testPreviewPath && [NSUserDefaults.standardUserDefaults boolForKey:PetEnabledKey]);
    BOOL roaming=self.pet ? self.pet.roaming : ![NSUserDefaults.standardUserDefaults boolForKey:@"DesktopPetQuiet"];
    NSInteger size=self.pet?self.pet.sizeIndex:([NSUserDefaults.standardUserDefaults objectForKey:@"DesktopPetSize"]?MAX(0,MIN(2,[NSUserDefaults.standardUserDefaults integerForKey:@"DesktopPetSize"])):1);
    self.petEnabledItem.state=enabled;self.petRoamingItem.state=roaming;
    self.petSwitch.state=enabled;self.petRoamSwitch.state=roaming;self.petRoamSwitch.enabled=enabled;
    [self.petSizePicker selectItemAtIndex:size];
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    BOOL skipping=self.pet?self.pet.skippingEnabled:![defaults boolForKey:@"DesktopPetSkippingDisabled"];
    BOOL speech=self.pet?self.pet.speechEnabled:![defaults boolForKey:@"DesktopPetSpeechDisabled"];
    BOOL chat=self.pet?self.pet.casualSpeech:[defaults boolForKey:@"DesktopPetCasualSpeech"];
    NSInteger limit=self.pet?self.pet.skipLimit:[defaults integerForKey:@"DesktopPetSkipLimit"];
    if(limit!=3 && limit!=7)limit=5;
    self.petSkippingSwitch.state=skipping;self.petSkippingSwitch.enabled=enabled;
    self.petSpeechSwitch.state=speech;self.petSpeechSwitch.enabled=enabled;
    self.petChatSwitch.state=chat;self.petChatSwitch.enabled=enabled&&speech;
    [self.petSkipLimitPicker selectItemWithTitle:[NSString stringWithFormat:@"%ld 次",(long)limit]];
    self.petSkipLimitPicker.enabled=enabled&&skipping;
    self.petSkipButton.enabled=enabled&&skipping&&self.pet.stoneImage!=nil;
    self.petSayButton.enabled=enabled&&speech&&self.pet.stoneImage!=nil;

}
- (NSView *)petSettingsGroup {
    self.petSwitch=[self switchOn:NO action:@selector(togglePet:)];
    self.petRoamSwitch=[self switchOn:YES action:@selector(togglePetRoaming:)];
    self.petSizePicker=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.petSizePicker addItemsWithTitles:@[@"小",@"中",@"大"]];self.petSizePicker.target=self;self.petSizePicker.action=@selector(selectPetSize:);
    NSStackView *actions=[NSStackView stackViewWithViews:@[[self actionButton:@"同步石头" action:@selector(syncPetFromWallpaper:)],
        [self actionButton:@"回到落脚点" action:@selector(summonPet:)]]];actions.spacing=8;
    NSView *card=[self cardWithRows:@[
        [self rowWithSymbol:@"smile" title:@"开启桌宠" subtitle:@"把当前石头带到窗口旁，点一下打招呼" control:self.petSwitch],
        [self rowWithSymbol:@"rotate-cw" title:@"自由活动" subtitle:@"随机轻跳或表演小剧场；关闭后仍可手动互动" control:self.petRoamSwitch],
        [self rowWithSymbol:@"grid" title:@"桌宠大小" subtitle:nil control:self.petSizePicker],
        [self rowWithSymbol:@"repeat" title:@"带回身边" subtitle:@"同步所在屏幕的石头，或回到落脚点" control:actions],
    ]];[self syncPetControls];return [self settingsGroup:@"石头桌宠" containing:card];
}


- (void)skipPet:(id)sender {[self.pet skip:sender];}
- (void)sayPet:(id)sender {[self.pet say:sender];}
- (void)togglePetOption:(id)sender {
    NSInteger option=[sender tag];if(option<0 || option>2)return;
    BOOL value=[sender state]==NSControlStateValueOn;
    NSArray *keys=@[@"DesktopPetSkippingDisabled",@"DesktopPetSpeechDisabled",@"DesktopPetCasualSpeech"];
    [NSUserDefaults.standardUserDefaults setBool:option<2?!value:value forKey:keys[option]];
    if(option==0)self.pet.skippingEnabled=value;
    if(option==1)self.pet.speechEnabled=value;
    if(option==2)self.pet.casualSpeech=value;
    [self syncPetControls];
}
- (void)selectPetSkipLimit:(NSPopUpButton *)sender {
    NSInteger count=sender.titleOfSelectedItem.integerValue;if(count!=3 && count!=7)count=5;
    [NSUserDefaults.standardUserDefaults setInteger:count forKey:@"DesktopPetSkipLimit"];
    self.pet.skipLimit=count;[self syncPetControls];
}
- (NSView *)petPane {
    NSView *companion=[self petSettingsGroup];
    self.petSkippingSwitch=[self switchOn:YES action:@selector(togglePetOption:)];self.petSkippingSwitch.tag=0;
    self.petSpeechSwitch=[self switchOn:YES action:@selector(togglePetOption:)];self.petSpeechSwitch.tag=1;
    self.petChatSwitch=[self switchOn:NO action:@selector(togglePetOption:)];self.petChatSwitch.tag=2;
    self.petSkipLimitPicker=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.petSkipLimitPicker addItemsWithTitles:@[@"3 次",@"5 次",@"7 次"]];
    self.petSkipLimitPicker.target=self;self.petSkipLimitPicker.action=@selector(selectPetSkipLimit:);
    self.petSkipButton=[self actionButton:@"漂一下" action:@selector(skipPet:)];
    self.petSayButton=[self actionButton:@"说句话" action:@selector(sayPet:)];
    NSView *skipping=[self cardWithRows:@[
        [self rowWithSymbol:@"repeat" title:@"横甩打水漂" subtitle:@"快速横向甩出，在屏幕下方连跳并滑停" control:self.petSkippingSwitch],
        [self rowWithSymbol:@"gauge" title:@"最多弹跳" subtitle:@"遇到屏幕边缘会提前落定" control:self.petSkipLimitPicker],
        [self rowWithSymbol:@"compass-drawing" title:@"试试打水漂" subtitle:@"减少动态效果开启时暂停大幅运动" control:self.petSkipButton],
    ]];
    NSView *speech=[self cardWithRows:@[
        [self rowWithSymbol:@"smile" title:@"说话气泡" subtitle:@"点击时回应，水漂后报个数" control:self.petSpeechSwitch],
        [self rowWithSymbol:@"heart" title:@"偶尔说两句" subtitle:@"安静待着时，偶尔冒一句话" control:self.petChatSwitch],
        [self rowWithSymbol:@"info" title:@"试试气泡" subtitle:@"不用打开窗口，也能看见石头回应" control:self.petSayButton],
    ]];
    [self syncPetControls];
    return [self paneWithCards:@[companion,[self settingsGroup:@"屏幕打水漂" containing:skipping],[self settingsGroup:@"说话气泡" containing:speech]]];
}

#if __has_include(<Sparkle/Sparkle.h>)
- (void)verifyPetUpdateDeferral {
    NSString *suite=[@"app.painted-pebble.petupdateverification." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *defaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
    PebblePetController *pet=[[PebblePetController alloc] initWithDefaults:defaults];self.pet=pet;
    [pet setValue:@YES forKey:@"dragging"];
    __block NSUInteger installs=0;
    [self stageUpdateInstallation:^{installs++;}];
    dispatch_async(dispatch_get_main_queue(), ^{
        if(installs || !self.pendingInstall)exit(19);
        [pet setValue:@NO forKey:@"dragging"];[pet setValue:@YES forKey:@"menuOpen"];
        [self installPendingUpdateIfIdle];if(installs)exit(19);
        [pet setValue:@NO forKey:@"menuOpen"];[pet setValue:@YES forKey:@"skipEnding"];
        [self installPendingUpdateIfIdle];if(installs)exit(19);
        [pet setValue:@NO forKey:@"skipEnding"];[self installPendingUpdateIfIdle];
        if(installs!=1)exit(19);
        [self resetPendingUpdate];[pet invalidate];self.pet=nil;
        [defaults removePersistentDomainForName:suite];
        NSLog(@"Update installation defers during pet dragging/menu tracking/skipping and resumes after interaction.");
        [NSApp terminate:nil];
    });
}
#endif

- (void)verifyPetRenderer:(WKWebView *)web then:(void (^)(void))next {
    NSString *script=@"(()=>{const before=JSON.stringify(window.pebbleSnapshot());"
        "const current=window.pebbleHistory?.current,oldRecord=current?.faces,oldConfig=window.pebbleConfig.faces;"
        "const faces=value=>{window.pebbleConfig.faces=value;if(current)current.faces=value;};let png,off;"
        "try{faces('on');png=window.pebblePetFrame();faces('off');off=window.pebblePetFrame();"
        "for(let i=0;i<12;i++)window.pebblePetFrame();}"
        "finally{window.pebbleConfig.faces=oldConfig;if(current)current.faces=oldRecord;}"
        "const stone=window.pebbleSnapshot();const favoriteMatches=window.pebbleFavoritePet(stone)===window.pebblePetFrame();"
        "const sample={...stone,seed:373,texture:'broadStripes',colors:['#8b9891','#c3d0b5','#546e6b'],faces:'on'};"
        "const big=window.pebbleFavoritePet(sample,true),dots=window.pebbleFavoritePet({...sample,seed:104},true);"
        "const plain=window.pebbleFavoritePet({...sample,faces:'off'},true);"
        "const match=JSON.stringify(window.pebbleFavoritePet(stone,true))===JSON.stringify(window.pebblePetFrame(true));"
        "return {png,big,dots,expressions:match&&!plain.face&&big.face?.dots===false&&dots.face?.dots===true,"
        "favoriteMatches,faceVisible:png!==off,alive:!document.querySelector('canvas').getContext('webgl').isContextLost(),"
        "unchanged:before===JSON.stringify(window.pebbleSnapshot())}})()";
    [web evaluateJavaScript:script completionHandler:^(NSDictionary *result,NSError *error){
        NSData *png=[result[@"png"] isKindOfClass:NSString.class]?[[NSData alloc] initWithBase64EncodedString:result[@"png"] options:0]:nil;
        NSBitmapImageRep *bitmap=png?[NSBitmapImageRep imageRepWithData:png]:nil;
        if(error || ![result[@"favoriteMatches"] boolValue] || ![result[@"faceVisible"] boolValue] || ![result[@"alive"] boolValue] || ![result[@"unchanged"] boolValue] || bitmap.pixelsWide!=640 || bitmap.pixelsHigh!=640 ||
           !bitmap.hasAlpha || [bitmap colorAtX:0 y:0].alphaComponent>.01 || [bitmap colorAtX:320 y:320].alphaComponent<.1){
            NSLog(@"Pet export failed: error=%@ alive=%@ unchanged=%@ size=%ldx%ld alpha=%d",error,result[@"alive"],result[@"unchanged"],(long)bitmap.pixelsWide,(long)bitmap.pixelsHigh,bitmap.hasAlpha);exit(18);
        }
        NSString *sprite=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-frame-verification.png"];
        if(![png writeToFile:sprite atomically:YES])exit(18);
        NSString *suite=[@"app.painted-pebble.petverification." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *defaults=[[NSUserDefaults alloc] initWithSuiteName:suite];
        PebblePetController *pet=[[PebblePetController alloc] initWithDefaults:defaults];
        NSMutableSet *earnedBadges = [NSMutableSet set];
        pet.earnBadge = ^BOOL(NSString *badge) {
            if ([earnedBadges containsObject:badge]) return NO;
            [earnedBadges addObject:badge];
            return YES;
        };
        [pet setSuspended:YES];
        if(![pet setStonePNG:png] || pet.panel.opaque || pet.panel.canBecomeKeyWindow || pet.panel.isVisible)exit(18);
        if (![result[@"expressions"] boolValue]) { NSLog(@"Pet face extraction failed");exit(18); }
        NSView *expressionView=pet.panel.contentView;
        void (^snapshot)(NSString *)=^(NSString *name){
            NSBitmapImageRep *rep=[expressionView bitmapImageRepForCachingDisplayInRect:expressionView.bounds];
            [expressionView cacheDisplayInRect:expressionView.bounds toBitmapImageRep:rep];
            NSString *path=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:name];
            if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES])exit(18);
        };
        for (NSString *key in @[@"dots",@"big"]) {
            NSDictionary *sample=result[key];
            NSData *base=[[NSData alloc] initWithBase64EncodedString:sample[@"png"] options:0];
            if (![pet setStonePNG:base face:sample[@"face"]]) exit(18);
            snapshot([NSString stringWithFormat:@"pet-%@-open.png",key]);
            NSString *fixture=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:
                [NSString stringWithFormat:@"pet-%@-fixture.json",key]];
            if (![[NSJSONSerialization dataWithJSONObject:sample options:0 error:nil] writeToFile:fixture atomically:YES])exit(18);
            [pet setValue:@100 forKey:@"nextBlink"];
            [pet updateExpression:100 delta:.04 pointer:NSZeroPoint reduced:NO];
            [pet updateExpression:100.08 delta:.04 pointer:NSZeroPoint reduced:NO];
            if ([[pet valueForKey:@"lid"] doubleValue]<.99) exit(18);
            snapshot([NSString stringWithFormat:@"pet-%@-closed.png",key]);
            [pet updateExpression:100.22 delta:.04 pointer:NSZeroPoint reduced:YES];
            if ([[pet valueForKey:@"lid"] doubleValue]!=0) exit(18);
        }
        NSPoint right=NSMakePoint(NSMaxX(pet.panel.frame)+32,NSMidY(pet.panel.frame));
        [pet setValue:@0 forKey:@"nextGlance"];
        [pet updateExpression:101 delta:.05 pointer:right reduced:NO];
        NSPoint glance=[[pet valueForKey:@"gaze"] pointValue];
        if (glance.x<=0 || hypot(glance.x,glance.y)>1) exit(18);
        [pet updateExpression:101.1 delta:.04 pointer:right reduced:YES];
        if (!NSEqualPoints([[pet valueForKey:@"gaze"] pointValue],NSZeroPoint))exit(18);
        [pet setValue:@(CACurrentMediaTime()+5) forKey:@"nextBlink"];
        BOOL hit=NO,miss=NO;
        NSRect frame=pet.panel.frame;
        for(NSUInteger x=0;x<12;x++)for(NSUInteger y=0;y<12;y++){
            BOOL solid=[pet containsStoneAtScreenPoint:NSMakePoint(NSMinX(frame)+x*NSWidth(frame)/12,NSMinY(frame)+y*NSHeight(frame)/12)];
            hit|=solid;miss|=!solid;
        }
        if(!hit || !miss || [pet containsStoneAtScreenPoint:frame.origin])exit(18);
        NSPoint pointer=NSMakePoint(NSMidX(frame),NSMidY(frame));
        [pet beginDragAtPoint:pointer time:1];
        if(!pet.dragging || !pet.interacting)exit(18);
        [pet dragToPoint:NSMakePoint(pointer.x-90,pointer.y+80) time:1.05];
        if(NSEqualPoints(frame.origin,pet.panel.frame.origin))exit(18);
        [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:pointer reduced:NO];
        if ([[pet valueForKey:@"gaze"] pointValue].y>=0)exit(18);
        [pet endDragAtTime:1.08];if(pet.dragging || pet.interacting)exit(18);
        [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:pointer reduced:NO];
        if ([[pet valueForKey:@"alert"] doubleValue]<=0)exit(18);
        [pet beginDragAtPoint:pointer time:2];[pet setSuspended:YES];
        if(pet.dragging || pet.panel.isVisible)exit(18);
        [pet setSuspended:NO];
        [pet summon:nil];
        NSPoint start=pet.panel.frame.origin;
        [pet beginDragAtPoint:start time:2.1];
        [pet dragToPoint:NSMakePoint(start.x,start.y+42) time:2.2];
        NSPanel *projection=[pet valueForKey:@"groundPanel"];
        CGFloat ground=NSMidY(projection.frame);
        [pet dragToPoint:NSMakePoint(start.x,start.y+92) time:2.3];
        if (projection.animationBehavior!=NSWindowAnimationBehaviorNone || !projection.isVisible || !projection.ignoresMouseEvents || projection.canBecomeKeyWindow ||
            fabs(NSMidY(projection.frame)-ground)>1 || ground>start.y+30) exit(18);
        [pet setSuspended:YES];
        if (projection.isVisible) exit(18);
        [pet setSuspended:NO];[pet summon:nil];
        [pet beginDragAtPoint:pet.panel.frame.origin time:3];
        [pet dragToPoint:NSMakePoint(pet.panel.frame.origin.x-70,pet.panel.frame.origin.y) time:3.1];
        [pet endDragAtTime:3.11];
        if(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && (!pet.skipping || !pet.interacting))exit(20);
        [pet setSuspended:YES];if(pet.skipping || pet.interacting)exit(20);
        if(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && NSScreen.screens.count){
            pet.roaming=NO;[pet setSuspended:NO];[pet summon:nil];
            NSTimer *idleTimer=[pet valueForKey:@"timer"];
            double idleInterval=idleTimer.timeInterval;
            [pet skip:nil];
            NSTimer *skipTimer=[pet valueForKey:@"timer"];
            if (idleTimer.valid || !skipTimer.valid || skipTimer.timeInterval>=idleInterval) exit(20);
            double deadline=[NSDate timeIntervalSinceReferenceDate]+9;
            NSPoint initial=pet.panel.frame.origin;NSUInteger peakRipples=0;
            while(pet.interacting && [NSDate timeIntervalSinceReferenceDate]<deadline){
                [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.025]];
                peakRipples=MAX(peakRipples,pet.effects.rippleCount);
            }
            if ([[pet valueForKey:@"wetness"] doubleValue]<=0) exit(20);
            // Compare the same pose, without stepping the physics between samples.
            NSView *spriteView=pet.panel.contentView;
            NSBitmapImageRep *(^capture)(NSString *)=^NSBitmapImageRep *(NSString *name){
                NSBitmapImageRep *image=[spriteView bitmapImageRepForCachingDisplayInRect:spriteView.bounds];
                [spriteView cacheDisplayInRect:spriteView.bounds toBitmapImageRep:image];
                NSString *path=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:name];
                if(![[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES])exit(20);
                return image;
            };
            [pet setValue:@1 forKey:@"wetness"];
            NSBitmapImageRep *wet=capture(@"pet-wet-preview.png");
            [pet setValue:@0 forKey:@"wetness"];
            NSBitmapImageRep *dry=capture(@"pet-dry-preview.png");
            NSUInteger darkened=0;
            for (NSInteger y=0;y<dry.pixelsHigh;y+=4) for (NSInteger x=0;x<dry.pixelsWide;x+=4) {
                NSColor *a=[dry colorAtX:x y:y], *b=[wet colorAtX:x y:y];
                if (fabs(a.alphaComponent-b.alphaComponent)>.012) exit(20);
                if (a.alphaComponent>.99 && a.greenComponent-b.greenComponent>.012) darkened++;
            }
            if (!darkened) { NSLog(@"Missing wet contact shading");exit(20); }
            [pet setValue:@1 forKey:@"wetness"];
            [pet setValue:@(CACurrentMediaTime()-3) forKey:@"lastSplash"];
            [NSApp sendAction:NSSelectorFromString(@"tick:") to:pet from:nil];
            if ([[pet valueForKey:@"wetness"] doubleValue]!=0) exit(20);
            NSTimer *restored=[pet valueForKey:@"timer"];
            if (skipTimer.valid || !restored.valid || fabs(restored.timeInterval-idleInterval)>.00001) exit(20);
            if(pet.interacting || !peakRipples || fabs(initial.x-pet.panel.frame.origin.x)<30 ||
               ![pet.effects.message hasPrefix:@"漂了 "]) {NSLog(@"Live skipping failed: %@ ripples=%lu",pet.effects.message,(unsigned long)peakRipples);exit(20);}
            NSView *liveBubble=pet.effects.bubblePanel.contentView;
            NSBitmapImageRep *livePNG=[liveBubble bitmapImageRepForCachingDisplayInRect:liveBubble.bounds];
            [liveBubble cacheDisplayInRect:liveBubble.bounds toBitmapImageRep:livePNG];
            NSString *livePath=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-skipping-bubble.png"];
            if(![[livePNG representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:livePath atomically:YES])exit(20);
            if (![earnedBadges containsObject:@"skip"] || [defaults integerForKey:@"PetBestSkipCount"] <= 0 ||
                [defaults integerForKey:@"PetBestSkipDistance"] <= 0 ||
                ![pet.effects.message containsString:@"获得纪念章「水漂新纪录」"]) exit(20);
            NSLog(@"Live timer skipping, visible ripples, settling and completion speech verified: %@",pet.effects.message);
            [pet setSuspended:YES];if(pet.effects.message || pet.effects.rippleCount)exit(20);
        }
        [pet setSuspended:NO];
        NSMenu *menu=[pet valueForKey:@"petMenu"];
        NSMenuItem *focus = [menu itemWithTitle:@"陪我专注 · 25 分钟"];
        if (!focus || ![NSApp sendAction:focus.action to:focus.target from:focus]) exit(21);
        NSDate *deadline = [pet valueForKey:@"focusDeadline"];
        if (deadline.timeIntervalSinceNow < 1495) exit(21);
        [pet setValue:@(CACurrentMediaTime()+8) forKey:@"nextBlink"];
        for (int i=0;i<5;i++) [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:NSZeroPoint reduced:NO];
        if ([[pet valueForKey:@"gaze"] pointValue].x<=0) exit(21);
        snapshot(@"pet-focus-preview.png");
        NSMenu *focusMenu = [pet valueForKey:@"petMenu"];
        NSMenuItem *stopFocus = focusMenu.itemArray.firstObject;
        if (![stopFocus.title hasPrefix:@"结束专注"] ||
            ![NSApp sendAction:stopFocus.action to:stopFocus.target from:stopFocus] ||
            [pet valueForKey:@"focusDeadline"]) exit(21);
        [NSApp sendAction:focus.action to:focus.target from:focus];
        [pet setValue:[NSDate dateWithTimeIntervalSinceNow:-1] forKey:@"focusDeadline"];
        [NSApp sendAction:NSSelectorFromString(@"tick:") to:pet from:nil];
        if ([pet valueForKey:@"focusDeadline"] || ![pet.effects.message hasPrefix:@"专注结束"]) exit(21);
        NSButton *rest = [pet.effects.bubblePanel.contentView valueForKey:@"restButton"];
        if (rest.hidden || ![pet.effects.message containsString:@"获得纪念章「专注时刻」"]) exit(21);
        [rest performClick:nil];
        NSDate *breakDeadline = [pet valueForKey:@"focusDeadline"];
        if (breakDeadline.timeIntervalSinceNow < 295 ||
            ![[pet valueForKey:@"takingFocusBreak"] boolValue]) exit(21);
        [pet setValue:[NSDate dateWithTimeIntervalSinceNow:-1] forKey:@"focusDeadline"];
        [NSApp sendAction:NSSelectorFromString(@"tick:") to:pet from:nil];
        NSButton *restart = [pet.effects.bubblePanel.contentView valueForKey:@"restartButton"];
        if (![pet.effects.message hasPrefix:@"休息结束"] || !restart.enabled) exit(21);
        [restart performClick:nil];
        NSDate *restarted = [pet valueForKey:@"focusDeadline"];
        if (restarted.timeIntervalSinceNow < 1495) exit(21);
        [NSApp sendAction:focus.action to:focus.target from:focus];
        NSMenu *durationMenu = [[[pet valueForKey:@"petMenu"] itemWithTitle:@"选择专注时长"] submenu];
        NSMenuItem *duration = [durationMenu itemWithTitle:@"45 分钟"];
        if (!duration || ![NSApp sendAction:duration.action to:duration.target from:duration]) exit(21);
        NSDate *savedDeadline = [pet valueForKey:@"focusDeadline"];
        PebblePetController *resumed = [[PebblePetController alloc] initWithDefaults:defaults];
        if (savedDeadline.timeIntervalSinceNow < 2695 ||
            ![[resumed valueForKey:@"focusDeadline"] isEqual:savedDeadline]) exit(21);
        NSMenuItem *resumedFocus = [[resumed valueForKey:@"petMenu"] itemArray].firstObject;
        if (![resumedFocus.title hasPrefix:@"结束专注"]) exit(21);
        [resumed invalidate];
        [NSApp sendAction:focus.action to:focus.target from:focus];
        NSMenu *recentMenu = [[[pet valueForKey:@"petMenu"] itemWithTitle:@"选择专注时长"] submenu];
        if (recentMenu.itemArray.firstObject.tag != 45 || [defaults objectForKey:@"PetFocusSession"]) exit(21);
        __block BOOL collected = NO;
        pet.collectStone = ^{ collected = YES; };
        NSMenuItem *collect = [[pet valueForKey:@"petMenu"] itemWithTitle:@"收藏这颗"];
        if (!collect.enabled || ![NSApp sendAction:collect.action to:collect.target from:collect] || !collected) exit(21);
        pet.collectStone = nil;
        NSLog(@"Focus start, cancel, expiry and pet collection menu verified.");
        NSMenuItem *beforeReplay = [[pet valueForKey:@"petMenu"] itemWithTitle:@"重读上句"];
        if (!beforeReplay || beforeReplay.enabled) exit(21);
        NSArray *originalQuotes = [pet valueForKey:@"quotes"];
        NSString *episodeLink = @"https://www.xiaoyuzhoufm.com/episode/695e6552c1e012a7abe361d0";
        [pet setValue:@[@{@"text":@"重读测试", @"episode":episodeLink}] forKey:@"quotes"];
        [pet say:nil];
        [pet.effects clear];
        NSMenuItem *replay = [[pet valueForKey:@"petMenu"] itemWithTitle:@"重读上句"];
        if (!replay.enabled || ![NSApp sendAction:replay.action to:replay.target from:replay] ||
            ![pet.effects.message isEqualToString:@"重读测试"] ||
            ![[[pet.effects.bubblePanel.contentView valueForKey:@"episodeURL"] absoluteString] isEqualToString:episodeLink]) exit(21);
        NSMenuItem *favorite = [[pet valueForKey:@"petMenu"] itemWithTitle:@"收藏上句"];
        if (!favorite.enabled || ![NSApp sendAction:favorite.action to:favorite.target from:favorite]) exit(21);
        [NSApp sendAction:favorite.action to:favorite.target from:favorite];
        NSArray *savedQuotes = [defaults arrayForKey:@"PetFavoriteQuotes"];
        if (savedQuotes.count != 1 || ![savedQuotes.firstObject[@"text"] isEqual:@"重读测试"] ||
            ![savedQuotes.firstObject[@"episode"] isEqual:episodeLink]) exit(21);
        [pet setValue:originalQuotes forKey:@"quotes"];
        [pet setValue:@(NSNotFound) forKey:@"lastQuoteIndex"];
        [pet.effects clear];
        NSMenu *activities=[menu itemWithTitle:@"做点什么"].submenu;
        NSMenuItem *podcast=[activities itemWithTitle:@"录播客"];
        NSMenuItem *sleep=[activities itemWithTitle:@"睡觉"];
        if(!podcast || !sleep || ![NSApp sendAction:podcast.action to:podcast.target from:podcast] ||
           ![pet.panel.contentView.accessibilityValue isEqual:@"录播客中"] || !pet.effects.message.length)exit(21);
        [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:NSZeroPoint reduced:NO];
        if ([[pet valueForKey:@"gaze"] pointValue].x<=0)exit(21);
        NSView *podcastView=pet.panel.contentView;
        NSBitmapImageRep *podcastPreview=[podcastView bitmapImageRepForCachingDisplayInRect:podcastView.bounds];
        [podcastView cacheDisplayInRect:podcastView.bounds toBitmapImageRep:podcastPreview];
        NSString *podcastPath=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-podcast-preview.png"];
        if(![[podcastPreview representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:podcastPath atomically:YES])exit(21);
        if(![NSApp sendAction:sleep.action to:sleep.target from:sleep] ||
           ![pet.panel.contentView.accessibilityValue isEqual:@"睡觉中"] || pet.effects.message)exit(21);
        [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:NSZeroPoint reduced:YES];
        if ([[pet valueForKey:@"lid"] doubleValue]!=1) exit(21);
        NSBitmapImageRep *sleepPreview=[podcastView bitmapImageRepForCachingDisplayInRect:podcastView.bounds];
        [podcastView cacheDisplayInRect:podcastView.bounds toBitmapImageRep:sleepPreview];
        NSString *sleepPath=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-sleep-preview.png"];
        if(![[sleepPreview representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:sleepPath atomically:YES])exit(21);
        NSPoint wakePoint=pet.panel.frame.origin;
        [pet beginDragAtPoint:wakePoint time:5];
        [pet endDragAtTime:5.01];
        if(pet.panel.contentView.accessibilityValue || pet.effects.message || pet.dragging)exit(21);
        NSArray *outingTitles=@[@"露营",@"野炊",@"戴耳机"];
        NSArray *outingValues=@[@"露营中",@"野炊中",@"戴着耳机"];
        NSArray *outingFiles=@[@"pet-camp-preview.png",@"pet-cook-preview.png",@"pet-headphones-preview.png"];
        NSBitmapImageRep *litCamp=nil;
        for(NSUInteger i=0;i<outingTitles.count;i++){
            NSMenuItem *item=[activities itemWithTitle:outingTitles[i]];
            if(!item || ![NSApp sendAction:item.action to:item.target from:item] ||
               ![pet.panel.contentView.accessibilityValue isEqual:outingValues[i]])exit(21);
            if (i == 0) {
                SEL toggle = NSSelectorFromString(@"toggleCampLamp");
                [NSApp sendAction:toggle to:pet from:nil];
                litCamp=[podcastView bitmapImageRepForCachingDisplayInRect:podcastView.bounds];
                [podcastView cacheDisplayInRect:podcastView.bounds toBitmapImageRep:litCamp];
                NSString *litPath=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-camp-lit-preview.png"];
                if(![[litCamp representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:litPath atomically:YES])exit(21);
                if (![[pet valueForKey:@"campLampOn"] boolValue] || ![earnedBadges containsObject:@"camp"]) exit(21);
                [NSApp sendAction:toggle to:pet from:nil];
                if ([[pet valueForKey:@"campLampOn"] boolValue]) exit(21);
            }
            if (i==1) {
                for (int k=0;k<5;k++) [pet updateExpression:CACurrentMediaTime() delta:.05 pointer:NSZeroPoint reduced:NO];
                if ([[pet valueForKey:@"gaze"] pointValue].x<=0) exit(21);
            }
            if (i==2) {
                [pet setValue:@(CACurrentMediaTime()-.4) forKey:@"activityStart"];
                [pet setValue:@(CACurrentMediaTime()-.033) forKey:@"lastTick"];
                [NSApp sendAction:NSSelectorFromString(@"tick:") to:pet from:nil];
                double lag=[[pet valueForKey:@"headsetLag"] doubleValue];
                BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || NSProcessInfo.processInfo.lowPowerModeEnabled;
                if (fabs(lag)>1.4 || (reduced ? lag!=0 : fabs(lag)<.01)) exit(21);
            }
            NSBitmapImageRep *preview=[podcastView bitmapImageRepForCachingDisplayInRect:podcastView.bounds];
            [podcastView cacheDisplayInRect:podcastView.bounds toBitmapImageRep:preview];
            if (i==0) {
                // Exclude the tent itself. Light must affect opaque stone without filling transparent pixels.
                NSUInteger changed=0;
                NSRect tent=NSInsetRect(pet.campFrame,-2,-2);
                CGFloat density=preview.pixelsWide/NSWidth(podcastView.bounds);
                for (NSInteger y=0;y<preview.pixelsHigh;y+=4) for (NSInteger x=0;x<preview.pixelsWide;x+=4) {
                    if (NSPointInRect(NSMakePoint(x/density,(preview.pixelsHigh-y)/density),tent)) continue;
                    NSColor *off=[preview colorAtX:x y:y], *on=[litCamp colorAtX:x y:y];
                    if (fabs(off.alphaComponent-on.alphaComponent)>.01) { NSLog(@"Lamp changed alpha at %ld,%ld",x,y); exit(21); }
                    if (off.alphaComponent>.99 && (fabs(on.redComponent-off.redComponent)+fabs(on.blueComponent-off.blueComponent)>.006)) changed++;
                }
                if (!changed) { NSLog(@"Missing lamp reflection on stone"); exit(21); }
            } else if (i==2) {
                NSRect frame=pet.podcastShortcutFrame;
                CGFloat scale=NSWidth(frame)/56;
                NSPoint crown=NSMakePoint(NSMidX(frame)+pet.headbandOffset*scale,NSMaxY(frame)-4*scale);
                NSPoint cup=NSMakePoint(NSMinX(frame)+7*scale,NSMinY(frame)+17*scale);
                NSPoint center=NSMakePoint(NSMidX(frame),cup.y);
                if (![pet containsPodcastShortcut:[pet.panel convertPointToScreen:crown]] ||
                    ![pet containsPodcastShortcut:[pet.panel convertPointToScreen:cup]] ||
                    [pet containsPodcastShortcut:[pet.panel convertPointToScreen:center]]) exit(21);
            }
            NSString *path=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:outingFiles[i]];
            if(![[preview representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES])exit(21);
        }
        [pet summon:nil];
        if(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && !NSProcessInfo.processInfo.lowPowerModeEnabled){
            pet.roaming=YES;
            NSMutableSet *seen=[NSMutableSet set];
            for(NSUInteger attempt=0;attempt<128 && seen.count<5;attempt++){
                [pet summon:nil];[pet setValue:@0 forKey:@"nextWander"];
                [NSApp sendAction:NSSelectorFromString(@"tick:") to:pet from:nil];
                id value=pet.panel.contentView.accessibilityValue;
                if(value)[seen addObject:value];
                if(value && !pet.casualSpeech && pet.effects.message)exit(21);
                pet.roaming=NO;
                if(pet.panel.contentView.accessibilityValue)exit(21);
                pet.roaming=YES;
            }
            if(seen.count!=5)exit(21);
        }
        [pet setSuspended:YES];
        NSLog(@"Manual and roaming pet activities, quote settings and click-to-wake verified.");
        pet.skippingEnabled=NO;pet.skipLimit=7;pet.speechEnabled=NO;pet.casualSpeech=YES;
        PebblePetController *restored=[[PebblePetController alloc] initWithDefaults:defaults];
        if(restored.skippingEnabled || restored.speechEnabled || !restored.casualSpeech || restored.skipLimit!=7)exit(20);
        [restored invalidate];
        PebblePetEffects *effects=[PebblePetEffects new];
        __block NSUInteger updateClicks = 0;
        if (![effects showUpdateWithAction:^{ updateClicks++; }] ||
            ![effects.message isEqualToString:@"更新到最新版"]) exit(20);
        NSButton *updateBubble = [effects.bubblePanel.contentView valueForKey:@"episodeButton"];
        NSRect updateScreen = NSScreen.mainScreen.visibleFrame;
        NSView *updateView = effects.bubblePanel.contentView;
        NSTextField *updateLabel = [updateView valueForKey:@"label"];
        if (updateLabel.hidden || updateLabel.alignment != NSTextAlignmentCenter ||
            ![updateLabel.stringValue isEqualToString:effects.message]) exit(20);
        for (NSNumber *below in @[@NO, @YES]) {
            CGFloat anchorY = below.boolValue ? NSMaxY(updateScreen)-140 : NSMinY(updateScreen)+100;
            NSRect updateAnchor = NSMakeRect(NSMidX(updateScreen)-80, anchorY, 160, 140);
            [effects updateAtTime:CACurrentMediaTime() anchor:updateAnchor visible:updateScreen];
            NSRect title = updateLabel.frame;
            CGFloat bodyCenterY = NSMidY(updateView.bounds) + (below.boolValue ? -3 : 3);
            if (fabs(NSMidX(title)-NSMidX(updateView.bounds)) > 1 ||
                fabs(NSMidY(title)-bodyCenterY) > 1) exit(20);
        }
        [updateBubble performClick:nil];
        [updateBubble performClick:nil];
        if (updateClicks != 1) exit(20);
        [effects clear];
        NSURL *episode = [NSURL URLWithString:@"https://www.xiaoyuzhoufm.com/episode/695e6552c1e012a7abe361d0"];
        [effects showMessage:@"慢一点。" episodeURL:episode priority:PebblePetMessageInteraction duration:5];
        NSSize shortSize = effects.bubblePanel.frame.size;
        NSString *longQuote = [@"我们不能停止想象其他生活的可能性。" stringByPaddingToLength:96
                                        withString:@"我们不能停止想象其他生活的可能性。" startingAtIndex:0];
        [effects showMessage:longQuote episodeURL:episode priority:PebblePetMessageInteraction duration:5];
        NSView *linkedBubble = effects.bubblePanel.contentView;
        NSTextView *linkedText = [linkedBubble valueForKey:@"linkedText"];
        if (effects.bubblePanel.frame.size.width <= shortSize.width ||
            effects.bubblePanel.frame.size.height <= shortSize.height ||
            [linkedText.layoutManager glyphRangeForTextContainer:linkedText.textContainer].length != linkedText.layoutManager.numberOfGlyphs ||
            ![linkedText.string isEqualToString:longQuote]) exit(20);
        [effects clear];
        if(![effects showMessage:@"提醒展示接口" priority:PebblePetMessageReminder duration:5] ||
           [effects showMessage:@"闲聊" priority:PebblePetMessageAmbient duration:5] || ![effects.message isEqual:@"提醒展示接口"])exit(20);
        NSScreen *screen=NSScreen.screens.firstObject;
        NSRect visible=screen?screen.visibleFrame:NSMakeRect(0,0,1440,900);
        NSRect anchor=NSMakeRect(NSMidX(visible)-80,NSMinY(visible)+100,160,140);
        [effects updateAtTime:CACurrentMediaTime() anchor:anchor visible:visible];
        if(!effects.bubblePanel.isVisible || !effects.bubblePanel.ignoresMouseEvents || effects.bubblePanel.canBecomeKeyWindow ||
            !NSContainsRect(visible,effects.bubblePanel.frame))exit(20);
        NSView *bubble=effects.bubblePanel.contentView;
        NSBitmapImageRep *bubblePNG=[bubble bitmapImageRepForCachingDisplayInRect:bubble.bounds];
        [bubble cacheDisplayInRect:bubble.bounds toBitmapImageRep:bubblePNG];
        NSString *bubblePath=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-bubble-verification.png"];
        if(![[bubblePNG representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:bubblePath atomically:YES])exit(20);
        for(NSUInteger i=0;i<10;i++)[effects addRippleAt:NSMakePoint(NSMidX(visible)+i*8,NSMinY(visible)+40) color:NSColor.systemTealColor];
        NSUInteger expectedRipples=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion?0:6;
        if(effects.rippleCount!=expectedRipples)exit(20);
        NSPanel *ringPanel=[effects valueForKey:@"ripplePanel"];
        if(expectedRipples){
            if (!ringPanel.isVisible || ringPanel.opaque || !ringPanel.ignoresMouseEvents || ringPanel.canBecomeKeyWindow ||
                ringPanel.animationBehavior!=NSWindowAnimationBehaviorNone ||
                ringPanel.contentView.subviews.count!=expectedRipples) exit(20);
            [effects updateAtTime:CACurrentMediaTime()+.25 anchor:anchor visible:visible];
            NSView *ring=ringPanel.contentView.subviews.firstObject;
            if (fabs(NSMidX(ringPanel.contentView.subviews.lastObject.frame)-NSMidX(ring.frame)-40)>1)exit(20);
            NSBitmapImageRep *rep=[ring bitmapImageRepForCachingDisplayInRect:ring.bounds];
            [ring cacheDisplayInRect:ring.bounds toBitmapImageRep:rep];BOOL painted=NO;
            for(NSInteger y=0;y<rep.pixelsHigh;y++)for(NSInteger x=0;x<rep.pixelsWide;x++)if([rep colorAtX:x y:y].alphaComponent>.02)painted=YES;
            if(!painted)exit(20);
        }
        [effects updateAtTime:CACurrentMediaTime()+40 anchor:anchor visible:visible];
        if(effects.message || effects.bubblePanel.isVisible || effects.rippleCount || ringPanel.isVisible)exit(20);
        [effects showMessage:@"测试关闭" priority:PebblePetMessageInteraction duration:5];effects.speechEnabled=NO;
        if(effects.message || [effects showMessage:@"不得显示" priority:PebblePetMessageReminder duration:5])exit(20);
        [effects clear];
        BOOL oldPreview=self.settingsPreview;NSInteger oldPass=self.shotPassNumber;
        self.settingsPreview=YES;self.shotPassNumber=2;[self buildSettings];
        self.settingsPreview=oldPreview;self.shotPassNumber=oldPass;
        if(self.panes.count!=5 || ![self.sectionButtons[PetPaneIndex].title isEqual:@"桌宠"] ||
           ![self.petSwitch isDescendantOf:self.panes[PetPaneIndex]] || [self.petSwitch isDescendantOf:self.panes[GeneralPaneIndex]] ||
           ![self.sectionButtons[PassPaneIndex].title isEqual:@"石头证"] || ![self.sectionButtons[AboutPaneIndex].title isEqual:@"关于"])exit(20);
        [self showPaneAtIndex:PetPaneIndex];if(self.selectedSettingsPane!=PetPaneIndex)exit(20);
        NSLog(@"Pet tab routing, horizontal gesture skipping, preferences, speech priority/bounds/expiry/disable and ripple teardown verified.");
        pet.sizeIndex=2;pet.roaming=NO;
        NSView *view=pet.panel.contentView;
        NSBitmapImageRep *drawing=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:drawing];
        NSString *windowImage=[[self.testPreviewPath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pet-window-verification.png"];
        if(![[drawing representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:windowImage atomically:YES])exit(18);
        if(pet.sizeIndex!=2 || pet.roaming || !pet.stoneImage)exit(18);
        if (NSScreen.screens.count) {
            NSMenu *home = [[[pet valueForKey:@"petMenu"] itemWithTitle:@"落脚点"] submenu];
            NSMenuItem *corner = [home itemWithTitle:@"左上角"];
            if (!corner || ![NSApp sendAction:corner.action to:corner.target from:corner]) exit(21);
            NSRect area = pet.panel.screen.visibleFrame;
            NSRect position = pet.panel.frame;
            if (fabs(NSMinX(position)-NSMinX(area)) > 1 || fabs(NSMaxY(position)-NSMaxY(area)) > 1) exit(21);
            NSPoint custom = NSMakePoint(NSMidX(area)-NSWidth(position)/2,NSMidY(area)-NSHeight(position)/2);
            [pet.panel setFrameOrigin:custom];
            NSMenuItem *remember = [home itemWithTitle:@"记住这里"];
            if (!remember || ![NSApp sendAction:remember.action to:remember.target from:remember]) exit(21);
            [pet.panel setFrameOrigin:position.origin];
            [pet summon:nil];
            if (hypot(NSMinX(pet.panel.frame)-custom.x,NSMinY(pet.panel.frame)-custom.y) > 1) exit(21);
            [pet setSuspended:NO];
            NSMenu *campMenu = [[[pet valueForKey:@"petMenu"] itemWithTitle:@"桌角营地"] submenu];
            NSMenuItem *pitchCamp = [campMenu itemWithTitle:@"摆出营地"];
            if (!pitchCamp || ![NSApp sendAction:pitchCamp.action to:pitchCamp.target from:pitchCamp]) exit(21);
            NSPanel *camp = [pet valueForKey:@"campPanel"];
            if (!camp.isVisible || ![camp.contentView accessibilityPerformPress]) exit(21);
            NSDictionary *savedCamp = [defaults dictionaryForKey:@"DesktopPetCamp"];
            if (![savedCamp[@"enabled"] boolValue] || ![savedCamp[@"light"] boolValue] || !savedCamp[@"placement"]) exit(21);
            campMenu = [[[pet valueForKey:@"petMenu"] itemWithTitle:@"桌角营地"] submenu];
            NSMenuItem *visit = [campMenu itemWithTitle:@"回营地"];
            if (!visit.enabled || ![NSApp sendAction:visit.action to:visit.target from:visit] ||
                fabs(NSMidX(pet.panel.frame)-NSMidX(camp.frame)) > NSWidth(pet.panel.frame)) exit(21);
            [pet setSuspended:YES];
            if (camp.isVisible) exit(21);
            [pet setSuspended:NO];
            if (!camp.isVisible || ![[pet valueForKey:@"campLight"] boolValue]) exit(21);
            NSLog(@"Persistent campsite, lamp toggle, return and suspension verified.");
            NSLog(@"Pet corner home and remembered two-axis placement verified.");
        }
        [pet invalidate];
        if(pet.panel.isVisible || [pet valueForKey:@"timer"])exit(18);
        [defaults removePersistentDomainForName:suite];
        NSLog(@"Transparent pet sprite, burst exports preserving the live context/stone, pointer samples, nonactivating window, size/quiet settings and teardown verified.");next();
    }];
}
@end
