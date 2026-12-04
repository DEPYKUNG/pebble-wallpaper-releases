#import <Foundation/Foundation.h>

FOUNDATION_EXPORT const NSTimeInterval PebbleCosmosSampleInterval;

BOOL PebbleCosmosMatchesProcess(NSString *bundleIdentifier, pid_t pid, BOOL terminated);
BOOL PebbleCosmosHasOutput(NSArray<NSNumber *> *processIDs, BOOL (^outputForPID)(pid_t));

@interface PebbleCosmosClock : NSObject
@property (readonly) NSTimeInterval runningSeconds, playingSeconds;
@property (readonly) NSInteger runtimeMinutes, playbackHundredths;
@property (readonly) NSUInteger generation;
@property (readonly, getter=isActive) BOOL active;
@property (readonly, getter=isSleeping) BOOL sleeping;
- (instancetype)initWithRunningSeconds:(NSTimeInterval)running playingSeconds:(NSTimeInterval)playing;
- (void)transitionAt:(NSTimeInterval)now running:(BOOL)running sleeping:(BOOL)sleeping;
- (void)tickAt:(NSTimeInterval)now;
- (void)sampleAudioAt:(NSTimeInterval)now playing:(BOOL)playing generation:(NSUInteger)generation;
- (void)checkpointAt:(NSTimeInterval)now force:(BOOL)force
     saveRunning:(void (^)(NSTimeInterval))saveRunning savePlaying:(void (^)(NSTimeInterval))savePlaying;
@end
