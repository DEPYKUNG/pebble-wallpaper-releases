#import "PebbleAppInternal.h"
#import <CoreAudio/CoreAudio.h>

static NSString *const CosmosBundleID = @"app.podcast.cosmos";
static NSString *const CosmosRunningSeconds = @"CosmosRunningSeconds";
static NSString *const CosmosPlayingSeconds = @"CosmosPlayingSeconds";
static const NSTimeInterval SampleInterval = 2;

static BOOL CosmosHasAudioOutput(NSArray<NSRunningApplication *> *apps) {
    if (@available(macOS 14.2, *)) {
        for (NSRunningApplication *app in apps) {
            pid_t pid = app.processIdentifier;
            AudioObjectID process = kAudioObjectUnknown;
            UInt32 size = sizeof(process);
            AudioObjectPropertyAddress translate = {
                kAudioHardwarePropertyTranslatePIDToProcessObject,
                kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
            };
            if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &translate, sizeof(pid), &pid,
                                           &size, &process) != noErr || process == kAudioObjectUnknown) continue;
            AudioObjectPropertyAddress output = {
                kAudioProcessPropertyIsRunningOutput,
                kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
            };
            UInt32 playing = 0;
            size = sizeof(playing);
            if (AudioObjectGetPropertyData(process, &output, 0, NULL, &size, &playing) == noErr && playing)
                return YES;
        }
    }
    return NO;
}

@implementation PebbleApp (CosmosTimers)
- (void)startCosmosTimers {
    NSNotificationCenter *events = NSWorkspace.sharedWorkspace.notificationCenter;
    [events addObserver:self selector:@selector(cosmosWillSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [events addObserver:self selector:@selector(cosmosDidWake:) name:NSWorkspaceDidWakeNotification object:nil];
    [self sampleCosmosTimers:nil];
    self.cosmosTimer = [NSTimer timerWithTimeInterval:SampleInterval target:self
        selector:@selector(sampleCosmosTimers:) userInfo:nil repeats:YES];
    self.cosmosTimer.tolerance = .25;
    [NSRunLoop.mainRunLoop addTimer:self.cosmosTimer forMode:NSRunLoopCommonModes];
}

- (void)cosmosWillSleep:(NSNotification *)note {
    self.cosmosSleeping = YES;
    self.cosmosSampleGeneration++;
    self.cosmosLastSample = 0;
}

- (void)cosmosDidWake:(NSNotification *)note {
    self.cosmosSleeping = NO;
    [self sampleCosmosTimers:nil];
}

- (void)sampleCosmosTimers:(NSTimer *)timer {
    if (self.cosmosSleeping || self.cosmosSampling) return;
    self.cosmosSampling = YES;
    NSUInteger generation = self.cosmosSampleGeneration;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:CosmosBundleID];
        BOOL running = apps.count > 0;
        BOOL playing = running && CosmosHasAudioOutput(apps);
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.cosmosSampling = NO;
            if (self.cosmosSleeping || generation != self.cosmosSampleGeneration) return;
            [self recordCosmosSampleAt:now running:running playing:playing];
        });
    });
}

- (void)recordCosmosSampleAt:(NSTimeInterval)now running:(BOOL)running playing:(BOOL)playing {
    NSTimeInterval elapsed = now - self.cosmosLastSample;
    if (self.cosmosLastSample > 0 && elapsed > 0 && elapsed <= 2*SampleInterval) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        if (running && self.cosmosWasRunning)
            [defaults setDouble:[defaults doubleForKey:CosmosRunningSeconds]+elapsed forKey:CosmosRunningSeconds];
        if (playing && self.cosmosWasPlaying)
            [defaults setDouble:[defaults doubleForKey:CosmosPlayingSeconds]+elapsed forKey:CosmosPlayingSeconds];
    }
    self.cosmosWasRunning = running;
    self.cosmosWasPlaying = playing;
    self.cosmosLastSample = now;
    [self refreshCosmosLabels];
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
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSInteger minutes = (NSInteger)([defaults doubleForKey:CosmosRunningSeconds]/60);
    NSString *runtime = [NSString stringWithFormat:@"石头在宇宙中漂浮了 %ld 小时 %ld 分钟",
        (long)(minutes/60), (long)(minutes%60)];
    SetCosmosStat(self.cosmosRuntimeLabel, runtime, @"石头在宇宙中漂浮了 ");
    if (@available(macOS 14.2, *)) {
        NSString *playback = [NSString localizedStringWithFormat:@"石头陪你在电波间漫游 %.2f 小时",
            [defaults doubleForKey:CosmosPlayingSeconds]/3600];
        SetCosmosStat(self.cosmosPlaybackLabel, playback, @"石头陪你在电波间漫游 ");
    } else {
        SetCosmosStat(self.cosmosPlaybackLabel, @"播放时长需要 macOS 14.2 或更新版本", nil);
    }
}
@end
