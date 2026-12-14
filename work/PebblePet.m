#import "PebblePet.h"
#import "PebblePetPhysics.h"
#import "PebbleAlphaMask.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>

static NSString *const PetPlacementKey=@"DesktopPetPlacement";
static NSString *const PetCampKey=@"DesktopPetCamp";
static NSString *const PetHomeKey=@"DesktopPetHome";
static const CGFloat PetSizes[]={112,156,204};
static NSRect PebbleStoneDrawRect(NSRect art) {
    const CGFloat scale=.85;
    return NSMakeRect(NSMidX(art)-NSWidth(art)*scale/2,NSMinY(art),
                      NSWidth(art)*scale,NSHeight(art)*scale);
}

static char PebbleAlphaPlaneKey;

// colorAtX:y: builds an NSColor per pixel. Read the same 8-bit buffer it uses.
// A layout we do not recognize returns NO and the caller keeps the old loop.
static BOOL PebbleImageBytes(NSBitmapImageRep *bitmap, const uint8_t **bytes, int *width, int *height,
    int *bytesPerRow, int *stride, int *alphaOffset) {
    if (!bitmap.hasAlpha || bitmap.isPlanar || bitmap.bitsPerSample != 8) return NO;
    const uint8_t *data = bitmap.bitmapData;
    NSInteger w = bitmap.pixelsWide, h = bitmap.pixelsHigh, spp = bitmap.samplesPerPixel, row = bitmap.bytesPerRow;
    if (!data || w < 1 || h < 1 || w > 4096 || h > 4096 || spp < 2 || spp > 4 || row < w * spp) return NO;
    NSBitmapFormat format = bitmap.bitmapFormat;
    NSBitmapFormat exotic = NSBitmapFormatFloatingPointSamples | NSBitmapFormatSixteenBitLittleEndian
        | NSBitmapFormatSixteenBitBigEndian;
    if (format & exotic) return NO;
    if ((format & NSBitmapFormatThirtyTwoBitLittleEndian) && (format & NSBitmapFormatThirtyTwoBitBigEndian)) return NO;
    int offset = pebble_alpha_byte_offset((int)spp, (format & NSBitmapFormatAlphaFirst) != 0,
        (format & NSBitmapFormatThirtyTwoBitLittleEndian) != 0);
    if (offset < 0) return NO;
    *bytes = data;
    *width = (int)w;
    *height = (int)h;
    *bytesPerRow = (int)row;
    *stride = (int)spp;
    *alphaOffset = offset;
    return YES;
}

static BOOL PebbleAlphaSpotCheck(NSBitmapImageRep *bitmap, const uint8_t *bytes, int bpr, int pixelStride,
    int offset, int x, int y) {
    if (x < 0 || y < 0 || x >= bitmap.pixelsWide || y >= bitmap.pixelsHigh) return YES;
    double raw = bytes[(size_t)y * (size_t)bpr + (size_t)x * (size_t)pixelStride + (size_t)offset] / 255.0;
    return fabs(raw - [bitmap colorAtX:x y:y].alphaComponent) <= 0.51 / 255.0;
}

// A handful of colorAtX reads confirm the byte we treated as alpha really is alpha.
// Disagreement falls back to the old per-pixel path instead of cropping the wrong channel.
static BOOL PebbleAlphaBytesAgree(NSBitmapImageRep *bitmap, const uint8_t *bytes, int width, int height,
    int bpr, int pixelStride, int offset, int minX, int minY, int maxX, int maxY) {
    const int xs[] = {0, width / 2, width - 1, minX, maxX};
    const int ys[] = {0, height / 2, height - 1, minY, maxY};
    for (int i = 0; i < 5; i++) {
        if (!PebbleAlphaSpotCheck(bitmap, bytes, bpr, pixelStride, offset, xs[i], ys[i])) return NO;
    }
    if (minX > 0 && !PebbleAlphaSpotCheck(bitmap, bytes, bpr, pixelStride, offset, minX - 1, minY)) return NO;
    return YES;
}

static double PebbleAlphaAt(NSBitmapImageRep *bitmap, NSInteger x, NSInteger y) {
    NSData *plane = objc_getAssociatedObject(bitmap, &PebbleAlphaPlaneKey);
    NSInteger width = bitmap.pixelsWide;
    if (plane && x >= 0 && y >= 0 && x < width && y < bitmap.pixelsHigh &&
        (NSInteger)plane.length == width * bitmap.pixelsHigh)
        return ((const uint8_t *)plane.bytes)[y * width + x] / 255.0;
    return [bitmap colorAtX:x y:y].alphaComponent;
}

static NSData *PebbleAttachAlphaPlane(NSBitmapImageRep *bitmap) {
    const uint8_t *bytes = NULL;
    int width, height, bpr, stride, offset;
    if (!PebbleImageBytes(bitmap, &bytes, &width, &height, &bpr, &stride, &offset)) return nil;
    int minX, minY, maxX, maxY;
    PebbleAlphaBounds(bytes, width, height, bpr, stride, offset, 0.08, &minX, &minY, &maxX, &maxY);
    if (maxX < minX || !PebbleAlphaBytesAgree(bitmap, bytes, width, height, bpr, stride, offset, minX, minY, maxX, maxY)) return nil;
    NSMutableData *plane = [NSMutableData dataWithLength:(NSUInteger)width * (NSUInteger)height];
    PebbleAlphaPlane(bytes, width, height, bpr, stride, offset, plane.mutableBytes);
    objc_setAssociatedObject(bitmap, &PebbleAlphaPlaneKey, plane, OBJC_ASSOCIATION_RETAIN);
    return plane;
}

static NSData *PebbleContactRows(NSBitmapImageRep *bitmap, NSData *plane) {
    int width = (int)bitmap.pixelsWide, height = (int)bitmap.pixelsHigh;
    NSMutableData *data = [NSMutableData dataWithLength:((width + 1) / 2) * sizeof(int)];
    int *rows = data.mutableBytes;
    if (plane) {
        PebbleAlphaContactRows(plane.bytes, width, height, rows);
    } else {
        for (int x = 0; x < width; x += 2) {
            int y = height - 1;
            while (y >= 0 && [bitmap colorAtX:x y:y].alphaComponent < .5) y--;
            rows[x / 2] = y;
        }
    }
    return data;
}

static NSRange PebbleHeadphoneSpan(NSBitmapImageRep *bitmap, CGFloat fraction) {
    NSInteger row = (NSInteger)(bitmap.pixelsHigh * fraction), first = -1, last = -1;
    for (NSInteger column = 0; column < bitmap.pixelsWide; column++) {
        if (PebbleAlphaAt(bitmap, column, row) < .5) continue;
        if (first < 0) first = column;
        last = column;
    }
    return last > first ? NSMakeRange(first, last - first) : NSMakeRange(0, 0);
}

// Fit the cushions to a band of the silhouette rather than one row.
static NSRange PetEarFit(NSBitmapImageRep *bitmap) {
    CGFloat left=0,right=0,total=0;
    for (int i=-2;i<=2;i++) {
        NSRange span=PebbleHeadphoneSpan(bitmap,.34+i*.055);
        if (!span.length) continue;
        CGFloat weight=3-abs(i);
        left+=span.location*weight;right+=NSMaxRange(span)*weight;total+=weight;
    }
    return total ? NSMakeRange(lround(left/total),lround((right-left)/total)) : NSMakeRange(0,0);
}

static BOOL PebbleOpaqueBounds(NSBitmapImageRep *source, NSInteger *minX, NSInteger *minY, NSInteger *maxX, NSInteger *maxY) {
    const uint8_t *bytes = NULL;
    int width, height, bpr, stride, offset;
    if (PebbleImageBytes(source, &bytes, &width, &height, &bpr, &stride, &offset)) {
        int x0, y0, x1, y1;
        PebbleAlphaBounds(bytes, width, height, bpr, stride, offset, 0.08, &x0, &y0, &x1, &y1);
        if (x1 >= x0 && PebbleAlphaBytesAgree(source, bytes, width, height, bpr, stride, offset, x0, y0, x1, y1)) {
            *minX = x0;
            *minY = y0;
            *maxX = x1;
            *maxY = y1;
            return YES;
        }
    }
    NSInteger loX = source.pixelsWide, loY = source.pixelsHigh, hiX = -1, hiY = -1;
    for (NSInteger y = 0; y < source.pixelsHigh; y++) {
        for (NSInteger x = 0; x < source.pixelsWide; x++) {
            if ([source colorAtX:x y:y].alphaComponent > .08) {
                if (x < loX) loX = x;
                if (y < loY) loY = y;
                if (x > hiX) hiX = x;
                if (y > hiY) hiY = y;
            }
        }
    }
    *minX = loX;
    *minY = loY;
    *maxX = hiX;
    *maxY = hiY;
    return hiX >= loX && hiY >= loY;
}

typedef NS_ENUM(NSInteger, PebblePetActivity) {
    PebblePetActivityNone, PebblePetActivityPodcast, PebblePetActivitySleep,
    PebblePetActivityCamp, PebblePetActivityCook, PebblePetActivityHeadphones
};
@class PebblePetView;
@interface PebblePetPanel : NSPanel @end
@implementation PebblePetPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface PebblePetController ()
@property (nonatomic, readwrite) NSPanel *panel;
@property (nonatomic, readwrite) BOOL dragging;
@property (nonatomic, readwrite) NSImage *stoneImage;
@property NSUserDefaults *defaults;
@property PebblePetView *petView;
@property NSBitmapImageRep *bitmap;
@property NSData *contactRows, *shapeData;
@property CGFloat rollSpeed, supportLift;
@property NSPanel *groundPanel;
- (void)updateGroundProjection;
@property NSRange headphoneSpan, crownSpan;
@property (copy) NSDictionary *face;
@property NSPoint gaze, cropOrigin, eyeCenter;
@property CGFloat lid, alert, headsetLag, headsetVelocity;
@property NSTimeInterval nextBlink, blinkStart, glanceUntil, nextGlance, releaseUntil;
- (NSRect)hourglassFrame;
- (CGFloat)headsetAngle;
- (CGFloat)headbandOffset;
@property NSData *stonePNGData;
@property NSTimer *timer;
@property (nonatomic) BOOL suspended,invalidated,moved,menuOpen;
@property NSPoint downMouse,downOrigin,lastMouse;
@property NSTimeInterval lastSample,lastTick,nextWander,celebrateUntil;
@property NSPoint throwVelocity;
@property PebblePetBody body;
@property PebblePetSkip skipState;
@property (nonatomic, readwrite) PebblePetEffects *effects;
@property PebblePetEffects *shortcutTip;
- (NSRect)podcastShortcutFrame;
- (BOOL)containsPodcastShortcut:(NSPoint)point;
- (void)openPodcastShortcut;
@property NSColor *stoneColor;
@property (copy) NSArray *quotes;
@property NSUInteger lastQuoteIndex;
@property BOOL skipEnding;
@property BOOL carryingTrash;
@property NSUInteger finishedSkips;
@property CGFloat skipDistance;
@property NSTimeInterval nextSpeech, lastSplash;
@property CGFloat wetness;
@property (copy) NSDate *focusDeadline;
@property NSTimeInterval focusDrawnAt;
@property BOOL takingFocusBreak;
@property NSInteger focusMinutes;
- (void)startFocusMinutes:(NSInteger)minutes rest:(BOOL)rest;
- (void)beginFocusInterval:(BOOL)rest;
- (void)startSkipping:(NSPoint)velocity;
- (void)cancelPlay;
- (NSRect)effectAnchor;
- (NSPoint)stoneContactAtPanelOrigin:(NSPoint)origin;
@property CGFloat angle,stretch;
@property PebblePetActivity activity;
@property NSTimeInterval activityStart,activityEnd;
@property BOOL automaticActivity,justWoke;
- (void)startActivity:(PebblePetActivity)activity automatic:(BOOL)automatic at:(NSTimeInterval)now;
- (void)endActivityAt:(NSTimeInterval)now;
- (void)recordPodcast:(id)sender;
- (void)takeNap:(id)sender;
- (void)tick:(NSTimer *)timer;
- (void)configureMotionTimer;
- (void)beginDrag;
- (void)continueDrag;
- (void)endDrag;
- (NSMenu *)petMenu;

@property BOOL campLampOn;
@property NSPanel *campPanel;
@property BOOL campEnabled, campLight;
- (void)refreshCamp;
- (void)saveCamp;
- (void)togglePermanentLamp;
@property CGFloat campApproach;
- (NSRect)campFrame;
- (NSRect)baseArtRect;
- (NSRect)artRect;
- (BOOL)containsCampLampAtScreenPoint:(NSPoint)point;
- (void)toggleCampLamp;
- (void)showCampBadgeIfNew;
@end
@interface PebblePetView : NSView
@property (weak) PebblePetController *owner;
@property BOOL shortcutPressed;
@end
static void PetRadialLight(NSPoint center, CGFloat rx, CGFloat ry, NSColor *color);

// Light direction and fine matte grain match the rendered stone.
static NSImage *PebblePodcastMicrophone(void) {
    static NSImage *image;
    if (image) return image;
    image=[NSImage imageWithSize:NSMakeSize(38,53) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSColor *(^silver)(CGFloat)=^NSColor *(CGFloat light){
            return [NSColor colorWithSRGBRed:light*.96 green:light*.99 blue:light alpha:1];
        };
        void (^shade)(NSBezierPath *,CGFloat,CGFloat,CGFloat)=^(NSBezierPath *path,CGFloat start,CGFloat end,CGFloat angle){
            [[[NSGradient alloc] initWithStartingColor:silver(start) endingColor:silver(end)] drawInBezierPath:path angle:angle];
        };
        PetRadialLight(NSMakePoint(20,4),18,4,[NSColor colorWithWhite:.04 alpha:.38]);
        shade([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(4,3,29,9)],.42,.79,90);
        shade([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(4,5,29,8)],.61,.89,90);
        shade([NSBezierPath bezierPathWithRoundedRect:NSMakeRect(16,8,5,21) xRadius:2 yRadius:2],.87,.41,0);
        NSBezierPath *yoke=[NSBezierPath bezierPath];
        [yoke moveToPoint:NSMakePoint(7,34)];
        [yoke curveToPoint:NSMakePoint(30,34) controlPoint1:NSMakePoint(5,15) controlPoint2:NSMakePoint(32,15)];
        yoke.lineWidth=2.6;
        yoke.lineCapStyle=NSLineCapStyleRound;
        [silver(.56) setStroke];
        [yoke stroke];
        NSBezierPath *head=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(9,24,19,27) xRadius:8 yRadius:8];
        shade(head,.95,.46,-24);
        [NSGraphicsContext saveGraphicsState];
        [head addClip];
        uint32_t grain=713;
        for (NSUInteger i=0;i<460;i++) {
            grain=1664525u*grain+1013904223u;
            CGFloat x=9+19*(grain>>16)/65535.0;
            grain=1664525u*grain+1013904223u;
            CGFloat y=24+27*(grain>>16)/65535.0;
            [[NSColor colorWithWhite:(i%3==0?1:.18) alpha:.25] setFill];
            NSRectFillUsingOperation(NSMakeRect(x,y,.40,.55),NSCompositingOperationSourceOver);
        }
        for (NSInteger row=0;row<8;row++) {
            NSBezierPath *mesh=[NSBezierPath bezierPath];
            CGFloat y=29+row*2.2;
            [mesh moveToPoint:NSMakePoint(10,y)];
            [mesh curveToPoint:NSMakePoint(27,y+.8) controlPoint1:NSMakePoint(15,y-1.0) controlPoint2:NSMakePoint(24,y-.8)];
            [[NSColor colorWithWhite:.23 alpha:.37] setStroke];
            mesh.lineWidth=.52;
            [mesh stroke];
        }
        [NSGraphicsContext restoreGraphicsState];
        shade([NSBezierPath bezierPathWithRoundedRect:NSMakeRect(9,23,19,6) xRadius:2 yRadius:2],.93,.46,0);
        [[NSColor colorWithSRGBRed:.81 green:.30 blue:.25 alpha:1] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(17,24.5,2.7,2.7)] fill];
        return YES;
    }];
    return image;
}

static void FillPetProp(NSBezierPath *shape, NSColor *light, NSColor *dark) {
    [[[NSGradient alloc] initWithStartingColor:dark endingColor:light] drawInBezierPath:shape angle:65];
    [NSGraphicsContext saveGraphicsState];
    [shape addClip];
    NSRect bounds=shape.bounds;
    NSBezierPath *bright=[NSBezierPath bezierPath], *darkGrain=[NSBezierPath bezierPath];
    uint32_t seed=713;
    NSUInteger count=(NSUInteger)(NSWidth(bounds)*NSHeight(bounds)*.58);
    for (NSUInteger i=0;i<count;i++) {
        seed=1664525u*seed+1013904223u;
        CGFloat x=NSMinX(bounds)+NSWidth(bounds)*(seed>>16)/65535.0;
        seed=1664525u*seed+1013904223u;
        CGFloat y=NSMinY(bounds)+NSHeight(bounds)*(seed>>16)/65535.0;
        [(i%3==0?bright:darkGrain) appendBezierPathWithRect:NSMakeRect(x,y,.46,.59)];
    }
    [[NSColor colorWithWhite:.98 alpha:.31] setFill];[bright fill];
    [[NSColor colorWithWhite:.15 alpha:.24] setFill];[darkGrain fill];
    [NSGraphicsContext restoreGraphicsState];
}

static NSRect PetOutingFrame(PebblePetActivity activity, NSRect art, NSRect bounds, NSRange headphoneSpan, NSInteger pixelsWide) {
    CGFloat scale=MAX(.8,MIN(1.25,NSWidth(bounds)/204));
    CGFloat x=MIN(NSMaxX(bounds)-56*scale-4,NSMaxX(art)-26*scale);
    CGFloat y=NSMinY(art)-3;
    if (activity==PebblePetActivityHeadphones) {
        art=PebbleStoneDrawRect(art);
        CGFloat center=NSMidX(art);
        if (headphoneSpan.length && pixelsWide > 0) {
            center=NSMinX(art)+(headphoneSpan.location+NSMaxRange(headphoneSpan))*.5/pixelsWide*NSWidth(art);
            CGFloat span=headphoneSpan.length*NSWidth(art)/pixelsWide;
            // Place each pad slightly inside its edge. Cap inset on wide stones.
            CGFloat inset=MIN(4.,span*.055);
            scale=MAX(.46,MIN(2.8,(span-2*inset)/42));
        }
        x=center-28*scale;
        y=NSMinY(art)+NSHeight(art)*.66-17*scale;
        // Keep the ear pads round. Only the arch changes with crown height.
        CGFloat rise=MAX(12*scale,NSHeight(art)*.34+2.6*scale);
        return NSMakeRect(x,y,56*scale,21*scale+rise);
    }
    return NSMakeRect(x,y,56*scale,51*scale);
}

// Headphone geometry in prop coordinates, shared by painting and hit testing.
static CGFloat PetPadScale(NSRect frame) {
    return MIN(1,1.72*56/NSWidth(frame));
}

static CGPathRef CreatePetHeadband(NSRect frame, CGFloat offset) {
    CGFloat rise=NSHeight(frame)*56/NSWidth(frame)-21;
    CGFloat control=17+rise*4/3;
    CGMutablePathRef curve=CGPathCreateMutable();
    CGPathMoveToPoint(curve,NULL,7,17);
    // Move the midpoint towards an asymmetric crown without moving either pad.
    CGFloat shift=offset*4/3;
    CGPathAddCurveToPoint(curve,NULL,2+shift,control,54+shift,control,49,17);
    return curve;
}

static NSRect PetMicrophoneFrame(NSRect art, NSRect bounds) {
    CGFloat scale=MAX(.92,MIN(1.30,NSWidth(bounds)/204.0));
    CGFloat right=MIN(NSMaxX(bounds)-6,NSMaxX(PebbleStoneDrawRect(art))+28*scale);
    return NSMakeRect(right-38*scale,NSMinY(art)-3*scale,38*scale,53*scale);
}

static NSPoint LampCenter(NSRect frame) {
    CGFloat scale=NSWidth(frame)/56;
    return NSMakePoint(NSMinX(frame)+23*scale,NSMinY(frame)+16.5*scale);
}

static NSRect PermanentTentFrame(NSRect bounds) {
    return PetOutingFrame(PebblePetActivityCamp,NSMakeRect(0,9,26,0),bounds,NSMakeRange(0,0),0);
}

static void PetRadialLight(NSPoint center, CGFloat rx, CGFloat ry, NSColor *color) {
    [NSGraphicsContext saveGraphicsState];
    CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
    CGContextTranslateCTM(ctx,center.x,center.y);
    CGContextScaleCTM(ctx,rx,ry);
    NSGradient *gradient=[[NSGradient alloc] initWithStartingColor:color endingColor:[color colorWithAlphaComponent:0]];
    [gradient drawFromCenter:NSZeroPoint radius:0 toCenter:NSZeroPoint radius:1 options:0];
    [NSGraphicsContext restoreGraphicsState];
}

static void DrawGroundShadow(NSPoint foot, CGFloat mid, CGFloat width, CGFloat lift, CGFloat patch) {
    PetProjection shadow=PetShadowAt(lift,width);
    CGFloat weight=shadow.opacity;
    PetRadialLight(NSMakePoint(.4*mid+.6*foot.x,foot.y),width*.48*shadow.spread,
                   MAX(3,width*.066)*shadow.spread,[NSColor colorWithWhite:.06 alpha:.19*weight]);
    CGFloat contact=patch>0 ? MAX(width*.14,MIN(width*.52,.62*patch+width*.08)) : width*.26;
    PetRadialLight(foot,contact*shadow.spread,MAX(2,width*.027)*shadow.spread,
                   [NSColor colorWithWhite:.04 alpha:.33*weight*weight*MAX(0,1-lift/32)]);
}

@interface PetGroundView : NSView
@property CGFloat width, lift, offset, midpoint;
@end
@implementation PetGroundView
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
    CGFloat mid=self.midpoint;
    DrawGroundShadow(NSMakePoint(mid+self.offset,NSMidY(self.bounds)),mid,self.width,self.lift,0);
}
@end

static void DrawPetOuting(PebblePetActivity activity, NSRect frame, CGFloat phase, BOOL lampOn, CGFloat crownOffset) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *position=[NSAffineTransform transform];
    CGFloat x=NSMinX(frame), y=NSMinY(frame), scale=NSWidth(frame)/56;
    [position translateXBy:x yBy:y];
    [position scaleBy:scale];
    [position concat];
    if (activity!=PebblePetActivityHeadphones) {
        PetRadialLight(NSMakePoint(28,3.5),27,4,[NSColor colorWithWhite:.08 alpha:.32]);
    }
    if (activity==PebblePetActivityCamp) {
        NSBezierPath *tent=[NSBezierPath bezierPath];
        [tent moveToPoint:NSMakePoint(2,3)];
        [tent lineToPoint:NSMakePoint(23,39)];
        [tent lineToPoint:NSMakePoint(38,36)];
        [tent lineToPoint:NSMakePoint(54,4)];
        [tent closePath];
        FillPetProp(tent,[NSColor colorWithSRGBRed:.62 green:.69 blue:.49 alpha:1],
                    [NSColor colorWithSRGBRed:.31 green:.42 blue:.32 alpha:1]);
        NSBezierPath *door=[NSBezierPath bezierPath];
        [door moveToPoint:NSMakePoint(8,4)];[door lineToPoint:NSMakePoint(23,34)];
        [door lineToPoint:NSMakePoint(36,4)];[door closePath];
        FillPetProp(door,[NSColor colorWithSRGBRed:.89 green:.73 blue:.42 alpha:1],
                    [NSColor colorWithSRGBRed:.30 green:.34 blue:.24 alpha:1]);
        if (lampOn) {
            [NSGraphicsContext saveGraphicsState];
            [tent addClip];
            PetRadialLight(NSMakePoint(23,16.5),21,17,[NSColor colorWithSRGBRed:1 green:.69 blue:.22 alpha:.64]);
            [NSGraphicsContext restoreGraphicsState];
        }
        NSColor *lampColor = lampOn ? [NSColor colorWithSRGBRed:1 green:.85 blue:.45 alpha:1]
                                   : [NSColor colorWithWhite:.37 alpha:1];
        FillPetProp([NSBezierPath bezierPathWithRoundedRect:NSMakeRect(19,11,8,11) xRadius:2 yRadius:2],
                    lampColor, [NSColor colorWithWhite:.22 alpha:1]);
    } else if (activity==PebblePetActivityCook) {
        NSColor *steel=[NSColor colorWithSRGBRed:.28 green:.34 blue:.37 alpha:1];
        NSColor *highlight=[NSColor colorWithSRGBRed:.62 green:.72 blue:.72 alpha:1];
        FillPetProp([NSBezierPath bezierPathWithRoundedRect:NSMakeRect(12,5,32,18) xRadius:7 yRadius:7],highlight,steel);
        [steel setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(7,16,8,4) xRadius:2 yRadius:2] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(42,16,8,4) xRadius:2 yRadius:2] fill];
        CGFloat lid=MAX(0,sin(phase*4))*2.5;
        FillPetProp([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(10,19+lid,36,7)],highlight,steel);
        [steel setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(25,24+lid,6,4) xRadius:2 yRadius:2] fill];
        for (NSInteger i=0;i<2;i++) {
            CGFloat steamX=22+10*i+sin(phase*2+i)*2;
            NSBezierPath *steam=[NSBezierPath bezierPath];
            [steam moveToPoint:NSMakePoint(steamX,31)];
            [steam curveToPoint:NSMakePoint(steamX+1,45) controlPoint1:NSMakePoint(steamX+9,37) controlPoint2:NSMakePoint(steamX-6,39)];
            steam.lineWidth=1.8;
            steam.lineCapStyle=NSLineCapStyleRound;
            [[NSColor colorWithSRGBRed:.58 green:.69 blue:.72 alpha:.72] setStroke];
            [steam stroke];
        }
    } else {
        CGPathRef band=CreatePetHeadband(frame,crownOffset);
        CGContextRef context=NSGraphicsContext.currentContext.CGContext;
        CGFloat pad=PetPadScale(frame);
        CGContextSetLineWidth(context,5*pad);
        [[NSColor colorWithSRGBRed:.34 green:.40 blue:.44 alpha:1] setStroke];
        CGContextAddPath(context,band);
        CGContextStrokePath(context);
        CGContextSetLineWidth(context,2.5*pad);
        [[NSColor colorWithSRGBRed:.79 green:.83 blue:.86 alpha:1] setStroke];
        CGContextAddPath(context,band);
        CGContextStrokePath(context);
        CGPathRelease(band);
        for (NSInteger i=0;i<2;i++) {
            CGContextSaveGState(context);
            CGContextTranslateCTM(context,7+42*i,17);
            CGContextScaleCTM(context,pad,pad);
            CGContextTranslateCTM(context,-7,-17);
            NSRect ear=NSMakeRect(1,8,12,18);
            FillPetProp([NSBezierPath bezierPathWithRoundedRect:ear xRadius:4 yRadius:4],
                        [NSColor colorWithSRGBRed:.86 green:.89 blue:.91 alpha:1],
                        [NSColor colorWithSRGBRed:.46 green:.54 blue:.59 alpha:1]);
            [[NSColor colorWithSRGBRed:.24 green:.30 blue:.33 alpha:1] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(ear)+(i==0?9:0),9,3,16) xRadius:1 yRadius:1] fill];
            CGContextRestoreGState(context);
        }
    }
    [NSGraphicsContext restoreGraphicsState];
}

static void DrawFocusHourglass(NSRect frame, CGFloat remaining) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *position = [NSAffineTransform transform];
    [position translateXBy:NSMinX(frame) yBy:NSMinY(frame)];
    [position scaleBy:NSWidth(frame)/28];
    [position concat];

    PetRadialLight(NSMakePoint(15,2.5),17,3,[NSColor colorWithWhite:.05 alpha:.32]);
    NSBezierPath *glass = [NSBezierPath bezierPath];
    [glass moveToPoint:NSMakePoint(4,36)];
    [glass curveToPoint:NSMakePoint(4,5) controlPoint1:NSMakePoint(4,20) controlPoint2:NSMakePoint(24,20)];
    [glass lineToPoint:NSMakePoint(24,5)];
    [glass curveToPoint:NSMakePoint(24,36) controlPoint1:NSMakePoint(24,20) controlPoint2:NSMakePoint(4,20)];
    [glass closePath];
    [[NSColor colorWithSRGBRed:.78 green:.91 blue:.91 alpha:.60] setFill];
    [glass fill];

    [NSGraphicsContext saveGraphicsState];
    [glass addClip];
    [[NSColor colorWithSRGBRed:.83 green:.61 blue:.30 alpha:.96] setFill];
    NSRectFill(NSMakeRect(3,21,22,15*remaining));
    NSRectFill(NSMakeRect(3,5,22,15*(1-remaining)));
    if (remaining > .01) NSRectFill(NSMakeRect(13.5,12,1,9));
    [NSGraphicsContext restoreGraphicsState];

    [[NSColor colorWithSRGBRed:.32 green:.48 blue:.49 alpha:.8] setStroke];
    glass.lineWidth = 1;
    [glass stroke];
    for (NSNumber *y in @[@2,@36]) {
        NSBezierPath *cap = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0,y.doubleValue,28,5)
                                                          xRadius:2 yRadius:2];
        [[NSColor colorWithSRGBRed:.46 green:.32 blue:.23 alpha:1] setFill];
        [cap fill];
    }
    [NSGraphicsContext restoreGraphicsState];
}

@interface PebbleCampView : NSView
@property (weak) PebblePetController *owner;
@property NSPoint mouseOrigin, panelOrigin;
@property BOOL moved;
@end

@implementation PebbleCampView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawRect:(NSRect)dirty {
    NSRect frame = PermanentTentFrame(self.bounds);
    DrawPetOuting(PebblePetActivityCamp, frame, 0, self.owner.campLight, 0);
}
- (void)mouseDown:(NSEvent *)event {
    self.mouseOrigin = NSEvent.mouseLocation;
    self.panelOrigin = self.window.frame.origin;
    self.moved = NO;
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint mouse = NSEvent.mouseLocation;
    CGFloat dx = mouse.x-self.mouseOrigin.x, dy = mouse.y-self.mouseOrigin.y;
    if (!self.moved && hypot(dx,dy) < 3) return;
    self.moved = YES;
    NSScreen *screen = self.window.screen ?: NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(mouse,candidate.frame)) { screen = candidate; break; }
    }
    NSRect frame = self.window.frame;
    frame.origin = NSMakePoint(self.panelOrigin.x+dx,self.panelOrigin.y+dy);
    [self.window setFrameOrigin:PebblePetConstrainFrame(frame,screen.visibleFrame).origin];
    if (self.owner.campLight) self.owner.panel.contentView.needsDisplay=YES;
}
- (void)mouseUp:(NSEvent *)event {
    if (self.moved) [self.owner saveCamp];
    else [self.owner togglePermanentLamp];
}
- (BOOL)accessibilityPerformPress {
    [self.owner togglePermanentLamp];
    return YES;
}
@end

// The stone is already isolated in a transparency layer. Source-atop keeps
// both the headset shadow and the water film inside its antialiased edge.
static void DrawHeadsetShadow(NSRect frame, CGFloat offset) {
    CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGFloat scale=NSWidth(frame)/56, pad=PetPadScale(frame);
    CGContextTranslateCTM(ctx,NSMinX(frame)+1.4,NSMinY(frame)-2);
    CGContextScaleCTM(ctx,scale,scale);
    CGPathRef band=CreatePetHeadband(frame,offset);
    for (int i=0;i<3;i++) {
        CGContextAddPath(ctx,band);
        CGContextSetLineWidth(ctx,(9-2*i)*pad);
        CGContextSetRGBStrokeColor(ctx,.04,.05,.08,.065);
        CGContextStrokePath(ctx);
    }
    CGPathRelease(band);
    for (int i=0;i<2;i++)
        PetRadialLight(NSMakePoint(7+42*i+(i?-1.6:1.6)*pad,17),9*pad,12*pad,[NSColor colorWithWhite:.03 alpha:.60]);
    CGContextRestoreGState(ctx);
}

static void DrawWetEdge(NSRect stone, CGFloat strength) {
    static NSGradient *film;
    if (!film) {
        NSColor *water=[NSColor colorWithSRGBRed:.035 green:.10 blue:.15 alpha:1];
        film=[[NSGradient alloc] initWithColorsAndLocations:
            [water colorWithAlphaComponent:.34],(CGFloat)0,
            [water colorWithAlphaComponent:.21],(CGFloat).42,
            [water colorWithAlphaComponent:0],(CGFloat)1,nil];
    }
    CGContextSetAlpha(NSGraphicsContext.currentContext.CGContext,strength);
    NSPoint foot=NSMakePoint(NSMidX(stone),NSMinY(stone));
    [film drawFromPoint:foot toPoint:NSMakePoint(foot.x,foot.y+NSHeight(stone)*(.20+.14*strength))
                  options:NSGradientDrawsBeforeStartingLocation];
}

static void DrawPetEyes(PebblePetController *owner, NSRect stone) {
    if (!owner.face) return;
    CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
    BOOL dots=[owner.face[@"dots"] boolValue];
    CGFloat sx=NSWidth(stone)/owner.bitmap.pixelsWide, sy=NSHeight(stone)/owner.bitmap.pixelsHigh;
    CGFloat open=1-owner.lid;
    for (NSArray *eye in owner.face[@"eyes"]) {
        CGFloat x=NSMinX(stone)+([eye[0] doubleValue]-owner.cropOrigin.x)*sx;
        CGFloat y=NSMinY(stone)+([eye[1] doubleValue]-owner.cropOrigin.y)*sy;
        CGFloat rx=[eye[2] doubleValue]*sx,ry=[eye[3] doubleValue]*sy;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx,x,y);
        CGContextConcatCTM(ctx,CGAffineTransformMake(rx,[eye[4] doubleValue]*sy,0,ry,0,0));
        CGContextSetRGBFillColor(ctx,.075,.066,.063,.96);
        if (open<.18) {
            // A short curved ink stroke reads as a closed lid at small sizes.
            CGFloat w=dots?1.25:.84;
            CGContextSetRGBStrokeColor(ctx,.075,.066,.063,.96);
            CGContextSetLineWidth(ctx,dots?.43:.22);
            CGContextSetLineCap(ctx,kCGLineCapRound);
            CGContextMoveToPoint(ctx,-w,.10);
            CGContextAddQuadCurveToPoint(ctx,0,-.50,w,.10);
            CGContextStrokePath(ctx);
        } else {
            CGContextScaleCTM(ctx,1,open*(1+.12*owner.alert));
            if (dots) {
                CGContextFillEllipseInRect(ctx,CGRectMake(-1+.36*owner.gaze.x,-1+.23*owner.gaze.y,2,2));
            } else {
                CGContextSetRGBFillColor(ctx,.966,.956,.935,.96);
                CGContextFillEllipseInRect(ctx,CGRectMake(-1,-1,2,2));
                CGFloat radius=.407-.10*owner.alert;
                CGFloat idle=MAX(0,1-hypot(owner.gaze.x,owner.gaze.y)*1.45);
                CGFloat u=.28*idle+.45*owner.gaze.x,v=.20*idle+.45*owner.gaze.y;
                CGContextSetRGBFillColor(ctx,.075,.066,.063,.98);
                CGContextFillEllipseInRect(ctx,CGRectMake(u-radius,v-radius,2*radius,2*radius));
            }
        }
        CGContextRestoreGState(ctx);
    }
}

@implementation PebblePetView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
    PebblePetController *owner=self.owner;
    if (!owner.stoneImage) return;
    NSRect art=[owner artRect];
    NSRect stone=PebbleStoneDrawRect(art);
    if (!owner.carryingTrash && !owner.groundPanel.isVisible) {
        CGFloat lift=owner.skipping ? MAX(0,NSMinY(owner.panel.frame)-owner.skipState.waterline) : 0;
        if (owner.skipping || owner.body.resting || NSMinY(owner.panel.frame)<=NSMinY(owner.panel.screen.visibleFrame)+.1) {
            NSPoint foot=[owner stoneContactAtPanelOrigin:NSZeroPoint];
            if (owner.skipping) foot.y=NSMinY(stone)-lift;
            CGFloat patch=0;
            if (!owner.skipping && owner.shapeData) {
                PetSupport support=PetSupportAt(owner.shapeData.bytes,owner.angle);
                CGFloat diameter=MAX(NSWidth(stone),NSHeight(stone));
                patch=support.patchWidth*diameter;
                foot.x=NSMidX(art)+support.patchCenter*diameter;
            }
            DrawGroundShadow(foot,NSMidX(stone),NSWidth(stone),lift,patch);
        }
    }

    NSPoint lights[2];
    NSUInteger count=0;
    if (owner.activity==PebblePetActivityCamp && owner.campLampOn)
        lights[count++]=LampCenter(owner.campFrame);
    if (owner.campLight && owner.campPanel.isVisible) {
        NSPoint lamp=[owner.campPanel convertPointToScreen:LampCenter(PermanentTentFrame(owner.campPanel.contentView.bounds))];
        NSPoint local=[owner.panel convertPointFromScreen:lamp];
        if (NSPointInRect(local,NSInsetRect(stone,-90,-90))) lights[count++]=local;
    }
    CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
    BOOL headphones=owner.activity==PebblePetActivityHeadphones;
    BOOL surfaceLight=count || headphones || owner.wetness>0;
    if (surfaceLight) CGContextBeginTransparencyLayer(ctx,NULL);
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform=[NSAffineTransform transform];
    [transform translateXBy:NSMidX(art) yBy:NSMidY(art)];
    [transform rotateByDegrees:owner.angle];
    [transform scaleXBy:1/owner.stretch yBy:owner.stretch];
    [transform translateXBy:-NSMidX(art) yBy:-NSMidY(art)];[transform concat];
    [owner.stoneImage drawInRect:stone fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    DrawPetEyes(owner,stone);
    [NSGraphicsContext restoreGraphicsState];
    NSAffineTransform *headset=nil;
    if (headphones) {
        headset=[NSAffineTransform transform];
        [headset translateXBy:NSMidX(art) yBy:NSMidY(art)];
        [headset rotateByDegrees:owner.headsetAngle];
        [headset translateXBy:-NSMidX(art) yBy:-NSMidY(art)];
    }
    if (surfaceLight) {
        // World-space light clipped to the transformed stone, never the desktop.
        CGContextSaveGState(ctx);
        CGContextSetBlendMode(ctx,kCGBlendModeSourceAtop);
        for (NSUInteger i=0;i<count;i++)
            PetRadialLight(lights[i],90,90,[NSColor colorWithSRGBRed:1 green:.70 blue:.28 alpha:.40]);
        CGContextRestoreGState(ctx);
        if (headphones) {
            [NSGraphicsContext saveGraphicsState];
            [headset concat];
            CGContextSetBlendMode(ctx,kCGBlendModeSourceAtop);
            DrawHeadsetShadow(owner.podcastShortcutFrame,owner.headbandOffset);
            [NSGraphicsContext restoreGraphicsState];
        }
        if (owner.wetness>0) {
            [NSGraphicsContext saveGraphicsState];
            [transform concat];
            CGContextSetBlendMode(ctx,kCGBlendModeSourceAtop);
            DrawWetEdge(stone,owner.wetness);
            [NSGraphicsContext restoreGraphicsState];
        }
        CGContextEndTransparencyLayer(ctx);
    }
    if (owner.activity==PebblePetActivityHeadphones) {
        [NSGraphicsContext saveGraphicsState];
        [headset concat];
        DrawPetOuting(owner.activity,owner.podcastShortcutFrame,0,NO,owner.headbandOffset);
        [NSGraphicsContext restoreGraphicsState];
    }
    if (owner.focusDeadline && !owner.takingFocusBreak) {
        NSTimeInterval remaining = owner.focusDeadline.timeIntervalSinceNow;
        if (remaining > 0) {
            CGFloat fraction = MIN(1,remaining/(60*MAX(1,owner.focusMinutes)));
            DrawFocusHourglass(owner.hourglassFrame,fraction);
        }
    } else if (owner.activity==PebblePetActivityPodcast) {
        NSRect mic=owner.podcastShortcutFrame;
        [PebblePodcastMicrophone() drawInRect:mic fromRect:NSZeroRect
                                   operation:NSCompositingOperationSourceOver fraction:1];
    } else if (owner.activity==PebblePetActivitySleep) {
        CGFloat size=round(MAX(44,MIN(58,NSWidth(self.bounds)*.25)));
        CGFloat x=MIN(NSMaxX(self.bounds)-size-5,NSMaxX(art)-size*.45);
        CGFloat y=MIN(NSMaxY(self.bounds)-size-5,NSMaxY(art)-size*.18);
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
            y+=2.5*sin((CACurrentMediaTime()-owner.activityStart)*1.5);
        NSRect badge=NSMakeRect(x,y,size,size);
        NSBezierPath *bubble=[NSBezierPath bezierPathWithRoundedRect:badge xRadius:size*.34 yRadius:size*.34];
        [bubble moveToPoint:NSMakePoint(x+8,y+6)];
        [bubble lineToPoint:NSMakePoint(x+2,y-4)];
        [bubble lineToPoint:NSMakePoint(x+19,y+2)];
        [bubble closePath];
        [NSGraphicsContext saveGraphicsState];
        NSShadow *badgeShadow=[NSShadow new];
        badgeShadow.shadowBlurRadius=5;
        badgeShadow.shadowOffset=NSMakeSize(0,-2);
        badgeShadow.shadowColor=[NSColor colorWithWhite:0 alpha:.25];
        [badgeShadow set];
        [[NSColor colorWithSRGBRed:.96 green:.97 blue:1 alpha:1] setFill];
        [bubble fill];
        [NSGraphicsContext restoreGraphicsState];
        NSString *mark=@"💤";
        NSDictionary *style=@{NSFontAttributeName:[NSFont fontWithName:@"Apple Color Emoji" size:size*.67] ?: [NSFont systemFontOfSize:size*.67]};
        NSSize markSize=[mark sizeWithAttributes:style];
        [mark drawAtPoint:NSMakePoint(NSMidX(badge)-markSize.width/2,NSMidY(badge)-markSize.height/2) withAttributes:style];
    }
    if (owner.activity>=PebblePetActivityCamp && owner.activity<=PebblePetActivityCook) {
        BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        DrawPetOuting(owner.activity, owner.campFrame,
                      reduced ? 0 : CACurrentMediaTime()-owner.activityStart, owner.campLampOn, 0);
    }
    if (owner.celebrateUntil>CACurrentMediaTime()) {
        CGFloat progress=1-(owner.celebrateUntil-CACurrentMediaTime())/.7;
        [[NSColor.labelColor colorWithAlphaComponent:MAX(0,1-progress)*.65] setStroke];
        for (NSUInteger i=0;i<3;i++) {
            CGFloat a=(35+i*55)*M_PI/180;
            NSPoint center=NSMakePoint(NSMidX(art)+cos(a)*(NSWidth(art)*.43+progress*12),
                                      NSMidY(art)+sin(a)*(NSHeight(art)*.45+progress*12));
            NSBezierPath *ray=[NSBezierPath bezierPath];ray.lineWidth=1.8;
            [ray moveToPoint:center];[ray lineToPoint:NSMakePoint(center.x+cos(a)*6,center.y+sin(a)*6)];[ray stroke];
        }
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
    self.shortcutPressed = [self.owner containsPodcastShortcut:point];
    if (self.shortcutPressed) return;
    if ([self.owner containsCampLampAtScreenPoint:point]) [self.owner toggleCampLamp];
    else [self.owner beginDrag];
}
- (void)mouseDragged:(NSEvent *)event { if (self.owner.dragging) [self.owner continueDrag]; }
- (void)mouseUp:(NSEvent *)event {
    if (self.shortcutPressed) {
        self.shortcutPressed = NO;
        NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
        if ([self.owner containsPodcastShortcut:point]) [self.owner openPodcastShortcut];
    } else if (self.owner.dragging) {
        [self.owner endDrag];
    }
}
- (void)rightMouseDown:(NSEvent *)event {
    self.owner.menuOpen=YES;
    [NSMenu popUpContextMenu:self.owner.petMenu withEvent:event forView:self];
    self.owner.menuOpen=NO;self.owner.nextWander=CACurrentMediaTime()+10;
    if(self.owner.interactionEnded)self.owner.interactionEnded();
}
- (NSArray<NSAccessibilityActionName> *)accessibilityActionNames {return @[NSAccessibilityPressAction];}
- (BOOL)accessibilityPerformPress { [self.owner greet:nil];return YES; }
@end

@implementation PebblePetController
- (BOOL)interacting {return self.dragging || self.menuOpen || self.skipState.active || self.skipEnding || self.carryingTrash;}
- (BOOL)skipping {return self.skipState.active;}
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if (!(self=[super init])) return nil;
    _defaults=defaults;_roaming=![defaults boolForKey:@"DesktopPetQuiet"];
    _skippingEnabled=![defaults boolForKey:@"DesktopPetSkippingDisabled"];
    _speechEnabled=![defaults boolForKey:@"DesktopPetSpeechDisabled"];
    _casualSpeech=[defaults boolForKey:@"DesktopPetCasualSpeech"];
    NSInteger savedLimit=[defaults integerForKey:@"DesktopPetSkipLimit"];
    _skipLimit=(savedLimit==3 || savedLimit==7)?savedLimit:5;
    NSDictionary *savedCamp = [defaults dictionaryForKey:PetCampKey];
    _campEnabled = [savedCamp[@"enabled"] boolValue];
    _campLight = [savedCamp[@"light"] boolValue];
    _lastQuoteIndex=NSNotFound;
    NSDictionary *savedFocus = [defaults dictionaryForKey:@"PetFocusSession"];
    id deadline = savedFocus[@"deadline"];
    _focusDeadline = [deadline isKindOfClass:NSDate.class] ? deadline : nil;
    _takingFocusBreak = [savedFocus[@"rest"] boolValue];
    NSInteger savedMinutes = [savedFocus[@"minutes"] integerValue];
    _focusMinutes = savedMinutes >= 1 && savedMinutes <= 120 ? savedMinutes : 25;
    NSURL *quoteURL=[NSBundle.mainBundle URLForResource:@"pet-quotes" withExtension:@"json"];
    NSData *quoteData=quoteURL ? [NSData dataWithContentsOfURL:quoteURL] : nil;
    id records=quoteData ? [NSJSONSerialization JSONObjectWithData:quoteData options:0 error:NULL] : nil;
    NSMutableArray *quotes=[NSMutableArray array];
    if ([records isKindOfClass:NSArray.class]) {
        for (id record in records) {
            NSString *text = [record isKindOfClass:NSDictionary.class] ? record[@"text"] : record;
            if ([text isKindOfClass:NSString.class] && text.length) [quotes addObject:record];
        }
    }
    _quotes=[quotes copy];
    _effects=[PebblePetEffects new];_effects.speechEnabled=_speechEnabled;
    _nextSpeech=CACurrentMediaTime()+45;
    _sizeIndex=[defaults objectForKey:@"DesktopPetSize"]?MAX(0,MIN(2,[defaults integerForKey:@"DesktopPetSize"])):1;
    CGFloat size=PetSizes[_sizeIndex];NSSize windowSize=NSMakeSize(size+48,size+52);
    id placement = _focusDeadline ? ([defaults dictionaryForKey:PetHomeKey] ?: @{@"x":@1,@"y":@0})
                                  : [defaults objectForKey:PetPlacementKey];
    NSRect frame=PebblePetRestoreFrame(placement,NSScreen.screens,windowSize);
    _panel=[[PebblePetPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    _panel.title=@"鹅卵石桌宠";_panel.releasedWhenClosed=NO;
    _panel.opaque=NO;_panel.backgroundColor=NSColor.clearColor;_panel.hasShadow=NO;
    _panel.level=NSFloatingWindowLevel;_panel.hidesOnDeactivate=NO;
    _panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorIgnoresCycle;
    _petView=[[PebblePetView alloc] initWithFrame:(NSRect){NSZeroPoint,windowSize}];_petView.owner=self;
    _petView.toolTip=@"点一下打招呼 · 拖动后松手可轻抛 · 右键打开桌宠菜单";
    _petView.accessibilityElement=YES;_petView.accessibilityRole=NSAccessibilityButtonRole;
    _petView.accessibilityLabel=@"鹅卵石桌宠";_petView.accessibilityHelp=_petView.toolTip;
    _panel.contentView=_petView;_stretch=1;_body=(PebblePetBody){frame.origin,NSZeroPoint,YES};
    _nextWander=CACurrentMediaTime()+8;
    return self;
}
- (NSRect)baseArtRect {
    NSRect frame=NSInsetRect(self.petView.bounds,24,26);
    NSSize image=self.stoneImage.size;
    if (image.width>0 && image.height>0) {
        CGFloat scale=MIN(NSWidth(frame)/image.width,NSHeight(frame)/image.height);
        frame=NSMakeRect(NSMidX(frame)-image.width*scale/2,NSMinY(frame),image.width*scale,image.height*scale);
    }
    return frame;
}
- (NSRect)artRect {
    return NSOffsetRect(self.baseArtRect, self.campApproach, self.supportLift);
}

- (NSRect)campFrame {
    return PetOutingFrame(PebblePetActivityCamp,self.baseArtRect,self.petView.bounds,NSMakeRange(0,0),0);
}

- (BOOL)containsCampLampAtScreenPoint:(NSPoint)point {
    if (self.activity != PebblePetActivityCamp) return NO;
    NSRect tent=self.campFrame;
    NSPoint lamp=LampCenter(tent);
    CGFloat scale=NSWidth(tent)/56;
    NSRect target=NSMakeRect(lamp.x-8*scale,lamp.y-8.5*scale,16*scale,17*scale);
    return NSPointInRect(point, NSOffsetRect(target, NSMinX(self.panel.frame), NSMinY(self.panel.frame)));
}

- (void)toggleCampLamp {
    self.campLampOn = !self.campLampOn;
    if (self.campLampOn) [self showCampBadgeIfNew];
    self.activityEnd = CACurrentMediaTime() + 15;
    self.petView.needsDisplay = YES;
}

- (BOOL)setStonePNG:(NSData *)data { return [self setStonePNG:data face:nil]; }
- (BOOL)setStonePNG:(NSData *)data face:(NSDictionary *)face {
    if (![face isKindOfClass:NSDictionary.class]) face=nil;
    NSArray *eyes=face[@"eyes"];
    if (face && (![eyes isKindOfClass:NSArray.class] || eyes.count!=2 || ![face[@"dots"] isKindOfClass:NSNumber.class])) return NO;
    for (NSArray *eye in eyes) {
        if (![eye isKindOfClass:NSArray.class] || eye.count!=5) return NO;
        for (NSNumber *v in eye) if (![v isKindOfClass:NSNumber.class] || !isfinite(v.doubleValue) || fabs(v.doubleValue)>1024) return NO;
        if ([eye[2] doubleValue]<=0 || [eye[3] doubleValue]<=0) return NO;
    }
    if (self.invalidated || data.length>4*1024*1024) return NO;
    // The wallpaper page re-sends the same sprite when a screen reloads. The pose
    // search is deterministic, so identical bytes are the image already on screen.
    if ((self.face==face || [self.face isEqual:face]) && self.stonePNGData && [data isEqualToData:self.stonePNGData]) return YES;
    NSBitmapImageRep *source=data?[NSBitmapImageRep imageRepWithData:data]:nil;
    if (!source || !source.hasAlpha || source.pixelsWide<32 || source.pixelsWide>1024 || source.pixelsHigh>1024) return NO;
    NSInteger minX, minY, maxX, maxY;
    if (!PebbleOpaqueBounds(source, &minX, &minY, &maxX, &maxY)) return NO;
    CGImageRef cropped=CGImageCreateWithImageInRect(source.CGImage,CGRectMake(minX,minY,maxX-minX+1,maxY-minY+1));
    if (!cropped) return NO;
    self.bitmap=[[NSBitmapImageRep alloc] initWithCGImage:cropped];
    self.face=face;
    self.cropOrigin=NSMakePoint(minX,source.pixelsHigh-maxY-1);
    if (face) self.eyeCenter=NSMakePoint((([eyes[0][0] doubleValue]+[eyes[1][0] doubleValue])*.5-minX)/self.bitmap.pixelsWide,
        (([eyes[0][1] doubleValue]+[eyes[1][1] doubleValue])*.5-self.cropOrigin.y)/self.bitmap.pixelsHigh);
    self.gaze=NSZeroPoint;self.lid=0;self.alert=0;
    self.nextBlink=CACurrentMediaTime()+2+arc4random_uniform(3000)/1000.;
    self.blinkStart=self.glanceUntil=self.releaseUntil=0;
    // These contact samples depend on the cropped sprite, never on its pose.
    NSData *plane=PebbleAttachAlphaPlane(self.bitmap);
    self.contactRows=PebbleContactRows(self.bitmap,plane);
    NSMutableData *profile=[NSMutableData dataWithLength:sizeof(PetShape)];
    PetMeasureShape(profile.mutableBytes,plane.bytes,(int)self.bitmap.pixelsWide,(int)self.bitmap.pixelsHigh);
    self.shapeData=profile;
    self.lastSplash=0;self.wetness=0;
    self.rollSpeed=0;
    self.supportLift=0;
    self.headphoneSpan = PetEarFit(self.bitmap);
    self.crownSpan = PebbleHeadphoneSpan(self.bitmap,.04);
    self.stoneImage=[[NSImage alloc] initWithCGImage:cropped size:NSMakeSize(CGImageGetWidth(cropped)/2.0,CGImageGetHeight(cropped)/2.0)];
    CGImageRelease(cropped);
    double red=0,green=0,blue=0,count=0;
    for(NSInteger y=0;y<self.bitmap.pixelsHigh;y+=MAX(1,self.bitmap.pixelsHigh/10))
        for(NSInteger x=0;x<self.bitmap.pixelsWide;x+=MAX(1,self.bitmap.pixelsWide/10)){
            NSColor *c=[[self.bitmap colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if(c.alphaComponent>.8 && c.redComponent+c.greenComponent+c.blueComponent>.3 && c.redComponent+c.greenComponent+c.blueComponent<2.7){red+=c.redComponent;green+=c.greenComponent;blue+=c.blueComponent;count++;}
        }
    self.stoneColor=count?[NSColor colorWithSRGBRed:red/count green:green/count blue:blue/count alpha:1]:NSColor.secondaryLabelColor;
    self.stonePNGData=[data copy];
    self.petView.needsDisplay=YES;
    [self setSuspended:self.suspended];return YES;
}
- (void)setRoaming:(BOOL)roaming {
    _roaming=roaming;[self.defaults setBool:!roaming forKey:@"DesktopPetQuiet"];
    self.nextWander=CACurrentMediaTime()+8;
    if (!roaming && self.automaticActivity) {
        [self endActivityAt:CACurrentMediaTime()];
        [self.effects clear];
    }
    if(self.interactionEnded)self.interactionEnded();
}
- (void)setSkippingEnabled:(BOOL)enabled {
    _skippingEnabled=enabled;[self.defaults setBool:!enabled forKey:@"DesktopPetSkippingDisabled"];
    if(!enabled){[self cancelPlay];self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,NO};}
    if(self.interactionEnded)self.interactionEnded();
}
- (void)setSkipLimit:(NSInteger)limit {
    _skipLimit=(limit==3 || limit==7)?limit:5;
    [self.defaults setInteger:_skipLimit forKey:@"DesktopPetSkipLimit"];
    if(self.interactionEnded)self.interactionEnded();
}
- (void)setSpeechEnabled:(BOOL)enabled {
    _speechEnabled=enabled;self.effects.speechEnabled=enabled;
    [self.defaults setBool:!enabled forKey:@"DesktopPetSpeechDisabled"];
    if(self.interactionEnded)self.interactionEnded();
}
- (void)setCasualSpeech:(BOOL)enabled {
    _casualSpeech=enabled;self.nextSpeech=CACurrentMediaTime()+45;
    [self.defaults setBool:enabled forKey:@"DesktopPetCasualSpeech"];
    if(self.interactionEnded)self.interactionEnded();
}
- (NSRect)effectAnchor {return NSOffsetRect(self.artRect,NSMinX(self.panel.frame),NSMinY(self.panel.frame));}
- (CGFloat)headbandOffset {
    if (!self.crownSpan.length || !self.headphoneSpan.length) return 0;
    NSRect stone=PebbleStoneDrawRect(self.artRect);
    NSRect frame=self.podcastShortcutFrame;
    CGFloat crown=NSMinX(stone)+(self.crownSpan.location+.5*self.crownSpan.length)*NSWidth(stone)/self.bitmap.pixelsWide;
    CGFloat offset=(crown-NSMidX(frame))*56/NSWidth(frame);
    return MAX(-16,MIN(16,offset));
}

- (NSRect)podcastShortcutFrame {
    if (self.activity == PebblePetActivityPodcast)
        return PetMicrophoneFrame(self.baseArtRect,self.petView.bounds);
    if (self.activity == PebblePetActivityHeadphones)
        return PetOutingFrame(self.activity,self.artRect,self.petView.bounds,self.headphoneSpan,self.bitmap.pixelsWide);
    return NSZeroRect;
}

- (BOOL)containsPodcastShortcut:(NSPoint)point {
    NSRect frame = self.podcastShortcutFrame;
    if (NSIsEmptyRect(frame)) return NO;
    NSPoint local = [self.panel convertPointFromScreen:point];
    if (self.activity == PebblePetActivityPodcast) return NSPointInRect(local,frame);
    NSRect art = self.artRect;
    CGFloat radians = -self.headsetAngle * M_PI/180;
    CGFloat dx=local.x-NSMidX(art), dy=local.y-NSMidY(art);
    CGFloat scale=NSWidth(frame)/56;
    CGFloat x=((dx*cos(radians)-dy*sin(radians))*self.stretch+NSMidX(art)-NSMinX(frame))/scale;
    CGFloat y=((dx*sin(radians)+dy*cos(radians))/self.stretch+NSMidY(art)-NSMinY(frame))/scale;
    CGFloat pad=PetPadScale(frame);
    BOOL cup=fabs(y-17)<=9*pad+2 && MIN(fabs(x-7),fabs(x-49))<=6*pad+1;
    if (cup || y<17 || x< -10 || x>66 || y>NSHeight(frame)/scale+2) return cup;
    CGPathRef curve=CreatePetHeadband(frame,self.headbandOffset);
    CGPathRef hit=CGPathCreateCopyByStrokingPath(curve,NULL,5*pad+5,kCGLineCapRound,kCGLineJoinRound,1);
    BOOL inside=CGPathContainsPoint(hit,NULL,NSMakePoint(x,y),false);
    CGPathRelease(hit);
    CGPathRelease(curve);
    return inside;
}

- (void)openPodcastShortcut {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    if (self.activity == PebblePetActivityPodcast) {
        [workspace openURL:[NSURL URLWithString:@"https://podcaster.xiaoyuzhoufm.com/"]];
    } else if (self.activity == PebblePetActivityHeadphones) {
        NSURL *app = [workspace URLForApplicationWithBundleIdentifier:@"app.podcast.cosmos"];
        NSURL *download = [NSURL URLWithString:@"https://www.xiaoyuzhoufm.com/download"];
        if (!app) {
            [workspace openURL:download];
            return;
        }
        [workspace openApplicationAtURL:app configuration:[NSWorkspaceOpenConfiguration configuration]
            completionHandler:^(NSRunningApplication *application,NSError *error) {
                if (error) dispatch_async(dispatch_get_main_queue(), ^{ [workspace openURL:download]; });
            }];
    }
}

- (void)endActivityAt:(NSTimeInterval)now {
    [self.shortcutTip clear];
    self.activity=PebblePetActivityNone;
    self.headsetLag=self.headsetVelocity=self.lid=0;
    self.campLampOn = NO;
    self.campApproach = 0;
    self.automaticActivity=NO;
    self.petView.accessibilityValue=nil;
    self.nextWander=now+20+arc4random_uniform(16);
    self.petView.needsDisplay=YES;
}
- (void)startActivity:(PebblePetActivity)activity automatic:(BOOL)automatic at:(NSTimeInterval)now {
    if (self.suspended || self.invalidated || !self.stoneImage || self.dragging) return;
    [self cancelPlay];
    self.celebrateUntil=0;
    self.activity=activity;
    self.lid=activity==PebblePetActivitySleep ? 1 : 0;
    self.releaseUntil=self.blinkStart=self.alert=0;
    self.automaticActivity=automatic;
    self.activityStart=now;
    self.activityEnd=now+(activity==PebblePetActivitySleep?18:15);
    self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,YES};
    NSArray *activityNames=@[@"", @"录播客中", @"睡觉中", @"露营中", @"野炊中", @"戴着耳机"];
    self.petView.accessibilityValue=activityNames[activity];
    self.petView.needsDisplay=YES;
    if (automatic && !self.casualSpeech) return;
    if (activity==PebblePetActivityPodcast) [self say:nil];
    if (activity==PebblePetActivityCook) [self showMessage:@"开饭啦。" priority:PebblePetMessageInteraction duration:5];
}
- (void)recordPodcast:(id)sender {
    [self startActivity:PebblePetActivityPodcast automatic:NO at:CACurrentMediaTime()];
}
- (void)takeNap:(id)sender {
    [self startActivity:PebblePetActivitySleep automatic:NO at:CACurrentMediaTime()];
}
- (void)camp:(id)sender {
    [self startActivity:PebblePetActivityCamp automatic:NO at:CACurrentMediaTime()];
}
- (void)cook:(id)sender {
    [self startActivity:PebblePetActivityCook automatic:NO at:CACurrentMediaTime()];
}
- (void)wearHeadphones:(id)sender {
    [self startActivity:PebblePetActivityHeadphones automatic:NO at:CACurrentMediaTime()];
}
- (void)cancelPlay {
    self.rollSpeed=0;
    self.supportLift=0;
    if (self.groundPanel.isVisible) [self.groundPanel orderOut:nil];
    self.petView.needsDisplay=YES;
    if (self.activity!=PebblePetActivityNone) [self endActivityAt:CACurrentMediaTime()];
    PebblePetSkip state=self.skipState;state.active=NO;self.skipState=state;
    self.skipEnding=NO;self.finishedSkips=0;[self.effects clear];
    if (self.timer) [self configureMotionTimer];
}
- (BOOL)showUpdateWithAction:(void (^)(void))action {
    if (self.suspended || self.invalidated || !self.stoneImage) return NO;
    if (![self.effects showUpdateWithAction:action]) return NO;
    [self.effects updateAtTime:CACurrentMediaTime() anchor:self.effectAnchor
                      visible:(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame];
    return YES;
}

- (BOOL)showMessage:(NSString *)message priority:(PebblePetMessagePriority)priority duration:(NSTimeInterval)duration {
    if(self.suspended || self.invalidated || !self.stoneImage)return NO;
    BOOL accepted=[self.effects showMessage:message priority:priority duration:duration];
    [self.effects updateAtTime:CACurrentMediaTime() anchor:self.effectAnchor visible:(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame];
    return accepted;
}
- (NSArray *)availableQuotes {
    return self.quotes.count ? self.quotes :
        @[@"在呢。", @"慢一点，也没关系。", @"今天也稳稳当当。", @"先抛一颗石头，再往前走。"];
}

- (void)showQuoteAtIndex:(NSUInteger)index priority:(PebblePetMessagePriority)priority {
    if (self.suspended || self.invalidated || !self.stoneImage) return;
    NSArray *words = [self availableQuotes];
    if (index >= words.count) return;
    id entry = words[index];
    NSString *quote = [entry isKindOfClass:NSDictionary.class] ? entry[@"text"] : entry;
    id link = [entry isKindOfClass:NSDictionary.class] ? entry[@"episode"] : nil;
    NSURL *url = [link isKindOfClass:NSString.class] ? [NSURL URLWithString:link] : nil;
    if ([self.effects showMessage:quote episodeURL:url priority:priority duration:MAX(5,MIN(15,quote.length/7.0))]) {
        [self.effects updateAtTime:CACurrentMediaTime() anchor:self.effectAnchor
                          visible:(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame];
        self.lastQuoteIndex = index;
    }
}

- (void)speakQuoteWithPriority:(PebblePetMessagePriority)priority {
    NSUInteger count = [self availableQuotes].count;
    BOOL excludePrevious = count > 1 && self.lastQuoteIndex < count;
    NSUInteger index = arc4random_uniform((uint32_t)(count-excludePrevious));
    if (excludePrevious && index >= self.lastQuoteIndex) index++;
    [self showQuoteAtIndex:index priority:priority];
}

- (void)favoriteLastQuote:(id)sender {
    NSArray *quotes = [self availableQuotes];
    if (self.lastQuoteIndex >= quotes.count) return;
    id entry = quotes[self.lastQuoteIndex];
    NSDictionary *quote = [entry isKindOfClass:NSDictionary.class] ? entry : @{@"text":entry};
    NSMutableArray *saved = [[self.defaults arrayForKey:@"PetFavoriteQuotes"] mutableCopy] ?: [NSMutableArray array];
    if (![saved containsObject:quote]) {
        [saved insertObject:quote atIndex:0];
        [self.defaults setObject:saved forKey:@"PetFavoriteQuotes"];
    }
    [self showMessage:@"已收藏上句。" priority:PebblePetMessageInteraction duration:4];
}
- (void)replayLastQuote:(id)sender {
    [self showQuoteAtIndex:self.lastQuoteIndex priority:PebblePetMessageInteraction];
}

- (void)say:(id)sender {
    [self speakQuoteWithPriority:PebblePetMessageInteraction];
}
- (void)startSkipping:(NSPoint)velocity {
    [self cancelPlay];
    self.skipDistance = 0;
    NSRect visible=(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame;
    self.skipState=PebblePetBeginSkip((PebblePetBody){self.panel.frame.origin,velocity,NO},visible,self.panel.frame.size,self.skipLimit);
    self.body=self.skipState.body;self.nextWander=CACurrentMediaTime()+15;
    self.lastTick=CACurrentMediaTime();
    [self configureMotionTimer];
}
- (void)skip:(id)sender {
    if(!self.skippingEnabled || self.suspended || !self.stoneImage)return;
    if(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion){
        [self showMessage:@"减少动态效果已开启，先轻轻歇一会儿。" priority:PebblePetMessageInteraction duration:5];return;
    }
    NSRect visible=(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame;
    double direction=NSMidX(self.panel.frame)>NSMidX(visible)?-1:1;
    [self startSkipping:NSMakePoint(direction*780,0)];
}
- (void)setSizeIndex:(NSInteger)index {
    [self cancelPlay];
    _sizeIndex=MAX(0,MIN(2,index));[self.defaults setInteger:_sizeIndex forKey:@"DesktopPetSize"];
    NSRect frame=self.panel.frame;CGFloat center=NSMidX(frame);
    frame.size=NSMakeSize(PetSizes[_sizeIndex]+48,PetSizes[_sizeIndex]+52);frame.origin.x=center-frame.size.width/2;
    frame=PebblePetConstrainFrame(frame,(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame);
    [self.panel setFrame:frame display:YES];self.body=(PebblePetBody){frame.origin,NSZeroPoint,NO};
    [self savePlacement];self.petView.needsDisplay=YES;
    if(self.interactionEnded)self.interactionEnded();
}
- (void)setSuspended:(BOOL)suspended {
    _suspended=suspended;[self.timer invalidate];self.timer=nil;
    [self refreshCamp];
    if (suspended) {[self cancelPlay];self.dragging=NO;self.menuOpen=NO;self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,self.focusDeadline != nil};}
    if (suspended || self.invalidated || !self.stoneImage) {[self.panel orderOut:nil];return;}
    self.lastTick=CACurrentMediaTime();self.nextWander=self.lastTick+8;
    if(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && (self.skipState.active || self.skipEnding)){
        [self cancelPlay];NSPoint point=self.panel.frame.origin;point.y=NSMinY((self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame);
        [self.panel setFrameOrigin:point];self.body=(PebblePetBody){point,NSZeroPoint,YES};
    }
    [self configureMotionTimer];
    [self.panel orderFrontRegardless];[self tick:nil];
}
- (void)configureMotionTimer {
    if (self.suspended || self.invalidated || !self.stoneImage) return;
    BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    BOOL lowPower=NSProcessInfo.processInfo.lowPowerModeEnabled;
    double hz=reduced ? 10 : self.skipping ? (lowPower ? 30 : 60) : (lowPower ? 10 : 30);
    if (self.timer.valid && self.timer.timeInterval==1./hz) {
        self.timer.tolerance=self.skipping?.001:.006;
        return;
    }
    [self.timer invalidate];
    __weak typeof(self) weakSelf=self;
    self.timer=[NSTimer timerWithTimeInterval:1./hz repeats:YES block:^(NSTimer *timer){[weakSelf tick:timer];}];
    self.timer.tolerance=self.skipping?.001:.006;
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (BOOL)containsStoneAtScreenPoint:(NSPoint)point {
    if (!self.bitmap) return NO;
    NSPoint p=NSMakePoint(point.x-NSMinX(self.panel.frame),point.y-NSMinY(self.panel.frame));
    NSRect art=self.artRect;
    // Reverse the same transform used to draw, so transparent corners pass clicks through.
    double angle=-self.angle*M_PI/180,x=p.x-NSMidX(art),y=p.y-NSMidY(art);
    p=NSMakePoint((x*cos(angle)-y*sin(angle))*self.stretch+NSMidX(art),
                  (x*sin(angle)+y*cos(angle))/self.stretch+NSMidY(art));
    art=PebbleStoneDrawRect(art);
    if (!NSPointInRect(p,art)) return NO;
    NSInteger px=MAX(0,MIN(self.bitmap.pixelsWide-1,(p.x-NSMinX(art))/NSWidth(art)*self.bitmap.pixelsWide));
    NSInteger py=MAX(0,MIN(self.bitmap.pixelsHigh-1,(1-(p.y-NSMinY(art))/NSHeight(art))*self.bitmap.pixelsHigh));
    return PebbleAlphaAt(self.bitmap, px, py)>.08;
}
- (NSPoint)stoneContactAtPanelOrigin:(NSPoint)origin {
    NSRect art=self.artRect, stone=PebbleStoneDrawRect(art);
    NSInteger width = self.bitmap.pixelsWide, height = self.bitmap.pixelsHigh;
    const int *rows = self.contactRows.bytes;
    CGFloat stretch = self.stretch;
    CGFloat radians=self.angle*M_PI/180;
    CGFloat sine=sin(radians),cosine=cos(radians);
    NSPoint center=NSMakePoint(NSMidX(art),NSMidY(art));
    NSPoint contact=NSMakePoint(NSMidX(stone),NSMinY(stone));
    CGFloat lowest=CGFLOAT_MAX;
    for (NSInteger x = 0; rows && x < width; x += 2) {
        NSInteger y = rows[x / 2];
        if (y < 0) continue;
        CGFloat dx=(NSMinX(stone)+NSWidth(stone)*(x+.5)/width-center.x)/stretch;
        CGFloat dy=(NSMinY(stone)+NSHeight(stone)*(1-(y+.5)/height)-center.y)*stretch;
        CGFloat pointY=center.y+dx*sine+dy*cosine;
        if (pointY<lowest) {
            lowest=pointY;
            contact=NSMakePoint(center.x+dx*cosine-dy*sine,pointY);
        }
    }
    return NSMakePoint(origin.x+contact.x,origin.y+contact.y);
}

- (void)updateGroundProjection {
    if (self.suspended || self.invalidated || self.carryingTrash || !self.panel.isVisible ||
        (self.body.resting && !self.dragging)) {
        if (self.groundPanel.isVisible) [self.groundPanel orderOut:nil];
        return;
    }
    NSRect visible=(self.panel.screen ?: NSScreen.mainScreen).visibleFrame;
    CGFloat floorY=NSMinY(visible);
    CGFloat lift=NSMinY(self.panel.frame)-floorY;
    NSRect stone=PebbleStoneDrawRect(self.baseArtRect);
    CGFloat width=NSWidth(stone);
    // Normal hops fit in the pet panel's 26 pt bottom inset. Only a high
    // throw needs a second window before the first contact.
    if ((self.skipping && lift<=14.5) || lift<=.1 || PetShadowAt(lift,width).opacity<.005) {
        if (self.groundPanel.isVisible) [self.groundPanel orderOut:nil];
        return;
    }
    // Keep the shadow on this display's floor, independently of the airborne panel.
    CGFloat span=MIN(width*2.2,NSWidth(visible));
    CGFloat x=MAX(NSMinX(visible),MIN(NSMidX(self.panel.frame)-span/2,NSMaxX(visible)-span));
    NSRect frame=NSMakeRect(x,floorY+NSMinY(stone)-20,span,40);
    if (!self.groundPanel) {
        NSPanel *panel=[[PebblePetPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        panel.opaque=NO;panel.hasShadow=NO;panel.backgroundColor=NSColor.clearColor;
        panel.ignoresMouseEvents=YES;panel.hidesOnDeactivate=NO;panel.releasedWhenClosed=NO;
        panel.level=self.panel.level;panel.collectionBehavior=self.panel.collectionBehavior;
        panel.contentView=[[PetGroundView alloc] initWithFrame:(NSRect){NSZeroPoint,frame.size}];
        panel.animationBehavior=NSWindowAnimationBehaviorNone;
        self.groundPanel=panel;
    }
    PetGroundView *view=(PetGroundView *)self.groundPanel.contentView;
    view.midpoint=NSMidX(self.panel.frame)-x;
    view.width=width;view.lift=lift;
    view.offset=([self stoneContactAtPanelOrigin:NSZeroPoint].x-NSMidX(stone))*MAX(0,1-lift/60);
    if (!NSEqualRects(frame,self.groundPanel.frame)) [self.groundPanel setFrame:frame display:NO];
    view.needsDisplay=YES;
    if (!self.groundPanel.isVisible) [self.groundPanel orderWindow:NSWindowBelow relativeTo:self.panel.windowNumber];
}

// Use the same pivot and angle for the ear pads, their shading and hit tests.
- (CGFloat)headsetAngle { return self.angle+self.headsetLag; }

- (NSRect)hourglassFrame {
    CGFloat scale=MAX(.75,MIN(1.05,NSWidth(self.petView.bounds)/156));
    NSRect stone=PebbleStoneDrawRect(self.baseArtRect);
    CGFloat width=28*scale;
    return NSMakeRect(MIN(NSMaxX(self.petView.bounds)-width-6,NSMaxX(stone)+2),
                      NSMinY(stone)-2,width,41*scale);
}

- (BOOL)updateExpression:(NSTimeInterval)now delta:(CGFloat)dt pointer:(NSPoint)pointer reduced:(BOOL)reduced {
    if (!self.face) return NO;
    NSPoint old=self.gaze, target=NSZeroPoint;
    CGFloat previous=self.lid,alert=self.alert;
    BOOL asleep=self.activity==PebblePetActivitySleep;
    self.lid=asleep ? 1 : 0;
    self.alert=0;
    if (reduced || asleep || self.menuOpen || self.carryingTrash) {
        self.gaze=NSZeroPoint;
        self.glanceUntil=0;
        self.blinkStart=0;
    } else {
        if (self.dragging) {
            target=NSMakePoint(0,-1);
        } else if (self.releaseUntil>now) {
            self.alert=MIN(1,(self.releaseUntil-now)*5);
            target=NSMakePoint(0,-.75);
        } else if (!self.skipping) {
            NSPoint look=NSZeroPoint;
            BOOL fixed=YES;
            if (self.activity==PebblePetActivityPodcast) {
                NSRect mic=self.podcastShortcutFrame;
                look=NSMakePoint(NSMidX(mic),NSMinY(mic)+.72*NSHeight(mic));
            } else if (self.activity==PebblePetActivityCook) {
                NSRect pot=self.campFrame;
                look=NSMakePoint(NSMidX(pot),NSMinY(pot)+NSHeight(pot)*.38);
            } else if (self.focusDeadline && !self.takingFocusBreak) {
                NSRect glass=self.hourglassFrame;
                look=NSMakePoint(NSMidX(glass),NSMidY(glass));
            } else {
                fixed=NO;
                look=NSMakePoint(pointer.x-NSMinX(self.panel.frame),pointer.y-NSMinY(self.panel.frame));
            }
            NSRect art=self.artRect,stone=PebbleStoneDrawRect(art);
            CGFloat r=-self.angle*M_PI/180;
            CGFloat dx=look.x-NSMidX(art),dy=look.y-NSMidY(art);
            CGFloat x=dx*cos(r)-dy*sin(r)+NSMidX(art)-NSMinX(stone)-self.eyeCenter.x*NSWidth(stone);
            CGFloat y=dx*sin(r)+dy*cos(r)+NSMidY(art)-NSMinY(stone)-self.eyeCenter.y*NSHeight(stone);
            CGFloat distance=hypot(x,y);
            if (!fixed && distance<230 && now>=self.nextGlance) {
                self.glanceUntil=now+1.25;
                self.nextGlance=now+4+arc4random_uniform(3000)/1000.;
            }
            if (fixed || (now<self.glanceUntil && distance<250)) {
                CGFloat scale=(fixed?.95:.82)/MAX(14,distance);
                target=NSMakePoint(x*scale,y*scale);
            }
        }
        if (!self.dragging && !self.skipping && now>self.releaseUntil && now>=self.nextBlink) {
            self.blinkStart=now;
            self.nextBlink=now+3.2+arc4random_uniform(4200)/1000.;
        }
        if (self.blinkStart>0) {
            double age=now-self.blinkStart;
            self.lid=MAX(0,MIN(1,MIN(age/.065,(.19-age)/.10)));
            if (age>=.19) self.blinkStart=0;
        }
        CGFloat blend=1-exp(-dt*18);
        self.gaze=NSMakePoint(old.x+(target.x-old.x)*blend,old.y+(target.y-old.y)*blend);
        if (hypot(self.gaze.x-target.x,self.gaze.y-target.y)<.008) self.gaze=target;
    }
    return !NSEqualPoints(old,self.gaze) || previous!=self.lid || alert!=self.alert;
}

- (void)tick:(NSTimer *)timer {
    double now=CACurrentMediaTime(),elapsed=MAX(0,now-self.lastTick),dt=MIN(.05,elapsed);self.lastTick=now;
    BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion||NSProcessInfo.processInfo.lowPowerModeEnabled;
    NSRect visible=(self.panel.screen ?: NSScreen.screens.firstObject).visibleFrame;
    BOOL wasStill=self.body.resting;
    CGFloat oldAngle=self.angle,oldLift=self.supportLift;
    if(!self.dragging && !self.menuOpen && !self.carryingTrash) {
        if (self.focusDeadline && self.focusDeadline.timeIntervalSinceNow <= 0) {
            BOOL finishedBreak = self.takingFocusBreak;
            BOOL newBadge = !finishedBreak && self.earnBadge && self.earnBadge(@"focus");
            self.focusDeadline = nil;
            [self.defaults removeObjectForKey:@"PetFocusSession"];
            self.takingFocusBreak = NO;
            __weak PebblePetController *weakSelf = self;
            NSString *message = finishedBreak ? @"休息结束，准备好了吗？" : @"专注结束。再来一轮，还是歇一会？";
            if (newBadge) message = @"专注结束 · 获得纪念章「专注时刻」";
            [self.effects showFocusChoice:message
                                  restart:^{ [weakSelf beginFocusInterval:NO]; }
                                     rest:finishedBreak ? (void (^)(void))nil : ^{ [weakSelf beginFocusInterval:YES]; }];
            self.nextWander = now + 15;
            self.nextSpeech = now + 45;
            if (!reduced) self.celebrateUntil = now + .7;
            self.petView.needsDisplay = YES;
        }
        if (self.activity!=PebblePetActivityNone && now>=self.activityEnd) {
            [self endActivityAt:now];
            [self.effects clear];
            self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,NO};
        }
        BOOL wasResting=self.body.resting;
        PebblePetBody body=self.body;
        if (self.activity!=PebblePetActivityNone) {
            CGFloat elapsed=now-self.activityStart;
            CGFloat pose=0;
            if (self.activity == PebblePetActivityCamp) {
                CGFloat target = self.campLampOn ? 9 : 0;
                self.campApproach += (target-self.campApproach)*(reduced ? 1 : MIN(1,dt*7));
                pose = self.campLampOn ? -3 : 0;
            }
            switch(self.activity) {
                case PebblePetActivitySleep: pose=-20;break;
                case PebblePetActivityPodcast: pose=-2+sin(elapsed*3)*2;break;
                case PebblePetActivityHeadphones: pose=sin(elapsed*3.6)*3;break;
                case PebblePetActivityCook: pose=MAX(0,sin(elapsed*4))*4;break;
                default: break;
            }
            const PetShape *shape=self.shapeData.bytes;
            if (shape && self.activity!=PebblePetActivitySleep) pose+=shape->rest*.5;
            self.angle=reduced?0:self.angle+(pose-self.angle)*MIN(1,dt*6);
            NSRect stone=PebbleStoneDrawRect(self.baseArtRect);
            self.supportLift=shape && !reduced ? PetSupportAt(shape,self.angle).lift*MAX(NSWidth(stone),NSHeight(stone)) : 0;
            self.stretch=1;
            self.petView.needsDisplay=YES;
        } else if(self.skipState.active) {
            // Short substeps preserve separate ripple events, even on a late frame.
            PebblePetSkip skip=self.skipState;
            CGFloat previousX=skip.body.position.x;
            double remaining=MIN(.12,elapsed);
            while (remaining>0 && skip.active) {
                double step=MIN(1./60,remaining);
                NSUInteger previous=skip.bounces;
                skip=PebblePetAdvanceSkip(skip,visible,self.panel.frame.size,step);
                remaining-=step;
                if (skip.bounces>previous) {
                    self.lastSplash=now;
                    [self.effects addRippleAt:[self stoneContactAtPanelOrigin:skip.impactPosition] color:self.stoneColor];
                }
            }
            self.skipState=skip;
            body=skip.body;
            self.skipDistance+=fabs(body.position.x-previousX);
            if (!skip.active) {
                self.skipEnding=YES;self.finishedSkips=skip.bounces;
                [self configureMotionTimer];
            }
        } else {
            if(!self.focusDeadline && body.resting && self.roaming && !self.skipEnding && !reduced && now>self.nextWander) {
                NSUInteger choice=arc4random_uniform(PebblePetActivityHeadphones+1);
                if (choice!=0) {
                    [self startActivity:(PebblePetActivity)choice automatic:YES at:now];
                    body=self.body;
                } else {
                    double direction=NSMidX(self.panel.frame)>NSMidX(visible)?-1:1;
                    body.velocity=NSMakePoint(direction*(35+arc4random_uniform(30)),100);
                    body.resting=NO;
                    self.nextWander=now+10+arc4random_uniform(10);
                }
            }
            PebblePetBody before=body;
            if (!body.resting) body=PebblePetAdvance(body,visible,self.panel.frame.size,dt);
            if (self.activity==PebblePetActivityNone && self.shapeData) {
                const PetShape *shape=self.shapeData.bytes;
                NSRect stone=PebbleStoneDrawRect(self.baseArtRect);
                CGFloat diameter=MAX(NSWidth(stone),NSHeight(stone));
                if (reduced) {
                    self.angle=0;self.rollSpeed=0;self.supportLift=0;
                } else if (!before.resting || self.angle!=shape->rest || self.rollSpeed!=0) {
                    PetRoll roll=PetRollStep((PetRoll){self.angle,self.rollSpeed},shape,diameter,before,&body,visible,dt);
                    self.angle=roll.angle;self.rollSpeed=roll.speed;
                }
                if (!reduced) {
                    CGFloat lift=MAX(0,body.position.y-NSMinY(visible));
                    CGFloat blend=body.resting ? 1 : MAX(0,1-lift/36);
                    self.supportLift=PetSupportAt(shape,self.angle).lift*diameter*blend;
                }
            }
        }
        // Sub-pixel creep still accumulates in body.position and flushes once it
        // reaches the window. A resting pet does not poke the window server.
        NSPoint shown=self.panel.frame.origin;
        if (fabs(shown.x-body.position.x)>=0.05 || fabs(shown.y-body.position.y)>=0.05)
            [self.panel setFrameOrigin:body.position];
        self.body=body;
        if(!wasResting && body.resting)[self savePlacement];
        if(body.resting && self.skipEnding) {
            NSUInteger count=self.finishedSkips;self.skipEnding=NO;[self savePlacement];
            if (count) self.skippedWithCurrentStone = YES;
            NSInteger distance = lround(self.skipDistance);
            NSInteger bestCount = [self.defaults integerForKey:@"PetBestSkipCount"];
            NSInteger bestDistance = [self.defaults integerForKey:@"PetBestSkipDistance"];
            BOOL record = count && ((NSInteger)count > bestCount || distance > bestDistance);
            BOOL newBadge = record && self.earnBadge && self.earnBadge(@"skip");
            if (record) {
                [self.defaults setInteger:MAX(bestCount, (NSInteger)count) forKey:@"PetBestSkipCount"];
                [self.defaults setInteger:MAX(bestDistance, distance) forKey:@"PetBestSkipDistance"];
            }
            NSString *message = count ? [NSString stringWithFormat:@"漂了 %lu 下 · %ld 点%@",
                (unsigned long)count, (long)distance, record ? @" · 新纪录！" : @""] : @"换个方向，再漂一次。";
            if (newBadge) message = [message stringByAppendingString:@"\n获得纪念章「水漂新纪录」"];
            [self showMessage:message priority:PebblePetMessageInteraction duration:newBadge ? 7 : 5];
            if(self.interactionEnded)self.interactionEnded();
        }
        if(!self.focusDeadline && self.activity==PebblePetActivityNone && body.resting && self.casualSpeech && self.speechEnabled && now>self.nextSpeech && !NSProcessInfo.processInfo.lowPowerModeEnabled) {
            [self speakQuoteWithPriority:PebblePetMessageAmbient];self.nextSpeech=now+75;
        }
        if (self.skipState.active) {
            CGFloat desired=reduced?0:MAX(-18,MIN(18,-body.velocity.x*.02));
            self.angle+=(desired-self.angle)*MIN(1,dt*10);
        }
        self.stretch=1;
    }
    [self updateGroundProjection];
    if (self.activity==PebblePetActivityHeadphones && !reduced && !self.menuOpen) {
        // Damped angular spring. Only the headset follows with a slight delay.
        CGFloat lag=self.headsetLag+oldAngle-self.angle;
        CGFloat speed=self.headsetVelocity;
        for (int i=0;i<4;i++) {
            speed-=(145*lag+14*speed)*dt/4;
            lag+=speed*dt/4;
        }
        self.headsetLag=MAX(-1.4,MIN(1.4,lag));
        self.headsetVelocity=speed;
    } else self.headsetVelocity=self.headsetLag=0;
    NSPoint pointer = NSEvent.mouseLocation;
    BOOL expressionChanged=[self updateExpression:now delta:dt pointer:pointer reduced:reduced];
    BOOL overShortcut = !self.dragging && !self.menuOpen && [self containsPodcastShortcut:pointer];
    self.panel.ignoresMouseEvents = !self.dragging && !overShortcut && ![self containsStoneAtScreenPoint:pointer] &&
        ![self containsCampLampAtScreenPoint:pointer];
    if (overShortcut) {
        if (!self.shortcutTip) self.shortcutTip = [PebblePetEffects new];
        NSString *title = self.activity == PebblePetActivityPodcast ? @"打开主播后台" : @"打开小宇宙 App";
        if (![self.shortcutTip.message isEqualToString:title])
            [self.shortcutTip showMessage:title priority:PebblePetMessageInteraction duration:30];
        NSRect anchor = NSOffsetRect(self.podcastShortcutFrame,NSMinX(self.panel.frame),NSMinY(self.panel.frame));
        [self.shortcutTip updateAtTime:now anchor:anchor visible:visible];
    } else if (self.shortcutTip.message) {
        [self.shortcutTip clear];
    }
    [self.effects updateAtTime:now anchor:self.effectAnchor visible:visible];
    // A settled asymmetric stone can have a nonzero angle. Redraw only on change.
    CGFloat oldWetness=self.wetness;
    if (self.lastSplash>0) {
        CGFloat t=MAX(0,MIN(1,(now-self.lastSplash-.15)/1.85));
        self.wetness=1-t*t*(3-2*t);
        if (t>=1) self.lastSplash=0;
    }
    BOOL animating=expressionChanged || oldWetness!=self.wetness || self.dragging || self.activity!=PebblePetActivityNone || !self.body.resting
        || self.skipState.active || self.celebrateUntil>now || oldAngle!=self.angle || oldLift!=self.supportLift || !wasStill
        || fabs(self.stretch-1)>0.0001 || fabs(self.campApproach)>0.05;
    BOOL focusSand=self.focusDeadline && !self.takingFocusBreak && self.focusDeadline.timeIntervalSinceNow>0;
    if (animating || (focusSand && now-self.focusDrawnAt>=1)) {
        self.petView.needsDisplay=YES;
        if (focusSand) self.focusDrawnAt=now;
    }
}
- (void)beginDrag {if (self.carryingTrash) return; [self beginDragAtPoint:NSEvent.mouseLocation time:CACurrentMediaTime()];}
- (void)beginDragAtPoint:(NSPoint)point time:(NSTimeInterval)now {
    self.releaseUntil=self.blinkStart=self.alert=0;
    self.justWoke=self.activity==PebblePetActivitySleep;
    [self cancelPlay];
    self.dragging=YES;self.moved=NO;self.downMouse=self.lastMouse=point;
    self.downOrigin=self.panel.frame.origin;self.lastSample=now;self.throwVelocity=NSZeroPoint;
    self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,NO};self.stretch=1;
    self.panel.ignoresMouseEvents=NO;
}
- (void)continueDrag {[self dragToPoint:NSEvent.mouseLocation time:CACurrentMediaTime()];}
- (void)dragToPoint:(NSPoint)mouse time:(NSTimeInterval)now {
    if (hypot(mouse.x-self.downMouse.x,mouse.y-self.downMouse.y)>3) self.moved=YES;
    NSScreen *screen=self.panel.screen ?: NSScreen.screens.firstObject;
    for (NSScreen *candidate in NSScreen.screens) if (NSPointInRect(mouse,candidate.frame)) {screen=candidate;break;}
    NSRect frame=self.panel.frame;frame.origin=NSMakePoint(self.downOrigin.x+mouse.x-self.downMouse.x,self.downOrigin.y+mouse.y-self.downMouse.y);
    frame=PebblePetConstrainFrame(frame,screen.visibleFrame);[self.panel setFrameOrigin:frame.origin];
    double dt=MAX(.008,now-self.lastSample);
    self.throwVelocity=NSMakePoint(MAX(-900,MIN(900,(mouse.x-self.lastMouse.x)/dt)),MAX(-1100,MIN(1100,(mouse.y-self.lastMouse.y)/dt)));
    self.lastMouse=mouse;self.lastSample=now;
    self.angle=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : MAX(-10,MIN(10,-self.throwVelocity.x*.008));
    [self updateGroundProjection];
    self.petView.needsDisplay=YES;
}
- (void)endDrag {[self endDragAtTime:CACurrentMediaTime()];}
- (void)endDragAtTime:(NSTimeInterval)now {
    self.dragging=NO;
    NSPoint velocity=now-self.lastSample>.12?NSZeroPoint:self.throwVelocity;
    self.body=(PebblePetBody){self.panel.frame.origin,PebblePetThrowVelocity(velocity,self.panel.frame.size),NO};self.stretch=1;
    if (!self.moved && self.justWoke) {
        self.nextWander=now+25;
    } else if(!self.moved)[self greet:nil];
    else {
        if(self.skippingEnabled && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && PebblePetShouldSkip(velocity))[self startSkipping:velocity];
        self.releaseUntil=CACurrentMediaTime()+.32;
        if(self.syncStone)self.syncStone();
    }
    self.justWoke=NO;
    [self savePlacement];if (self.interactionEnded) self.interactionEnded();
}
- (void)greet:(id)sender {
    if (self.activity==PebblePetActivitySleep) {
        [self cancelPlay];
        self.body=(PebblePetBody){self.panel.frame.origin,NSZeroPoint,NO};
        return;
    }
    [self cancelPlay];[self say:nil];
    BOOL reduced=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    self.body=(PebblePetBody){self.panel.frame.origin,reduced?NSZeroPoint:NSMakePoint(0,205),reduced};
    self.celebrateUntil=CACurrentMediaTime()+.7;self.nextWander=CACurrentMediaTime()+12;self.petView.needsDisplay=YES;
}
- (BOOL)carryTrashIcon:(NSImage *)icon fromPoint:(NSPoint)point completion:(void (^)(void))completion {
    if (!self.stoneImage || self.suspended || self.invalidated || self.interacting) return NO;
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(point,candidate.frame)) { screen = candidate; break; }
    }
    if (!screen) return NO;
    [self cancelPlay];
    self.carryingTrash = YES;
    NSRect original = self.panel.frame, pickup = original;
    pickup.origin = NSMakePoint(point.x-NSWidth(pickup)/2,point.y-NSHeight(pickup)/2);
    pickup = PebblePetConstrainFrame(pickup,screen.visibleFrame);
    NSRect drop = pickup;
    drop.origin = NSMakePoint(NSMaxX(screen.visibleFrame)-NSWidth(drop),NSMinY(screen.visibleFrame));
    BOOL reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = reduced ? 0 : .32;
        [self.panel.animator setFrame:pickup display:YES];
    } completionHandler:^{
        if (self.invalidated || self.suspended) { self.carryingTrash = NO; return; }
        NSRect parcel = NSMakeRect(NSMidX(pickup)+8,NSMinY(pickup)+28,34,34);
        NSPanel *parcelPanel = [[PebblePetPanel alloc] initWithContentRect:parcel
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        parcelPanel.opaque = NO;
        parcelPanel.backgroundColor = NSColor.clearColor;
        parcelPanel.level = NSFloatingWindowLevel+1;
        parcelPanel.ignoresMouseEvents = YES;
        parcelPanel.contentView = [NSImageView imageViewWithImage:icon];
        [parcelPanel orderFrontRegardless];
        NSRect destination = NSOffsetRect(parcel,NSMinX(drop)-NSMinX(pickup),NSMinY(drop)-NSMinY(pickup));
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = reduced ? 0 : .5;
            [self.panel.animator setFrame:drop display:YES];
            [parcelPanel.animator setFrame:destination display:YES];
        } completionHandler:^{
            [parcelPanel orderOut:nil];
            self.carryingTrash = NO;
            if (self.invalidated || self.suspended) return;
            [self.panel setFrame:original display:YES];
            self.body = (PebblePetBody){original.origin,NSZeroPoint,YES};
            self.nextWander = CACurrentMediaTime()+10;
            completion();
            if (self.interactionEnded) self.interactionEnded();
        }];
    }];
    return YES;
}

- (void)summon:(id)sender {
    [self cancelPlay];
    NSArray<NSScreen *> *screens = NSScreen.screens;
    NSScreen *main = NSScreen.mainScreen ?: screens.firstObject;
    if (!main) return;
    NSMutableArray<NSScreen *> *ordered = [screens mutableCopy];
    [ordered removeObject:main];
    [ordered insertObject:main atIndex:0];
    NSDictionary *home = [self.defaults dictionaryForKey:PetHomeKey];
    NSRect frame = home ? PebblePetRestoreFrame(home,ordered,self.panel.frame.size) : self.panel.frame;
    if (!home) {
        NSRect visible = main.visibleFrame;
        frame.origin = NSMakePoint(NSMaxX(visible)-NSWidth(frame)-28,NSMinY(visible));
        frame = PebblePetConstrainFrame(frame,visible);
    }
    [self.panel setFrame:frame display:YES];
    self.body=(PebblePetBody){frame.origin,NSZeroPoint,YES};[self savePlacement];
    if (!self.suspended && self.stoneImage) [self.panel orderFrontRegardless];
}
- (void)rememberHome:(id)sender {
    NSScreen *screen = self.panel.screen;
    if (!screen) return;
    NSRect frame = self.panel.frame, visible = screen.visibleFrame;
    NSMutableDictionary *home = [PebblePetPlacement(frame,screen) mutableCopy];
    CGFloat y = (NSMinY(frame)-NSMinY(visible))/MAX(1,NSHeight(visible)-NSHeight(frame));
    home[@"y"] = @(MAX(0,MIN(1,y)));
    [self.defaults setObject:home forKey:PetHomeKey];
    [self showMessage:@"记住这里了。" priority:PebblePetMessageInteraction duration:4];
}

- (void)selectHomeCorner:(NSMenuItem *)sender {
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    if (!screen) return;
    [self.defaults setObject:@{@"display":screen.deviceDescription[@"NSScreenNumber"] ?: @0,
                              @"x":@((sender.tag & 1) != 0), @"y":@((sender.tag & 2) == 0)}
                       forKey:PetHomeKey];
    [self summon:nil];
}

- (void)refreshCamp {
    self.petView.needsDisplay=YES;
    NSArray<NSScreen *> *screens = NSScreen.screens;
    if (!self.campEnabled || self.suspended || self.invalidated || !self.stoneImage || !screens.count) {
        [self.campPanel orderOut:nil];
        return;
    }
    NSDictionary *placement = [self.defaults dictionaryForKey:PetCampKey][@"placement"];
    NSRect frame = PebblePetRestoreFrame(placement ?: @{@"x":@.94,@"y":@0},screens,NSMakeSize(58,43));
    if (!self.campPanel) {
        NSPanel *panel = [[PebblePetPanel alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        panel.title = @"桌角营地";
        panel.opaque = NO;
        panel.backgroundColor = NSColor.clearColor;
        panel.hasShadow = NO;
        panel.releasedWhenClosed = NO;
        panel.level = NSFloatingWindowLevel;
        panel.hidesOnDeactivate = NO;
        panel.collectionBehavior = self.panel.collectionBehavior;
        PebbleCampView *view = [[PebbleCampView alloc] initWithFrame:(NSRect){NSZeroPoint,frame.size}];
        view.owner = self;
        view.toolTip = @"点击开关营灯，拖动摆放";
        view.accessibilityElement = YES;
        view.accessibilityRole = NSAccessibilityButtonRole;
        view.accessibilityLabel = @"营灯";
        panel.contentView = view;
        self.campPanel = panel;
    }
    [self.campPanel setFrame:frame display:YES];
    [self.campPanel orderFrontRegardless];
}

- (void)saveCamp {
    NSDictionary *old = [self.defaults dictionaryForKey:PetCampKey];
    NSDictionary *placement = old[@"placement"];
    NSScreen *screen = self.campPanel.screen;
    if (screen && self.campPanel.isVisible) {
        NSRect frame = self.campPanel.frame, visible = screen.visibleFrame;
        NSMutableDictionary *saved = [PebblePetPlacement(frame,screen) mutableCopy];
        CGFloat fraction = (NSMinY(frame)-NSMinY(visible))/MAX(1,NSHeight(visible)-NSHeight(frame));
        saved[@"y"] = @(MAX(0,MIN(1,fraction)));
        placement = saved;
    }
    NSMutableDictionary *camp = [@{@"enabled":@(self.campEnabled),@"light":@(self.campLight)} mutableCopy];
    if (placement) camp[@"placement"] = placement;
    [self.defaults setObject:camp forKey:PetCampKey];
}

- (void)showCampBadgeIfNew {
    if (self.earnBadge && self.earnBadge(@"camp")) {
        [self showMessage:@"获得纪念章「营地亮灯」。" priority:PebblePetMessageInteraction duration:6];
    }
}

- (void)togglePermanentLamp {
    if (!self.campEnabled || self.suspended || self.invalidated) return;
    self.campLight = !self.campLight;
    if (self.campLight) [self showCampBadgeIfNew];
    self.campPanel.contentView.needsDisplay = YES;
    self.petView.needsDisplay = YES;
    [self saveCamp];
}

- (void)toggleCampSite:(id)sender {
    self.campEnabled = !self.campEnabled;
    [self saveCamp];
    [self refreshCamp];
}

- (void)returnToCamp:(id)sender {
    if (!self.campEnabled || !self.campPanel.isVisible || self.focusDeadline) return;
    [self cancelPlay];
    NSScreen *screen = self.campPanel.screen ?: NSScreen.mainScreen;
    NSRect visible = screen.visibleFrame, camp = self.campPanel.frame, frame = self.panel.frame;
    NSRect art = PebbleStoneDrawRect(self.baseArtRect);
    CGFloat left = NSMinX(camp)+5-NSMaxX(art);
    CGFloat right = NSMaxX(camp)-6-NSMinX(art);
    frame.origin = NSMakePoint(left >= NSMinX(visible) ? left : right,NSMinY(camp)+7-NSMinY(art));
    frame = PebblePetConstrainFrame(frame,visible);
    [self.panel setFrame:frame display:YES];
    self.body = (PebblePetBody){frame.origin,NSZeroPoint,YES};
    self.angle = 0;
    self.stretch = 1;
    self.nextWander = CACurrentMediaTime()+20;
    self.petView.needsDisplay = YES;
}

- (void)refreshScreens {
    [self cancelPlay];
    [self refreshCamp];
    if (!NSScreen.screens.count) {[self setSuspended:YES];return;}
    NSScreen *screen=self.panel.screen;
    if (!screen) {[self summon:nil];return;}
    NSRect frame=PebblePetConstrainFrame(self.panel.frame,screen.visibleFrame);
    [self.panel setFrame:frame display:YES];self.body=(PebblePetBody){frame.origin,NSZeroPoint,self.focusDeadline != nil};
}
- (void)savePlacement {
    if (self.panel.screen) [self.defaults setObject:PebblePetPlacement(self.panel.frame,self.panel.screen) forKey:PetPlacementKey];
}
- (void)toggleQuiet:(id)sender {self.roaming=!self.roaming;}
- (void)selectSize:(NSMenuItem *)sender {self.sizeIndex=sender.tag;}
- (void)collectFromMenu:(id)sender { if (self.collectStone) self.collectStone(); }
- (void)syncFromMenu:(id)sender {if(self.syncStone) self.syncStone();}
- (void)showSettings:(id)sender {if(self.openSettings)self.openSettings();}
- (void)dismiss:(id)sender {if(self.dismissPet) self.dismissPet();}
- (void)toggleFocus:(id)sender {
    if (self.focusDeadline) {
        self.focusDeadline = nil;
        [self.defaults removeObjectForKey:@"PetFocusSession"];
        self.petView.needsDisplay = YES;
        BOOL wasBreak = self.takingFocusBreak;
        self.takingFocusBreak = NO;
        NSTimeInterval now = CACurrentMediaTime();
        self.nextWander = now + 15;
        self.nextSpeech = now + 45;
        [self showMessage:wasBreak ? @"已结束休息。" : @"已结束专注。" priority:PebblePetMessageInteraction duration:4];
        return;
    }
    [self startFocusMinutes:25 rest:NO];
}

- (void)beginFocusInterval:(BOOL)rest {
    [self startFocusMinutes:self.focusMinutes rest:rest];
}

- (void)selectFocusMinutes:(NSMenuItem *)sender {
    if (!self.focusDeadline) [self startFocusMinutes:sender.tag rest:NO];
}

- (void)startFocusMinutes:(NSInteger)minutes rest:(BOOL)rest {
    [self summon:nil];
    self.focusMinutes = minutes;
    self.takingFocusBreak = rest;
    self.focusDeadline = [NSDate dateWithTimeIntervalSinceNow:(rest ? 5 : minutes) * 60];
    [self.defaults setObject:@{@"deadline":self.focusDeadline, @"minutes":@(minutes), @"rest":@(rest)}
                       forKey:@"PetFocusSession"];
    if (!rest) {
        NSMutableArray *recent = [[self.defaults arrayForKey:@"PetRecentFocusMinutes"] mutableCopy] ?: [NSMutableArray array];
        [recent removeObject:@(minutes)];
        [recent insertObject:@(minutes) atIndex:0];
        if (recent.count > 3) [recent removeObjectsInRange:NSMakeRange(3,recent.count-3)];
        [self.defaults setObject:recent forKey:@"PetRecentFocusMinutes"];
    }
    self.celebrateUntil = 0;
    self.angle = 0;
    self.stretch = 1;
    [self.petView setNeedsDisplay:YES];
    [self showMessage:rest ? @"休息一下 · 5 分钟" : [NSString stringWithFormat:@"开始专注 · %ld 分钟",(long)minutes] priority:PebblePetMessageInteraction duration:4];
}

- (NSMenu *)petMenu {
    NSMenu *menu=[NSMenu new];
    NSInteger remaining = (NSInteger)ceil(MAX(0, self.focusDeadline.timeIntervalSinceNow));
    NSString *focusTitle = self.focusDeadline
        ? [NSString stringWithFormat:@"结束%@（%02ld:%02ld）", self.takingFocusBreak ? @"休息" : @"专注", (long)(remaining / 60), (long)(remaining % 60)]
        : @"陪我专注 · 25 分钟";
    NSMenuItem *focus = [menu addItemWithTitle:focusTitle action:@selector(toggleFocus:) keyEquivalent:@""];
    focus.target = self;
    if (!self.focusDeadline) {
        NSMenuItem *duration = [menu addItemWithTitle:@"选择专注时长" action:nil keyEquivalent:@""];
        duration.submenu = [NSMenu new];
        NSMutableOrderedSet *options = [NSMutableOrderedSet orderedSet];
        for (id value in [self.defaults arrayForKey:@"PetRecentFocusMinutes"]) {
            if ([value isKindOfClass:NSNumber.class] && [value integerValue] >= 1 && [value integerValue] <= 120)
                [options addObject:value];
        }
        [options addObjectsFromArray:@[@15,@25,@45,@60]];
        for (NSNumber *value in options) {
            NSMenuItem *item = [duration.submenu addItemWithTitle:[NSString stringWithFormat:@"%@ 分钟",value]
                                         action:@selector(selectFocusMinutes:) keyEquivalent:@""];
            item.target = self;
            item.tag = value.integerValue;
        }
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *collect = [menu addItemWithTitle:@"收藏这颗" action:@selector(collectFromMenu:) keyEquivalent:@""];
    collect.target = self;
    collect.enabled = self.collectStone != nil && self.stoneImage != nil;
    NSArray *titles=@[@"打个招呼",@"同步当前石头",@"回到落脚点",@"自由活动"];
    SEL actions[]={@selector(greet:),@selector(syncFromMenu:),@selector(summon:),@selector(toggleQuiet:)};
    for (NSUInteger i=0;i<titles.count;i++) {NSMenuItem *item=[menu addItemWithTitle:titles[i] action:actions[i] keyEquivalent:@""];item.target=self;if(i==3)item.state=self.roaming;}
    NSMenuItem *camp = [menu addItemWithTitle:@"桌角营地" action:nil keyEquivalent:@""];
    camp.submenu = [NSMenu new];
    camp.submenu.autoenablesItems = NO;
    NSMenuItem *toggle = [camp.submenu addItemWithTitle:self.campEnabled ? @"收起营地" : @"摆出营地"
        action:@selector(toggleCampSite:) keyEquivalent:@""];
    toggle.target = self;
    NSMenuItem *visit = [camp.submenu addItemWithTitle:@"回营地" action:@selector(returnToCamp:) keyEquivalent:@""];
    visit.target = self;
    visit.enabled = self.campEnabled && self.campPanel.isVisible && !self.focusDeadline;
    NSMenuItem *home = [menu addItemWithTitle:@"落脚点" action:nil keyEquivalent:@""];
    home.submenu = [NSMenu new];
    NSMenuItem *remember = [home.submenu addItemWithTitle:@"记住这里" action:@selector(rememberHome:) keyEquivalent:@""];
    remember.target = self;
    [home.submenu addItem:NSMenuItem.separatorItem];
    NSArray *corners = @[@"左上角",@"右上角",@"左下角",@"右下角"];
    for (NSUInteger i = 0; i < corners.count; i++) {
        NSMenuItem *corner = [home.submenu addItemWithTitle:corners[i] action:@selector(selectHomeCorner:) keyEquivalent:@""];
        corner.target = self;
        corner.tag = i;
    }
    NSMenuItem *skip=[menu addItemWithTitle:@"打个水漂" action:@selector(skip:) keyEquivalent:@""];skip.target=self;skip.enabled=self.skippingEnabled;
    NSInteger bestCount = [self.defaults integerForKey:@"PetBestSkipCount"];
    if (bestCount > 0) {
        NSInteger bestDistance = [self.defaults integerForKey:@"PetBestSkipDistance"];
        NSMenuItem *record = [menu addItemWithTitle:[NSString stringWithFormat:@"水漂最佳 · %ld 下 / %ld 点",
            (long)bestCount, (long)bestDistance] action:nil keyEquivalent:@""];
        record.enabled = NO;
    }
    NSMenuItem *say=[menu addItemWithTitle:@"说句话" action:@selector(say:) keyEquivalent:@""];say.target=self;say.enabled=self.speechEnabled;
    NSMenuItem *replay = [menu addItemWithTitle:@"重读上句" action:@selector(replayLastQuote:) keyEquivalent:@""];
    replay.target = self;
    replay.enabled = self.speechEnabled && self.lastQuoteIndex != NSNotFound;
    NSMenuItem *favorite = [menu addItemWithTitle:@"收藏上句" action:@selector(favoriteLastQuote:) keyEquivalent:@""];
    favorite.target = self;
    favorite.enabled = self.lastQuoteIndex != NSNotFound;
    NSMenuItem *activities=[menu addItemWithTitle:@"做点什么" action:nil keyEquivalent:@""];
    activities.submenu=[NSMenu new];
    NSMenuItem *podcast=[activities.submenu addItemWithTitle:@"录播客" action:@selector(recordPodcast:) keyEquivalent:@""];
    NSMenuItem *sleep=[activities.submenu addItemWithTitle:@"睡觉" action:@selector(takeNap:) keyEquivalent:@""];
    podcast.target=self;
    sleep.target=self;
    NSArray *outings=@[@"露营",@"野炊",@"戴耳机"];
    SEL outingActions[]={@selector(camp:),@selector(cook:),@selector(wearHeadphones:)};
    for (NSUInteger index=0;index<outings.count;index++) {
        NSMenuItem *item=[activities.submenu addItemWithTitle:outings[index] action:outingActions[index] keyEquivalent:@""];
        item.target=self;
    }
    menu.autoenablesItems=NO;
    NSMenuItem *size=[menu addItemWithTitle:@"桌宠大小" action:nil keyEquivalent:@""];size.submenu=[NSMenu new];
    NSArray *sizes=@[@"小",@"中",@"大"];
    for (NSInteger i=0;i<3;i++){NSMenuItem *item=[size.submenu addItemWithTitle:sizes[i] action:@selector(selectSize:) keyEquivalent:@""];item.target=self;item.tag=i;item.state=i==self.sizeIndex;}
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *settings=[menu addItemWithTitle:@"桌宠设置…" action:@selector(showSettings:) keyEquivalent:@""];settings.target=self;
    NSMenuItem *hide=[menu addItemWithTitle:@"收起桌宠" action:@selector(dismiss:) keyEquivalent:@""];hide.target=self;
    return menu;
}
- (void)invalidate {
    [self.campPanel close];self.campPanel=nil;
    [self savePlacement];[self cancelPlay];self.invalidated=YES;[self.timer invalidate];self.timer=nil;[self.panel close];[self.groundPanel close];self.groundPanel=nil;
    self.syncStone=nil;self.dismissPet=nil;self.openSettings=nil;self.interactionEnded=nil;
}
- (void)dealloc {[_groundPanel orderOut:nil];[self.effects clear];[self.timer invalidate];[self.panel orderOut:nil];}
@end
