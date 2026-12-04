"""Benchmark water contact using a packaged pet-frame-verification.png on macOS."""

import argparse
from hashlib import sha256
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


WORK = Path(__file__).resolve().parent
BASELINE = "267a424^"


def definition(source, name):
    """Extract a top-level function or method with an unindented closing brace."""
    match = re.search(rf"^(?:static [^\n]+?[ *]|- \(NSPoint\)){name}\b", source, re.M)
    if not match:
        raise ValueError(f"Missing {name} in PebblePet.m")
    end = source.index("\n}", match.start()) + 2
    return source[match.start():end]


def objective_c(baseline, current):
    helpers = ("PebbleStoneDrawRect", "PebbleImageBytes", "PebbleAlphaSpotCheck", "PebbleAlphaBytesAgree",
               "PebbleAttachAlphaPlane", "PebbleContactRows", "PebbleOpaqueBounds")
    old_helpers = "\n".join(definition(baseline, name).replace(name, f"Legacy{name}", 1)
                            for name in ("PebbleStoneDrawRect", "PebbleAlphaAt"))
    method = "stoneContactAtPanelOrigin"
    old_contact = definition(baseline, method).replace(method, "legacyContactAtPanelOrigin", 1)
    old_contact = old_contact.replace("PebbleStoneDrawRect", "LegacyPebbleStoneDrawRect")
    old_contact = old_contact.replace("PebbleAlphaAt", "LegacyPebbleAlphaAt")
    return "\n\n".join((
        '#import <AppKit/AppKit.h>\n#import <objc/runtime.h>\n#include <math.h>\n'
        '#include <stdio.h>\n#include <stdlib.h>\n#include <time.h>\n'
        '#include "PebbleAlphaMask.h"\nstatic char PebbleAlphaPlaneKey;',
        *(definition(current, name) for name in helpers),
        old_helpers,
        '''@interface ContactProbe : NSObject
@property NSRect artRect;
@property CGFloat angle, stretch;
@property (strong) NSBitmapImageRep *bitmap;
@property (strong) NSData *contactRows;
- (NSPoint)legacyContactAtPanelOrigin:(NSPoint)origin;
- (NSPoint)stoneContactAtPanelOrigin:(NSPoint)origin;
@end
@implementation ContactProbe''',
        old_contact,
        definition(current, method),
        "@end",
        DRIVER,
    ))


DRIVER = r'''
enum { PoseCount = 74, TrialCount = 5, Groups = 100 };
static const NSPoint Origin = {-54, 215};
static volatile double sink;

static void SetPose(ContactProbe *probe, int index) {
    probe.angle = (index / 2) - 18;
    probe.stretch = index % 2 ? .975 : 1;
}

static double Measure(ContactProbe *probe, NSData *plane, int contacts, BOOL cached, BOOL rebuild) {
    double checksum = 0;
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    for (int group = 0; group < Groups; group++) {
        @autoreleasepool {
            if (rebuild) probe.contactRows = PebbleContactRows(probe.bitmap, plane);
            for (int i = 0; i < contacts; i++) {
                SetPose(probe, (group * contacts + i) % PoseCount);
                NSPoint point = cached ? [probe stoneContactAtPanelOrigin:Origin]
                                       : [probe legacyContactAtPanelOrigin:Origin];
                checksum += point.x + point.y;
            }
        }
    }
    sink = checksum;
    return (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / (1000.0 * Groups);
}

static int CompareTimes(const void *a, const void *b) {
    double lhs = *(const double *)a, rhs = *(const double *)b;
    return (lhs > rhs) - (lhs < rhs);
}

static void Compare(ContactProbe *probe, NSData *plane, int contacts, BOOL rebuild) {
    double before[TrialCount], after[TrialCount];
    for (int trial = 0; trial < TrialCount; trial++) {
        if (trial % 2) after[trial] = Measure(probe, plane, contacts, YES, rebuild);
        before[trial] = Measure(probe, plane, contacts, NO, NO);
        if (!(trial % 2)) after[trial] = Measure(probe, plane, contacts, YES, rebuild);
    }
    qsort(before, TrialCount, sizeof(double), CompareTimes);
    qsort(after, TrialCount, sizeof(double), CompareTimes);
    double oldTime = before[TrialCount / 2], newTime = after[TrialCount / 2];
    printf("%s, %d contact%s: %.3f us -> %.3f us (%.1fx)\n",
           rebuild ? "Rebuild contact cache" : "Warm lookup", contacts, contacts == 1 ? "" : "s",
           oldTime, newTime, oldTime / newTime);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSData *image = [NSData dataWithContentsOfFile:@(argv[1])];
        NSBitmapImageRep *sprite = image ? [NSBitmapImageRep imageRepWithData:image] : nil;
        NSInteger minX, minY, maxX, maxY;
        if (!sprite.hasAlpha || !PebbleOpaqueBounds(sprite, &minX, &minY, &maxX, &maxY)) {
            fprintf(stderr, "Expected a non-empty transparent stone sprite\n");
            return 2;
        }
        CGImageRef crop = CGImageCreateWithImageInRect(sprite.CGImage,
            CGRectMake(minX, minY, maxX - minX + 1, maxY - minY + 1));
        if (!crop) return 2;
        ContactProbe *probe = [ContactProbe new];
        probe.bitmap = [[NSBitmapImageRep alloc] initWithCGImage:crop];
        CGImageRelease(crop);
        if (!probe.bitmap) return 2;
        NSData *plane = PebbleAttachAlphaPlane(probe.bitmap);
        probe.contactRows = PebbleContactRows(probe.bitmap, plane);
        CGFloat width = probe.bitmap.pixelsWide, height = probe.bitmap.pixelsHigh;
        CGFloat fit = MIN(156 / width, 156 / height);
        probe.artRect = NSMakeRect(102 - width * fit / 2, 26, width * fit, height * fit);

        for (int i = 0; i < PoseCount; i++) {
            SetPose(probe, i);
            NSPoint before = [probe legacyContactAtPanelOrigin:Origin];
            NSPoint after = [probe stoneContactAtPanelOrigin:Origin];
            if (!NSEqualPoints(before, after)) {
                fprintf(stderr, "Contact mismatch at angle %.1f, stretch %.3f\n", probe.angle, probe.stretch);
                return 1;
            }
        }
        printf("Identical contact points for %d poses, sprite %ld x %ld, crop %.0f x %.0f, %s\n",
               PoseCount, (long)sprite.pixelsWide, (long)sprite.pixelsHigh, width, height,
               plane ? "byte alpha plane" : "AppKit alpha fallback");
        printf("Median of %d runs of %d groups, excluding shared PNG decode, crop and alpha-plane setup\n",
               TrialCount, Groups);
        Compare(probe, plane, 1, NO);
        for (int contacts = 3; contacts <= 7; contacts += 2) Compare(probe, plane, contacts, YES);
    }
    return 0;
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sprite", type=Path, help="Transparent PNG emitted by the packaging self-check")
    parser.add_argument("--baseline", default=BASELINE, help="Commit before contact caching")
    args = parser.parse_args()
    sprite = args.sprite.resolve()
    root = WORK.parent
    commit = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", f"{args.baseline}^{{commit}}"], cwd=root, text=True
    ).strip()
    baseline = subprocess.check_output(["git", "show", f"{commit}:work/PebblePet.m"], cwd=root, text=True)
    current = (WORK / "PebblePet.m").read_text()

    with TemporaryDirectory(prefix="pebble-contact-") as temporary:
        directory = Path(temporary)
        source = directory / "benchmark.m"
        binary = directory / "benchmark"
        source.write_text(objective_c(baseline, current))
        subprocess.run([
            "clang", "-Os", "-fobjc-arc", "-framework", "AppKit", "-I", str(WORK),
            str(WORK / "PebbleAlphaMask.c"), str(source), "-o", str(binary),
        ], check=True)
        print(f"Baseline {commit[:12]} vs current PebblePet.m, clang -Os", flush=True)
        print(f"Sprite SHA256 {sha256(sprite.read_bytes()).hexdigest()}", flush=True)
        subprocess.run([str(binary), str(sprite)], check=True)


if __name__ == "__main__":
    main()
