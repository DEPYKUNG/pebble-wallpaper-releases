#import "PebbleAppInternal.h"

@implementation PebbleApp (Updates)

#if __has_include(<Sparkle/Sparkle.h>)
// Restore the old preference even if the process stops during a download.
static NSString *const TemporarilyEnabledDownloads = @"PebbleTemporarilyEnabledAutomaticDownloads";
static char ApprovedUpdateIdleContext;

- (void)restoreTemporaryAutomaticDownloads:(SPUUpdater *)updater {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:TemporarilyEnabledDownloads] || !updater.allowsAutomaticUpdates) return;
    updater.automaticallyDownloadsUpdates = NO;
    [defaults removeObjectForKey:TemporarilyEnabledDownloads];
}

- (void)beginApprovedUpdateWhenIdle:(SPUUpdater *)updater {
    if (self.userApprovedUpdate) return;
    if (updater.sessionInProgress) {
        if (!self.observingUpdateIdle) {
            self.observingUpdateIdle = YES;
            [updater addObserver:self forKeyPath:@"sessionInProgress"
                         options:0 context:&ApprovedUpdateIdleContext];
        }
        return;
    }
    self.userApprovedUpdate = YES;
    if (!updater.automaticallyDownloadsUpdates) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:TemporarilyEnabledDownloads];
        updater.automaticallyDownloadsUpdates = YES;
    }
    [updater checkForUpdatesInBackground];
}

- (BOOL)handleApprovedUpdateObservation:(SPUUpdater *)updater context:(void *)context {
    if (context != &ApprovedUpdateIdleContext) return NO;
    if (updater.sessionInProgress) return YES;
    [updater removeObserver:self forKeyPath:@"sessionInProgress" context:context];
    self.observingUpdateIdle = NO;
    // Sparkle briefly marks the session busy again while probing for pending
    // installers after a check. Defer to the next main-queue cycle, then recheck.
    dispatch_async(dispatch_get_main_queue(), ^{ [self beginApprovedUpdateWhenIdle:updater]; });
    return YES;
}

- (BOOL)updater:(SPUUpdater *)updater shouldProceedWithUpdate:(SUAppcastItem *)item
    updateCheck:(SPUUpdateCheck)check error:(NSError **)error {
    if (check != SPUUpdateCheckUpdatesInBackground || self.userApprovedUpdate) return YES;
    self.backgroundUpdateFound = YES;
    if (error) *error = [NSError errorWithDomain:@"app.painted-pebble.update" code:1
        userInfo:@{NSLocalizedDescriptionKey:@"等待用户确认更新。"}];
    return NO;
}

- (void)showBackgroundUpdateInvitation {
    SPUUpdater *updater = self.updaterController.updater;
    if (!updater.automaticallyChecksForUpdates) return;
    __weak PebbleApp *weakSelf = self;
    void (^install)(void) = ^{
        [weakSelf beginApprovedUpdateWhenIdle:updater];
    };
#ifdef PEBBLE_UPDATE_TEST
    // Substitute the click only. Sparkle must still reach this invitation
    // through the production delegate that denies the first background check.
    NSArray *arguments = NSProcessInfo.processInfo.arguments;
    if ([arguments containsObject:@"--decline-update-test"]) {
        NSLog(@"Loopback: declined update invitation.");
        return;
    }
    if ([arguments containsObject:@"--approve-update-test"]) {
        NSLog(@"Loopback: approved update invitation.");
        install();
        return;
    }
#endif
    if ([self.pet showUpdateWithAction:install]) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Pebble Wallpaper 有新版本";
    [alert addButtonWithTitle:@"更新到最新版"];
    [alert addButtonWithTitle:@"稍后"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([alert runModal] == NSAlertFirstButtonReturn) install();
}

- (BOOL)updater:(SPUUpdater *)updater willInstallUpdateOnQuit:(SUAppcastItem *)item
    immediateInstallationBlock:(void (^)(void))install {
    // Sparkle may restart the process without calling didFinishUpdateCycle.
    // The archive is ready now, so the temporary setting is no longer needed.
    [self restoreTemporaryAutomaticDownloads:updater];
#ifdef PEBBLE_UPDATE_TEST
    // Logged so the loopback harness can assert against the same path production takes.
    NSLog(@"Verified update %@ ready to install.", item.versionString);
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--approve-update-test"]) {
        if (updater.automaticallyDownloadsUpdates ||
            [NSUserDefaults.standardUserDefaults boolForKey:TemporarilyEnabledDownloads]) exit(11);
        NSLog(@"Loopback: automatic download preference restored.");
    }
#endif
    // The wallpaper is a login agent that users never quit, so waiting for
    // termination could strand them on an old build for weeks. Install right
    // away instead; Sparkle relaunches the wallpaper with no interface shown.
    [self stageUpdateInstallation:install];
    return YES;
}

- (void)stageUpdateInstallation:(void (^)(void))install {
    self.pendingInstall = install;
    self.installationRequested = NO;
#ifdef PEBBLE_UPDATE_TEST
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--defer-update-test"]) {
        [self showSettings:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            if (self.installationRequested || !self.pendingInstall) exit(11);
            NSLog(@"Update deferred while settings are open; closing settings now.");
            [self.settings close];
        });
    }
#endif
    // Sparkle may only use the handler after this delegate has returned YES.
    dispatch_async(dispatch_get_main_queue(), ^{ [self installPendingUpdateIfIdle]; });
}

// Relaunching while the interactive window is open would discard it mid-use.
- (void)installPendingUpdateIfIdle {
    if (!self.pendingInstall || self.installationRequested || self.settings.isVisible || self.pet.interacting) return;
    self.installationRequested = YES;
    void (^install)(void) = self.pendingInstall;
    install();
    // An application or system service can cancel termination. Keep the handler
    // so closing settings or the next idle opportunity can retry, without looping.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
        if (self.pendingInstall == install) self.installationRequested = NO;
    });
}

- (void)resetPendingUpdate {
    self.pendingInstall = nil;
    self.installationRequested = NO;
}

- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error {
    [self resetPendingUpdate];
    if (!self.backgroundUpdateFound) NSLog(@"Update aborted: %@", error);
}
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check
    error:(NSError *)error {
    [self resetPendingUpdate];
    self.userApprovedUpdate = NO;
    [self restoreTemporaryAutomaticDownloads:updater];
    if (self.backgroundUpdateFound) {
        self.backgroundUpdateFound = NO;
        dispatch_async(dispatch_get_main_queue(), ^{ [self showBackgroundUpdateInvitation]; });
    }
}

- (void)settingsDidClose:(NSNotification *)notification {
    // NSWindowWillClose arrives before isVisible changes.
    dispatch_async(dispatch_get_main_queue(), ^{ [self installPendingUpdateIfIdle]; });
}
#endif

#if __has_include(<Sparkle/Sparkle.h>)
- (void)toggleAutomaticChecks:(NSSwitch *)sender {
    SPUUpdater *updater = self.updaterController.updater;
    updater.automaticallyChecksForUpdates = sender.state == NSControlStateValueOn;
    if (updater.automaticallyChecksForUpdates && !self.userApprovedUpdate) {
        [self restoreTemporaryAutomaticDownloads:updater];
    }
}

#endif

@end
