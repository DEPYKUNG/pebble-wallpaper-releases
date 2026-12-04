#import "PebbleAppInternal.h"
#import "PebbleAppCosmosClock.h"
#import <CoreAudio/CoreAudio.h>

static NSString *const CosmosRunningSeconds = @"CosmosRunningSeconds";
static NSString *const CosmosPlayingSeconds = @"CosmosPlayingSeconds";
static void *RunningApplicationsObservation = &RunningApplicationsObservation;

static NSTimeInterval CosmosUptime(void) {
    return NSProcessInfo.processInfo.systemUptime;
}

static BOOL CosmosSupportsAudioOutput(void) {
    if (@available(macOS 14.2, *)) return YES;
    return NO;
}

static BOOL CosmosPIDHasOutput(pid_t pid) {
    if (@available(macOS 14.2, *)) {
        AudioObjectID process = kAudioObjectUnknown;
        UInt32 size = sizeof(process);
        AudioObjectPropertyAddress translate = {
            kAudioHardwarePropertyTranslatePIDToProcessObject,
            kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
        };
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &translate, sizeof(pid), &pid,
                                       &size, &process) != noErr || process == kAudioObjectUnknown) return NO;
        AudioObjectPropertyAddress output = {
            kAudioProcessPropertyIsRunningOutput,
            kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
        };
        UInt32 playing = 0;
        size = sizeof(playing);
        return AudioObjectGetPropertyData(process, &output, 0, NULL, &size, &playing) == noErr && playing;
    }
    return NO;
}

static PebbleCosmosClock *LoadCosmosClock(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return [[PebbleCosmosClock alloc] initWithRunningSeconds:[defaults doubleForKey:CosmosRunningSeconds]
                                            playingSeconds:[defaults doubleForKey:CosmosPlayingSeconds]];
}

@implementation PebbleApp (CosmosTimers)
- (void)startCosmosTimers {
    self.cosmosClock = LoadCosmosClock();
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    NSNotificationCenter *events = workspace.notificationCenter;
    [events addObserver:self selector:@selector(cosmosWillSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [events addObserver:self selector:@selector(cosmosDidWake:) name:NSWorkspaceDidWakeNotification object:nil];
    [workspace addObserver:self forKeyPath:@"runningApplications" options:0 context:RunningApplicationsObservation];
    [self updateCosmosProcesses];
}

- (void)stopCosmosTimers {
    if (!self.cosmosClock) return;
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    [workspace removeObserver:self forKeyPath:@"runningApplications" context:RunningApplicationsObservation];
    [workspace.notificationCenter removeObserver:self name:NSWorkspaceWillSleepNotification object:nil];
    [workspace.notificationCenter removeObserver:self name:NSWorkspaceDidWakeNotification object:nil];
    [self setCosmosSleeping:NO processIDs:@[]];
    self.cosmosClock = nil;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (context != RunningApplicationsObservation) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    // Process list changes arrive on the main run loop. Defer the read until
    // the notification has finished updating the workspace scan.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.cosmosClock && !self.cosmosClock.isSleeping) [self updateCosmosProcesses];
    });
}

- (void)updateCosmosProcesses {
    NSMutableArray<NSNumber *> *pids = [NSMutableArray array];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (PebbleCosmosMatchesProcess(app.bundleIdentifier, app.processIdentifier, app.isTerminated))
            [pids addObject:@(app.processIdentifier)];
    }
    if (!self.cosmosClock.isSleeping && [pids isEqualToArray:self.cosmosProcessIDs]) return;
    [self setCosmosSleeping:NO processIDs:pids];
}

- (void)setCosmosSleeping:(BOOL)sleeping processIDs:(NSArray<NSNumber *> *)pids {
    PebbleCosmosClock *clock = self.cosmosClock;
    NSTimeInterval now = CosmosUptime();
    [clock transitionAt:now running:pids.count != 0 sleeping:sleeping];
    self.cosmosProcessIDs = pids;
    [self checkpointCosmosAt:now force:YES];
    if (self.cosmosRuntimeLabel.window.isVisible) [self refreshCosmosLabels];
    if (clock.isActive) {
        if (!self.cosmosTimer) {
            self.cosmosTimer = [NSTimer timerWithTimeInterval:PebbleCosmosSampleInterval target:self
                selector:@selector(sampleCosmosTimers:) userInfo:nil repeats:YES];
            self.cosmosTimer.tolerance = .25;
            [NSRunLoop.mainRunLoop addTimer:self.cosmosTimer forMode:NSRunLoopCommonModes];
        }
        [self sampleCosmosTimers:nil];
    } else {
        [self.cosmosTimer invalidate];
        self.cosmosTimer = nil;
    }
}

- (void)cosmosWillSleep:(NSNotification *)note {
    [self setCosmosSleeping:YES processIDs:@[]];
}

- (void)cosmosDidWake:(NSNotification *)note {
    [self updateCosmosProcesses];
}

- (void)sampleCosmosTimers:(NSTimer *)timer {
    PebbleCosmosClock *clock = self.cosmosClock;
    if (!clock.isActive) return;
    NSTimeInterval now = CosmosUptime();
    NSInteger minutes = clock.runtimeMinutes;
    [clock tickAt:now];
    [self checkpointCosmosAt:now force:NO];
    if (minutes != clock.runtimeMinutes && self.cosmosRuntimeLabel.window.isVisible) [self refreshCosmosLabels];
    if (self.cosmosSampling || !CosmosSupportsAudioOutput()) return;
    NSUInteger generation = clock.generation;
    // CoreAudio queries can block. Only move immutable PID snapshots off the
    // main thread, and discard their result after any process-list change.
    self.cosmosSampling = YES;
    NSArray<NSNumber *> *pids = self.cosmosProcessIDs;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL playing = PebbleCosmosHasOutput(pids, ^BOOL(pid_t pid) { return CosmosPIDHasOutput(pid); });
        NSTimeInterval now = CosmosUptime();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cosmosSampling = NO;
            if (self.cosmosClock != clock) return;
            if (generation != clock.generation) {
                [self sampleCosmosTimers:nil];
                return;
            }
            NSInteger hundredths = clock.playbackHundredths;
            [clock sampleAudioAt:now playing:playing generation:generation];
            if (hundredths != clock.playbackHundredths && self.cosmosRuntimeLabel.window.isVisible) [self refreshCosmosLabels];
        });
    });
}

- (void)checkpointCosmosAt:(NSTimeInterval)now force:(BOOL)force {
    [self.cosmosClock checkpointAt:now force:force saveRunning:^(NSTimeInterval seconds) {
        [NSUserDefaults.standardUserDefaults setDouble:seconds forKey:CosmosRunningSeconds];
    } savePlaying:^(NSTimeInterval seconds) {
        [NSUserDefaults.standardUserDefaults setDouble:seconds forKey:CosmosPlayingSeconds];
    }];
}

static void SetCosmosStat(NSTextField *label, NSString *text, NSString *prefix) {
    if ([label.stringValue isEqualToString:text]) return;
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName:NSColor.secondaryLabelColor
    }];
    if (prefix.length && [text hasPrefix:prefix]) {
        [line addAttributes:@{
            NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:15 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName:NSColor.labelColor
        } range:NSMakeRange(prefix.length,text.length-prefix.length)];
    }
    label.attributedStringValue = line;
}

- (void)refreshCosmosLabels {
    if (!self.cosmosRuntimeLabel) return;
    PebbleCosmosClock *clock = self.cosmosClock ?: LoadCosmosClock();
    NSInteger minutes = clock.runtimeMinutes;
    NSString *runtime = [NSString stringWithFormat:@"石头在宇宙中漂浮了 %ld 小时 %ld 分钟",
        (long)(minutes/60), (long)(minutes%60)];
    SetCosmosStat(self.cosmosRuntimeLabel, runtime, @"石头在宇宙中漂浮了 ");
    if (CosmosSupportsAudioOutput()) {
        NSString *playback = [NSString localizedStringWithFormat:@"石头陪你在电波间漫游 %.2f 小时",
            clock.playbackHundredths / 100.0];
        SetCosmosStat(self.cosmosPlaybackLabel, playback, @"石头陪你在电波间漫游 ");
    } else {
        SetCosmosStat(self.cosmosPlaybackLabel, @"播放时长需要 macOS 14.2 或更新版本", nil);
    }
}
@end
