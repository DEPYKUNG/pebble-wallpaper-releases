#import "PebblePetEffects.h"
#import "PebblePetPhysics.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#if __has_include(<AppKit/NSGlassEffectView.h>)
#import <AppKit/NSGlassEffectView.h>
#endif

static const CGFloat BubbleInset = 18;
static const CGFloat EpisodeColumnWidth = 81;
static const CGFloat EpisodeColumnGap = 8;

@interface PebblePetEffectPanel : NSPanel @end
@implementation PebblePetEffectPanel
- (BOOL)canBecomeKeyWindow{return NO;}
- (BOOL)canBecomeMainWindow{return NO;}
@end
@interface PebblePetBubbleView : NSView
@property NSTextField *label;
@property NSTextView *linkedText;
@property NSButton *episodeButton;
@property NSURL *episodeURL;
@property NSAttributedString *episodeTitle;
@property (copy) void (^updateAction)(void);
@property NSButton *restartButton, *restButton;
@property (copy) void (^restartFocus)(void);
@property (copy) void (^beginBreak)(void);
- (void)openEpisode:(id)sender;
@property BOOL tailAbove;
@property NSView *glassBacking;
- (void)layoutBubbleBody;
@end
@implementation PebblePetBubbleView
- (void)openEpisode:(id)sender {
    if (self.updateAction) {
        void (^action)(void) = self.updateAction;
        self.updateAction = nil;
        self.episodeButton.enabled = NO;
        action();
    } else if (self.episodeURL) {
        [NSWorkspace.sharedWorkspace openURL:self.episodeURL];
    }
}
- (void)chooseFocus:(NSButton *)sender {
    void (^action)(void) = sender == self.restartButton ? self.restartFocus : self.beginBreak;
    self.restartFocus = nil;
    self.beginBreak = nil;
    self.restartButton.enabled = self.restButton.enabled = NO;
    if (action) action();
}
- (BOOL)isOpaque{return NO;}
- (NSRect)bubbleBodyRect {
    NSRect box=NSInsetRect(self.bounds,6,6);
    if (!self.tailAbove) box.origin.y+=6;
    box.size.height-=6;
    return box;
}
- (void)layoutBubbleBody {
    NSRect body = [self bubbleBodyRect];
    self.glassBacking.frame = body;
    if (!self.episodeButton.hidden && !self.episodeURL) {
        self.episodeButton.frame = body;
        CGFloat height = self.label.intrinsicContentSize.height;
        self.label.frame = NSMakeRect(NSMinX(body), NSMidY(body) - height / 2, NSWidth(body), height);
    }
}
- (void)drawRect:(NSRect)dirty {
    if (self.glassBacking) return;
    NSRect box = [self bubbleBodyRect];
    NSBezierPath *path=[NSBezierPath bezierPathWithRoundedRect:box xRadius:13 yRadius:13];
    NSBezierPath *tail=[NSBezierPath bezierPath];
    CGFloat base=self.tailAbove?NSMaxY(box)-1:NSMinY(box)+1;
    CGFloat tip=self.tailAbove?NSMaxY(box)+7:NSMinY(box)-7;
    [tail moveToPoint:NSMakePoint(NSMidX(box)-7,base)];
    [tail lineToPoint:NSMakePoint(NSMidX(box),tip)];
    [tail lineToPoint:NSMakePoint(NSMidX(box)+7,base)];[tail closePath];[path appendBezierPath:tail];
    [NSGraphicsContext saveGraphicsState];NSShadow *shadow=[NSShadow new];
    shadow.shadowBlurRadius=5;shadow.shadowOffset=NSMakeSize(0,-1);shadow.shadowColor=[NSColor colorWithWhite:0 alpha:.12];[shadow set];
    [[NSColor.windowBackgroundColor colorWithAlphaComponent:.97] setFill];[path fill];
    [NSGraphicsContext restoreGraphicsState];
}
@end
@interface PebblePetRippleView : NSView
@property CGFloat progress;
@property NSColor *color;
@end
@implementation PebblePetRippleView
- (BOOL)isOpaque{return NO;}
- (void)drawRect:(NSRect)dirty {
    [[self.color colorWithAlphaComponent:(1-self.progress)*.55] setStroke];
    for(NSUInteger i=0;i<2;i++){
        CGFloat phase=MAX(0,MIN(1,self.progress-i*.17));
        if(phase<=0)continue;
        CGFloat width=18+80*phase,height=4+22*phase;
        NSBezierPath *ring=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMidX(self.bounds)-width/2,NSMidY(self.bounds)-height/2,width,height)];
        ring.lineWidth=1.4;[ring stroke];
    }
}
@end
@interface PebblePetEffects ()
@property (nonatomic, readwrite) NSPanel *bubblePanel;
@property (nonatomic, readwrite) NSString *message;
@property PebblePetMessagePriority priority;
@property NSTimeInterval expiry;
@property NSMutableArray<NSDictionary *> *ripples;
@property NSPanel *ripplePanel;
@end
@implementation PebblePetEffects
- (instancetype)init {if((self=[super init])){_speechEnabled=YES;_ripples=[NSMutableArray array];}return self;}
- (NSPanel *)newPanel:(NSRect)frame title:(NSString *)title {
    NSPanel *panel=[[PebblePetEffectPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.title=title;panel.releasedWhenClosed=NO;panel.opaque=NO;panel.hasShadow=NO;
    panel.backgroundColor=NSColor.clearColor;panel.hidesOnDeactivate=NO;panel.ignoresMouseEvents=YES;
    panel.level=NSFloatingWindowLevel+1;
    panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorIgnoresCycle;
    return panel;
}
- (void)setSpeechEnabled:(BOOL)enabled {
    _speechEnabled=enabled;if(!enabled){self.message=nil;self.expiry=0;[self.bubblePanel close];self.bubblePanel=nil;}
}
- (BOOL)showMessage:(NSString *)text priority:(PebblePetMessagePriority)priority duration:(NSTimeInterval)duration {
    return [self showMessage:text episodeURL:nil priority:priority duration:duration];
}
- (BOOL)showMessage:(NSString *)text episodeURL:(NSURL *)url priority:(PebblePetMessagePriority)priority duration:(NSTimeInterval)duration {
    if(!self.speechEnabled || ![text isKindOfClass:NSString.class])return NO;
    text=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!text.length)return NO;
    if(text.length>100)text=[[text substringWithRange:[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,99)]] stringByAppendingString:@"…"];
    double now=CACurrentMediaTime();
    if(self.message && self.expiry>now && self.priority>priority)return NO;
    self.message=text;self.priority=priority;
    self.expiry=now+(isfinite(duration)?MAX(2,MIN(30,duration)):5);
    if(!self.bubblePanel) {
        self.bubblePanel=[self newPanel:NSMakeRect(0,0,240,72) title:@"鹅卵石说话气泡"];
        PebblePetBubbleView *view=[[PebblePetBubbleView alloc] initWithFrame:NSMakeRect(0,0,240,72)];
#if __has_include(<AppKit/NSGlassEffectView.h>)
        if (@available(macOS 26.0, *)) {
            NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:NSZeroRect];
            glass.style = NSGlassEffectViewStyleClear;
            glass.cornerRadius = 18;
            view.glassBacking = glass;
            [view addSubview:glass];
        }
#endif
        view.label=[NSTextField wrappingLabelWithString:@""];view.label.font=[NSFont systemFontOfSize:13];view.label.textColor=NSColor.labelColor;
        view.label.alignment=NSTextAlignmentCenter;view.label.frame=NSMakeRect(18,22,204,38);
        view.label.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [view addSubview:view.label];
        view.linkedText = [[NSTextView alloc] initWithFrame:NSMakeRect(18,22,204,68)];
        view.linkedText.drawsBackground = NO;
        view.linkedText.editable = NO;
        view.linkedText.selectable = NO;
        view.linkedText.textContainerInset = NSZeroSize;
        view.linkedText.textContainer.lineFragmentPadding = 0;
        [view addSubview:view.linkedText];
        view.episodeButton = [NSButton buttonWithTitle:@"去小宇宙听" target:view action:@selector(openEpisode:)];
        view.episodeButton.bordered = NO;
        view.episodeButton.toolTip = @"打开小宇宙单集";
        view.episodeButton.accessibilityLabel = @"去小宇宙听";
        NSURL *asset = [NSBundle.mainBundle URLForResource:@"pet-episode-planet" withExtension:@"png"];
        NSImage *planet = asset ? [[NSImage alloc] initWithContentsOfURL:asset] : nil;
        planet.size = NSMakeSize(9.5, 9.5 * planet.size.height / MAX(1, planet.size.width));
        NSAttributedString *style = [[NSAttributedString alloc] initWithString:@"去" attributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:10], NSForegroundColorAttributeName:NSColor.secondaryLabelColor}];
        NSMutableAttributedString *title = [style mutableCopy];
        if (planet) {
            [title addAttribute:NSKernAttributeName value:@3 range:NSMakeRange(0,1)];
            NSTextAttachment *attachment = [NSTextAttachment new];
            attachment.attachmentCell = [[NSTextAttachmentCell alloc] initImageCell:planet];
            [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        }
        [title appendAttributedString:[[NSAttributedString alloc] initWithString:@"小宇宙听"
                                                                      attributes:[style attributesAtIndex:0 effectiveRange:nil]]];
        view.episodeTitle = title;
        [view addSubview:view.episodeButton];
        self.bubblePanel.contentView=view;
    }
    PebblePetBubbleView *view=(PebblePetBubbleView *)self.bubblePanel.contentView;
    CGFloat height=ceil([text boundingRectWithSize:NSMakeSize(204,1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:view.label.font}].size.height);
    BOOL validLink = [url.scheme.lowercaseString isEqualToString:@"https"] &&
        [url.host.lowercaseString isEqualToString:@"www.xiaoyuzhoufm.com"] &&
        [url.path rangeOfString:@"^/episode/[0-9a-fA-F]{24}$" options:NSRegularExpressionSearch].location != NSNotFound;
    view.updateAction = nil;
    view.restartFocus = nil;
    view.beginBreak = nil;
    view.restartButton.hidden = view.restButton.hidden = YES;
    view.episodeButton.enabled = YES;
    view.episodeButton.attributedTitle = view.episodeTitle;
    view.episodeButton.accessibilityLabel = @"去小宇宙听";
    view.episodeButton.toolTip = @"打开小宇宙单集";
    view.episodeURL = validLink ? url : nil;
    view.label.hidden = validLink;
    view.linkedText.hidden = view.episodeButton.hidden = !validLink;
    self.bubblePanel.ignoresMouseEvents = YES;
    CGFloat bodyWidth = 204;
    CGFloat panelWidth = 240;
    if (validLink) {
        NSTextView *body = view.linkedText;
        NSDictionary *attributes = @{NSFontAttributeName:view.label.font,
                                     NSForegroundColorAttributeName:NSColor.labelColor};
        NSRect natural = [text boundingRectWithSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)
                                             options:NSStringDrawingUsesLineFragmentOrigin
                                          attributes:attributes];
        bodyWidth = MAX(24, MIN(218, ceil(natural.size.width)+1));
        panelWidth = bodyWidth + 2*BubbleInset + EpisodeColumnGap + EpisodeColumnWidth;
        body.textContainer.widthTracksTextView = NO;
        body.textContainer.heightTracksTextView = NO;
        body.textContainer.containerSize = NSMakeSize(bodyWidth, CGFLOAT_MAX);
        [body.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:attributes]];
        [body.layoutManager ensureLayoutForTextContainer:body.textContainer];
        height = MAX(18, ceil(NSMaxY([body.layoutManager usedRectForTextContainer:body.textContainer])));
    } else {
        height = MAX(18, MIN(68, height));
    }
    [self.bubblePanel setContentSize:NSMakeSize(panelWidth,height+34)];
    view.label.frame=NSMakeRect(BubbleInset,22,bodyWidth,height);view.label.maximumNumberOfLines=4;
    [view layoutBubbleBody];
    view.label.stringValue=text;
    if (validLink) view.linkedText.frame = view.label.frame;
    self.bubblePanel.contentView.accessibilityLabel=text;
    self.bubblePanel.contentView.needsDisplay=YES;
    self.bubblePanel.alphaValue=1;
    // Position and show only in updateAtTime, after the caller provides an anchor.
    return YES;
}
- (BOOL)showUpdateWithAction:(void (^)(void))action {
    if (![self showMessage:@"更新到最新版" priority:PebblePetMessageReminder duration:30]) return NO;
    PebblePetBubbleView *view = (PebblePetBubbleView *)self.bubblePanel.contentView;
    view.updateAction = action;
    view.episodeButton.title = @"";
    view.episodeButton.accessibilityLabel = self.message;
    view.episodeButton.toolTip = self.message;
    view.episodeButton.hidden = NO;
    [self.bubblePanel setContentSize:NSMakeSize(160,self.bubblePanel.frame.size.height)];
    [view layoutBubbleBody];
    return YES;
}

- (BOOL)showFocusChoice:(NSString *)message restart:(void (^)(void))restart rest:(void (^)(void))rest {
    if (![self showMessage:message priority:PebblePetMessageInteraction duration:25]) return NO;
    PebblePetBubbleView *view = (PebblePetBubbleView *)self.bubblePanel.contentView;
    if (!view.restartButton) {
        view.restartButton = [NSButton buttonWithTitle:@"再来一轮" target:view action:@selector(chooseFocus:)];
        view.restButton = [NSButton buttonWithTitle:@"休息 5 分钟" target:view action:@selector(chooseFocus:)];
        [view addSubview:view.restartButton];
        [view addSubview:view.restButton];
    }
    view.restartFocus = restart;
    view.beginBreak = rest;
    view.restartButton.enabled = view.restButton.enabled = YES;
    view.restartButton.hidden = NO;
    view.restButton.hidden = rest == nil;
    NSSize size = self.bubblePanel.frame.size;
    size.height += 32;
    [self.bubblePanel setContentSize:size];
    view.label.frame = NSMakeRect(18,54,204,size.height-66);
    return YES;
}

- (void)addRippleAt:(NSPoint)point color:(NSColor *)color {
    if(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)return;
    // One short strip per throw, not a window transition at each contact.
    if (!self.ripplePanel) {
        // Cover the fastest light stone in either direction during a ring's 0.72 s lifetime.
        NSRect strip=NSMakeRect(point.x-780,point.y-48,1560,96);
        for (NSScreen *screen in NSScreen.screens) {
            if (NSPointInRect(point,screen.frame)) { strip=NSIntersectionRect(strip,screen.frame);break; }
        }
        self.ripplePanel=[self newPanel:strip title:@"水漂涟漪"];
        self.ripplePanel.animationBehavior=NSWindowAnimationBehaviorNone;
        self.ripplePanel.level=NSFloatingWindowLevel;
        [self.ripplePanel orderFrontRegardless];
    }
    if (self.ripples.count>=6) {
        [self.ripples.firstObject[@"view"] removeFromSuperview];
        [self.ripples removeObjectAtIndex:0];
    }
    NSPoint center=[self.ripplePanel convertPointFromScreen:point];
    PebblePetRippleView *view=[[PebblePetRippleView alloc] initWithFrame:NSMakeRect(center.x-56,center.y-18,112,36)];
    view.color=color ?: NSColor.secondaryLabelColor;
    [self.ripplePanel.contentView addSubview:view];
    [self.ripples addObject:@{@"view":view,@"time":@(CACurrentMediaTime())}];
}
- (NSUInteger)rippleCount{return self.ripples.count;}
- (void)updateAtTime:(NSTimeInterval)time anchor:(NSRect)anchor visible:(NSRect)visible {
    if (self.ripples.count) {
        while (self.ripples.count && time-[self.ripples.firstObject[@"time"] doubleValue]>=.72) {
            [self.ripples.firstObject[@"view"] removeFromSuperview];
            [self.ripples removeObjectAtIndex:0];
        }
        for (NSDictionary *entry in self.ripples) {
            PebblePetRippleView *view=entry[@"view"];
            view.progress=MAX(0,(time-[entry[@"time"] doubleValue])/.72);
            view.needsDisplay=YES;
        }
        if (!self.ripples.count) { [self.ripplePanel close];self.ripplePanel=nil; }
    }
    if(self.message && self.expiry>time && self.speechEnabled) {
        NSRect frame=PebblePetBubbleFrame(anchor,visible,self.bubblePanel.frame.size);
        PebblePetBubbleView *view=(PebblePetBubbleView *)self.bubblePanel.contentView;
        // A resting stone keeps the same anchor. Relaying the frame and repainting
        // the bubble at the pet timer rate does not move any pixels. The tail can
        // still flip while the rect is clamped to a screen edge.
        BOOL tailAbove=NSMidY(frame)<NSMidY(anchor);
        BOOL placed=self.bubblePanel.isVisible && NSEqualRects(self.bubblePanel.frame, frame) && view.tailAbove==tailAbove;
        if(!placed){
            [self.bubblePanel setFrame:frame display:NO];
            view.tailAbove=tailAbove;
            NSRect label=view.label.frame;label.origin.y=view.tailAbove?14:22;view.label.frame=label;view.needsDisplay=YES;
            [view layoutBubbleBody];
            if (view.restartFocus) {
                CGFloat base = label.origin.y;
                label.origin.y += 32;
                view.label.frame = label;
                view.restartButton.frame = NSMakeRect(view.beginBreak ? 18 : 68,base,100,25);
                view.restButton.frame = NSMakeRect(122,base,100,25);
            }
            if (view.episodeURL) {
                view.linkedText.frame = view.label.frame;
                view.episodeButton.frame = NSMakeRect(NSMaxX(view.label.frame)+EpisodeColumnGap, NSMaxY(view.label.frame)-17, EpisodeColumnWidth, 19);
            }
        }
        if (view.restartFocus) {
            NSPoint mouse = [self.bubblePanel convertPointFromScreen:NSEvent.mouseLocation];
            BOOL overButton = NSPointInRect(mouse,view.restartButton.frame) ||
                (view.beginBreak && NSPointInRect(mouse,view.restButton.frame));
            self.bubblePanel.ignoresMouseEvents = !overButton;
            if (NSPointInRect(mouse,view.bounds)) self.expiry = MAX(self.expiry,time+.5);
        }
        if (view.episodeURL) {
            NSPoint mouse = [self.bubblePanel convertPointFromScreen:NSEvent.mouseLocation];
            BOOL overLink = NSPointInRect(mouse, view.episodeButton.frame);
            self.bubblePanel.ignoresMouseEvents = !overLink;
            if (NSPointInRect(mouse, view.bounds)) self.expiry = MAX(self.expiry, time + .5);
        }
        if (view.updateAction) {
            NSPoint mouse = [self.bubblePanel convertPointFromScreen:NSEvent.mouseLocation];
            BOOL overButton = NSPointInRect(mouse,view.episodeButton.frame);
            self.bubblePanel.ignoresMouseEvents = !overButton;
            if (overButton) self.expiry = MAX(self.expiry,time+.5);
        }
        CGFloat fade=MAX(0,MIN(1,(self.expiry-time)/.18));
        if (fabs(self.bubblePanel.alphaValue-fade)>0.001) self.bubblePanel.alphaValue=fade;
        if(!self.bubblePanel.isVisible){
            [self.bubblePanel orderFrontRegardless];
            if(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion){
                self.bubblePanel.contentView.wantsLayer=YES;
                CABasicAnimation *pop=[CABasicAnimation animationWithKeyPath:@"transform.scale"];
                pop.fromValue=@.96;pop.toValue=@1;pop.duration=.18;
                pop.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                [self.bubblePanel.contentView.layer addAnimation:pop forKey:@"speech-entry"];
            }
        }
    } else if (self.message || self.bubblePanel.isVisible) {
        [self.bubblePanel orderOut:nil];self.message=nil;self.expiry=0;
    }
}
- (void)clear {
    self.message=nil;self.expiry=0;[self.bubblePanel close];self.bubblePanel=nil;
    [self.ripplePanel close];self.ripplePanel=nil;
    [self.ripples removeAllObjects];
}
- (void)dealloc {[self clear];}
@end
