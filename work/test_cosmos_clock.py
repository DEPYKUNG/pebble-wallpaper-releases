"""Exercise native Cosmos elapsed time, PID scoping and checkpoint frequency."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

work = Path(__file__).resolve().parent
source = r'''
#import "PebbleAppCosmosClock.h"

#define CHECK(x) do { if (!(x)) { NSLog(@"Cosmos clock failed at line %d: %s", __LINE__, #x); return 1; } } while (0)

static void Sample(PebbleCosmosClock *clock, NSTimeInterval now, BOOL output) {
    [clock tickAt:now];
    [clock sampleAudioAt:now playing:output generation:clock.generation];
}

int main(void) { @autoreleasepool {
    PebbleCosmosClock *clock = [[PebbleCosmosClock alloc] initWithRunningSeconds:120 playingSeconds:36];
    CHECK(clock.runtimeMinutes == 2 && clock.playbackHundredths == 1);
    CHECK(!clock.isActive);
    [clock transitionAt:100 running:YES sleeping:NO];
    NSUInteger firstGeneration = clock.generation;

    // An unrelated process is playing, but only the nonterminated Cosmos PID
    // is eligible to reach the CoreAudio output adapter.
    NSString *cosmos = @"app.podcast.cosmos";
    CHECK(PebbleCosmosMatchesProcess(cosmos, 17, NO));
    CHECK(!PebbleCosmosMatchesProcess(@"com.apple.Music", 18, NO));
    CHECK(!PebbleCosmosMatchesProcess(cosmos, 19, YES));
    CHECK(!PebbleCosmosMatchesProcess(cosmos, -1, NO));
    __block NSMutableArray<NSNumber *> *queried = [NSMutableArray array];
    BOOL otherAppPlaying = PebbleCosmosHasOutput(@[@17], ^BOOL(pid_t pid) {
        [queried addObject:@(pid)];
        return pid == 18;
    });
    CHECK(!otherAppPlaying && [queried isEqualToArray:@[@17]]);
    Sample(clock, 102, otherAppPlaying);
    CHECK(clock.runningSeconds == 122 && clock.playingSeconds == 36);

    // The output adapter reports that Cosmos itself is playing. Focus and
    // activation are absent from the inputs, so background output counts.
    BOOL cosmosPlaying = PebbleCosmosHasOutput(@[@17], ^BOOL(pid_t pid) { return pid == 17; });
    CHECK(cosmosPlaying);
    Sample(clock, 104, cosmosPlaying);
    Sample(clock, 106, cosmosPlaying);
    CHECK(clock.runningSeconds == 126 && clock.playingSeconds == 38);
    Sample(clock, 108, NO);
    Sample(clock, 110, NO);
    CHECK(clock.runningSeconds == 130 && clock.playingSeconds == 38);

    [clock transitionAt:111 running:YES sleeping:YES];
    CHECK(clock.isSleeping && !clock.isActive && clock.runningSeconds == 131);
    [clock sampleAudioAt:112 playing:YES generation:firstGeneration];
    [clock transitionAt:200 running:YES sleeping:NO];
    [clock sampleAudioAt:201 playing:YES generation:firstGeneration];
    CHECK(!clock.isSleeping && clock.isActive);
    CHECK(clock.runningSeconds == 131 && clock.playingSeconds == 38);
    Sample(clock, 202, YES);
    Sample(clock, 204, YES);
    CHECK(clock.runningSeconds == 135 && clock.playingSeconds == 40);
    Sample(clock, 210, YES); // A gap in both timers is discarded.
    Sample(clock, 211, YES);
    Sample(clock, 209, NO); // Old samples cannot move the baseline back.
    Sample(clock, 212, YES);
    CHECK(clock.runningSeconds == 137 && clock.playingSeconds == 42);
    [clock transitionAt:213 running:NO sleeping:NO];
    Sample(clock, 214, YES);
    CHECK(!clock.isActive && clock.runningSeconds == 138 && clock.playingSeconds == 42);

    // Ten active minutes at the two-second production cadence. The former
    // implementation wrote both changed preferences on every accepted tick.
    PebbleCosmosClock *steady = [[PebbleCosmosClock alloc] initWithRunningSeconds:0 playingSeconds:0];
    __block NSUInteger runWrites = 0, playWrites = 0;
    void (^writeRun)(NSTimeInterval) = ^(NSTimeInterval value) { runWrites++; };
    void (^writePlay)(NSTimeInterval) = ^(NSTimeInterval value) { playWrites++; };
    [steady transitionAt:0 running:YES sleeping:NO];
    [steady checkpointAt:0 force:YES saveRunning:writeRun savePlaying:writePlay];
    Sample(steady, 0, YES);
    for (NSInteger elapsed = 2; elapsed <= 600; elapsed += 2) {
        Sample(steady, elapsed, YES);
        [steady checkpointAt:elapsed force:NO saveRunning:writeRun savePlaying:writePlay];
    }
    CHECK(runWrites == 10 && playWrites == 10);
    CHECK(steady.runningSeconds == 600 && steady.playingSeconds == 600);
    NSUInteger checkpointWrites = runWrites + playWrites;
    [steady tickAt:602];
    [steady tickAt:604];
    [steady tickAt:606];
    [steady sampleAudioAt:606 playing:YES generation:steady.generation]; // CoreAudio blocked for six seconds.
    CHECK(steady.runningSeconds == 606 && steady.playingSeconds == 600);
    Sample(steady, 608, YES);
    [steady transitionAt:609 running:NO sleeping:NO];
    [steady checkpointAt:609 force:YES saveRunning:writeRun savePlaying:writePlay];
    CHECK(runWrites == 11 && playWrites == 11);
    [steady checkpointAt:1000 force:YES saveRunning:writeRun savePlaying:writePlay];
    CHECK(runWrites == 11 && playWrites == 11);
    NSLog(@"Cosmos regression passed; ten active minutes: legacy 600 writes vs %lu checkpoint writes.",
          (unsigned long)checkpointWrites);
    return 0;
} }
'''

with TemporaryDirectory(prefix="pebble-cosmos-tests-") as scratch:
    source_file = Path(scratch) / "test.m"
    binary = Path(scratch) / "test"
    source_file.write_text(source)
    subprocess.run([
        "clang", "-fobjc-arc", "-fblocks", "-framework", "Foundation", "-I", str(work),
        str(work / "PebbleAppCosmosClock.m"), str(source_file), "-o", str(binary),
    ], check=True)
    subprocess.run([str(binary)], check=True)
