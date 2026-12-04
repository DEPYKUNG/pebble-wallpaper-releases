#import "PebbleAppCosmosClock.h"
#include <math.h>

const NSTimeInterval PebbleCosmosSampleInterval = 2;
static const NSTimeInterval CheckpointInterval = 60;
static NSString *const CosmosBundleID = @"app.podcast.cosmos";

BOOL PebbleCosmosMatchesProcess(NSString *bundleIdentifier, pid_t pid, BOOL terminated) {
    return !terminated && pid > 0 && [bundleIdentifier isEqualToString:CosmosBundleID];
}

BOOL PebbleCosmosHasOutput(NSArray<NSNumber *> *processIDs, BOOL (^outputForPID)(pid_t)) {
    for (NSNumber *pid in processIDs) {
        if (outputForPID(pid.intValue)) return YES;
    }
    return NO;
}

@implementation PebbleCosmosClock {
    NSTimeInterval _lastTick, _lastAudioSample, _lastCheckpoint, _savedRunning, _savedPlaying;
    BOOL _wasPlaying;
}

- (instancetype)initWithRunningSeconds:(NSTimeInterval)running playingSeconds:(NSTimeInterval)playing {
    self = [super init];
    if (self) {
        _runningSeconds = _savedRunning = running;
        _playingSeconds = _savedPlaying = playing;
    }
    return self;
}

- (NSInteger)runtimeMinutes {
    return (NSInteger)(_runningSeconds / 60);
}

- (NSInteger)playbackHundredths {
    return (NSInteger)llround(_playingSeconds / 36);
}

- (void)tickAt:(NSTimeInterval)now {
    NSTimeInterval elapsed = now - _lastTick;
    if (!_active || elapsed < 0) return;
    if (elapsed <= 2 * PebbleCosmosSampleInterval) _runningSeconds += elapsed;
    _lastTick = now;
}

- (void)transitionAt:(NSTimeInterval)now running:(BOOL)running sleeping:(BOOL)sleeping {
    [self tickAt:now];
    _generation++;
    _sleeping = sleeping;
    _active = running && !sleeping;
    _lastTick = _lastAudioSample = now;
    _wasPlaying = NO;
}

- (void)sampleAudioAt:(NSTimeInterval)now playing:(BOOL)playing generation:(NSUInteger)generation {
    NSTimeInterval elapsed = now - _lastAudioSample;
    if (!_active || generation != _generation || elapsed < 0) return;
    if (elapsed <= 2 * PebbleCosmosSampleInterval && _wasPlaying && playing) _playingSeconds += elapsed;
    _wasPlaying = playing;
    _lastAudioSample = now;
}

- (void)checkpointAt:(NSTimeInterval)now force:(BOOL)force
     saveRunning:(void (^)(NSTimeInterval))saveRunning savePlaying:(void (^)(NSTimeInterval))savePlaying {
    if (!force && now - _lastCheckpoint < CheckpointInterval) return;
    _lastCheckpoint = now;
    if (_runningSeconds != _savedRunning) {
        saveRunning(_runningSeconds);
        _savedRunning = _runningSeconds;
    }
    if (_playingSeconds != _savedPlaying) {
        savePlaying(_playingSeconds);
        _savedPlaying = _playingSeconds;
    }
}
@end
