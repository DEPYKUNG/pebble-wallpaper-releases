#import <AppKit/AppKit.h>

typedef struct { NSPoint position; NSPoint velocity; BOOL resting; } PebblePetBody;
FOUNDATION_EXPORT NSRect PebblePetConstrainFrame(NSRect frame, NSRect visible);
FOUNDATION_EXPORT NSPoint PebblePetThrowVelocity(NSPoint gesture, NSSize size);
FOUNDATION_EXPORT PebblePetBody PebblePetAdvance(PebblePetBody body, NSRect visible, NSSize size, double elapsed);
FOUNDATION_EXPORT NSDictionary *PebblePetPlacement(NSRect frame, NSScreen *screen);
FOUNDATION_EXPORT NSRect PebblePetRestoreFrame(id placement, NSArray<NSScreen *> *screens, NSSize size);

typedef struct {
    PebblePetBody body;
    double waterline;
    double hop;
    NSUInteger bounces,limit;
    BOOL active,sliding;
    NSPoint impactPosition;
} PebblePetSkip;
FOUNDATION_EXPORT BOOL PebblePetShouldSkip(NSPoint velocity);
FOUNDATION_EXPORT PebblePetSkip PebblePetBeginSkip(PebblePetBody body, NSRect visible, NSSize size, NSUInteger limit);
FOUNDATION_EXPORT PebblePetSkip PebblePetAdvanceSkip(PebblePetSkip skip, NSRect visible, NSSize size, double elapsed);
FOUNDATION_EXPORT NSRect PebblePetBubbleFrame(NSRect anchor, NSRect visible, NSSize size);

// Distances are fractions of the cropped sprite's longest side, angles in degrees.
enum { PetRollLimit=20, PetStepsPerDegree=2, PetSampleLimit=PetRollLimit*PetStepsPerDegree };
typedef struct { double lift, foot, left, right, top, patchCenter, patchWidth, pivotX, pivotY, baseline; } PetSupport;
typedef struct {
    PetSupport samples[2*PetSampleLimit+1];
    double rest, radius;
} PetShape;
typedef struct { double angle, speed; } PetRoll;
typedef struct { double spread, opacity; } PetProjection;
FOUNDATION_EXPORT void PetMeasureShape(PetShape *shape, const uint8_t *alpha, int width, int height);
FOUNDATION_EXPORT PetSupport PetSupportAt(const PetShape *shape, double angle);
FOUNDATION_EXPORT PetRoll PetRollStep(PetRoll roll, const PetShape *shape, double diameter,
    PebblePetBody before, PebblePetBody *after, NSRect visible, double dt);
FOUNDATION_EXPORT PetProjection PetShadowAt(double lift, double width);
