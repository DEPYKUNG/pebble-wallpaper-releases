#import "PebblePetPhysics.h"
#import <math.h>

NSRect PebblePetConstrainFrame(NSRect frame, NSRect visible) {
    if (!isfinite(frame.origin.x)) frame.origin.x=NSMinX(visible);
    if (!isfinite(frame.origin.y)) frame.origin.y=NSMinY(visible);
    frame.origin.x=MAX(NSMinX(visible),MIN(frame.origin.x,NSMaxX(visible)-NSWidth(frame)));
    frame.origin.y=MAX(NSMinY(visible),MIN(frame.origin.y,NSMaxY(visible)-NSHeight(frame)));
    return frame;
}

// Window width includes a fixed 48-point margin. Use the nominal stone width
// to tune gameplay inertia rather than making larger objects fall faster.
static double PebblePetMass(NSSize size) {
    if (!isfinite(size.width)) return 1;
    return MAX(.75,MIN(1.35,(size.width-48)/156.0));
}

NSPoint PebblePetThrowVelocity(NSPoint gesture, NSSize size) {
    double transfer=.72/sqrt(PebblePetMass(size));
    return NSMakePoint(isfinite(gesture.x)?gesture.x*transfer:0,
                       isfinite(gesture.y)?gesture.y*transfer:0);
}

PebblePetBody PebblePetAdvance(PebblePetBody body, NSRect visible, NSSize size, double elapsed) {
    double dt=isfinite(elapsed)?MAX(0,MIN(.05,elapsed)):0;
    if (!isfinite(body.velocity.x)) body.velocity.x=0;
    if (!isfinite(body.velocity.y)) body.velocity.y=0;
    body.velocity.x=MAX(-900,MIN(900,body.velocity.x));
    body.velocity.y=MAX(-1100,MIN(1100,body.velocity.y));
    const double mass=PebblePetMass(size);
    body.velocity.y-=1920*dt;
    NSPoint proposed=NSMakePoint(body.position.x+body.velocity.x*dt,body.position.y+body.velocity.y*dt);
    NSRect bounded=PebblePetConstrainFrame((NSRect){proposed,size},visible);
    if (proposed.x!=bounded.origin.x) body.velocity.x*=-.22/mass;
    if (proposed.y<NSMinY(visible)) {
        body.velocity.y=fabs(body.velocity.y)>175 ? fabs(body.velocity.y)*.22/mass : 0;
        body.velocity.x*=exp(-12*mass*dt);
    } else if (proposed.y!=bounded.origin.y) body.velocity.y=-fabs(body.velocity.y)*.20;
    body.position=bounded.origin;
    body.resting=body.position.y<=NSMinY(visible)+.1 && fabs(body.velocity.y)<1 && fabs(body.velocity.x)<5;
    if (body.resting) body.velocity=NSZeroPoint;
    return body;
}

NSDictionary *PebblePetPlacement(NSRect frame, NSScreen *screen) {
    NSRect visible=screen.visibleFrame;
    double span=MAX(1,NSWidth(visible)-NSWidth(frame));
    double x=MAX(0,MIN(1,(NSMinX(frame)-NSMinX(visible))/span));
    return @{@"display":screen.deviceDescription[@"NSScreenNumber"] ?: @0,@"x":@(x)};
}

NSRect PebblePetRestoreFrame(id placement, NSArray<NSScreen *> *screens, NSSize size) {
    NSScreen *screen=screens.firstObject;
    if (!screen) return (NSRect){NSZeroPoint,size};
    double x=.84, y=0;
    if ([placement isKindOfClass:NSDictionary.class]) {
        for (NSScreen *candidate in screens) {
            if ([candidate.deviceDescription[@"NSScreenNumber"] isEqual:placement[@"display"]]) {screen=candidate;break;}
        }
        id savedY=placement[@"y"];
        if ([savedY isKindOfClass:NSNumber.class] && isfinite([savedY doubleValue]))
            y=MAX(0,MIN(1,[savedY doubleValue]));
        id saved=placement[@"x"];
        if ([saved isKindOfClass:NSNumber.class] && isfinite([saved doubleValue])) x=MAX(0,MIN(1,[saved doubleValue]));
    }
    NSRect visible=screen.visibleFrame;
    return PebblePetConstrainFrame(NSMakeRect(NSMinX(visible)+MAX(0,NSWidth(visible)-size.width)*x,
        NSMinY(visible)+MAX(0,NSHeight(visible)-size.height)*y,size.width,size.height),visible);
}

BOOL PebblePetShouldSkip(NSPoint velocity) {
    return isfinite(velocity.x) && isfinite(velocity.y) && fabs(velocity.x)>=280 &&
           fabs(velocity.y)<=MAX(180,fabs(velocity.x)*.5);
}
PebblePetSkip PebblePetBeginSkip(PebblePetBody body, NSRect visible, NSSize size, NSUInteger limit) {
    body.position=PebblePetConstrainFrame((NSRect){body.position,size},visible).origin;
    double vx=isfinite(body.velocity.x)?body.velocity.x:0;
    double vy=isfinite(body.velocity.y)?body.velocity.y:0;
    double floorY=NSMinY(visible);
    const double mass=PebblePetMass(size);
    double speed=MAX(200,MIN(900,fabs(vx)))*.86/sqrt(mass);
    double lift=MAX(-220,MIN(170,vy));
    if (body.position.y-floorY<12) lift=MAX(lift,(106+speed*.055)/sqrt(mass));
    body.velocity=NSMakePoint(copysign(speed,vx),lift);
    body.resting=NO;
    return (PebblePetSkip){.body=body,.waterline=floorY,.limit=MAX(3,MIN(7,limit)),.active=YES};
}

PebblePetSkip PebblePetAdvanceSkip(PebblePetSkip skip, NSRect visible, NSSize size, double elapsed) {
    if (!skip.active) return skip;
    double dt=isfinite(elapsed)?MAX(0,MIN(.05,elapsed)):0;
    if (dt==0) return skip;
    const double gravity=1700;
    const double mass=PebblePetMass(size);
    skip.waterline=NSMinY(visible);
    NSPoint position=skip.body.position, velocity=skip.body.velocity;
    // Consume the part of a frame left after contact instead of pausing
    // horizontal travel until the next timer callback.
    double remaining=0;
    if (skip.sliding) {
        const double drag=12*mass;
        double decay=exp(-drag*dt);
        position.x+=velocity.x*(1-decay)/drag;
        position.y=skip.waterline;
        velocity.x*=decay;
    } else {
        double height=MAX(0,position.y-skip.waterline);
        double contact=(velocity.y+sqrt(velocity.y*velocity.y+2*gravity*height))/gravity;
        double flight=MIN(dt,contact);
        position.x+=velocity.x*flight;
        position.y+=velocity.y*flight-.5*gravity*flight*flight;
        velocity.y-=gravity*flight;
        if (contact<=dt && position.x>=NSMinX(visible) && position.x<=NSMaxX(visible)-size.width) {
            position.y=skip.waterline;
            remaining=dt-flight;
            skip.impactPosition=position;
            skip.bounces++;
            if (skip.bounces>=skip.limit || fabs(velocity.x)<150) {
                skip.sliding=YES;
                velocity=NSMakePoint(velocity.x*.48,0);
            } else {
                skip.hop=skip.bounces==1?MAX(115,MIN(190,-velocity.y*.40))/sqrt(mass):skip.hop*.79;
                velocity=NSMakePoint(velocity.x*(.85-.10*(mass-1)),skip.hop);
            }
        }
    }
    NSRect bounded=PebblePetConstrainFrame((NSRect){position,size},visible);
    if (bounded.origin.x!=position.x) {
        skip.active=NO;
        velocity=NSZeroPoint;
    } else if (skip.sliding && fabs(velocity.x)<5) {
        skip.active=NO;
        velocity=NSZeroPoint;
    } else if (bounded.origin.y<position.y) {
        velocity.y=MIN(0,velocity.y);
    }
    skip.body=(PebblePetBody){bounded.origin,velocity,!skip.active && bounded.origin.y<=skip.waterline};
    // Every contact increments bounces and the final one switches to sliding.
    if (remaining>0 && skip.active) return PebblePetAdvanceSkip(skip,visible,size,remaining);
    return skip;
}
NSRect PebblePetBubbleFrame(NSRect anchor, NSRect visible, NSSize size) {
    size.width=MIN(size.width,MAX(1,NSWidth(visible)-12));
    size.height=MIN(size.height,MAX(1,NSHeight(visible)-12));
    NSRect frame=NSMakeRect(NSMidX(anchor)-size.width/2,NSMaxY(anchor)+2,size.width,size.height);
    if(NSMaxY(frame)>NSMaxY(visible))frame.origin.y=NSMinY(anchor)-size.height-2;
    return PebblePetConstrainFrame(frame,NSInsetRect(visible,4,4));
}

void PetMeasureShape(PetShape *shape, const uint8_t *alpha, int width, int height) {
    *shape=(PetShape){.radius=.4};
    if (!alpha || width<=0 || height<=0 || width>1024 || height>1024) return;
    // Row endpoints suffice for every extreme of a rotated silhouette.
    NSPoint edge[2048];
    int n=0, mass=0;
    double cx=0,cy=0,unit=1./MAX(width,height);
    for (int y=0;y<height;y++) {
        int first=width,last=-1;
        double py=(height*.5-y-.5)*unit;
        for (int x=0;x<width;x++) if (alpha[y*width+x]>=128) {
            first=MIN(x,first);last=x;
            cx+=(x+.5-width*.5)*unit;cy+=py;mass++;
        }
        if (last<0) continue;
        edge[n++]=NSMakePoint((first+.5-width*.5)*unit,py);
        edge[n++]=NSMakePoint((last+.5-width*.5)*unit,py);
    }
    if (!mass) return;
    cx/=mass;cy/=mass;
    double best=DBL_MAX;
    for (int step=-PetSampleLimit;step<=PetSampleLimit;step++) {
        double a=(double)step/PetStepsPerDegree;
        double c=cos(a*M_PI/180),s=sin(a*M_PI/180);
        double bottom=2,left=2,right=-2,top=-2;
        PetSupport *p=&shape->samples[step+PetSampleLimit];
        for (int i=0;i<n;i++) {
            double x=edge[i].x-cx,y=edge[i].y-cy;
            double u=x*c-y*s,v=x*s+y*c;
            if (v<bottom) {
                bottom=v;
                p->pivotX=edge[i].x;
                p->pivotY=edge[i].y;
            }
            left=MIN(left,u);
            right=MAX(right,u);
            top=MAX(top,v);
        }
        // Use the centre of a flat support patch instead of its first pixel.
        double sx=0,sy=0,tx=0,ty=0;
        double patchLeft=2,patchRight=-2;
        int nb=0,nt=0,nl=0,nr=0;
        for (int i=0;i<n;i++) {
            double x=edge[i].x-cx,y=edge[i].y-cy;
            double u=x*c-y*s,v=x*s+y*c;
            // A narrow band around the floor for soft contact, independent
            // of the exact lowest pixel used for collision impulses.
            if (v-bottom<=MAX(unit,.018)) {
                patchLeft=MIN(patchLeft,u);patchRight=MAX(patchRight,u);
            }
            if (v-bottom<unit) {sx+=u;nb++;}
            if (top-v<unit) {tx+=u;nt++;}
            if (u-left<unit) {sy+=v;nl++;}
            if (right-u<unit) {ty+=v;nr++;}
        }
        p->foot=sx/nb;p->top=tx/nt;p->left=sy/nl;p->right=ty/nr;
        // The sprite occupies 85% of the art frame, aligned to its bottom.
        double pivot=height*unit*(.5/.85-.5);
        p->pivotY-=pivot;
        p->baseline=pivot+height*.5*unit;
        p->patchCenter=(patchLeft+patchRight)*.5+cx*c-(cy-pivot)*s;
        p->patchWidth=patchRight-patchLeft;
        p->lift=-bottom-cx*s-(cy-pivot)*c-pivot-height*.5*unit;
        // Minimize centre-of-mass height within a face-up resting range.
        double imbalance=MAX(0,MAX(patchLeft,-patchRight));
        double energy=-bottom+.000055*a*a+.035*imbalance-.005*p->patchWidth;
        if (fabs(a)<=12 && energy<best) {
            best=energy;shape->rest=a;shape->radius=MAX(.15,-bottom);
        }
    }
}

PetSupport PetSupportAt(const PetShape *shape, double angle) {
    double i=MAX(0,MIN(2*PetSampleLimit,angle*PetStepsPerDegree+PetSampleLimit));
    int lo=(int)i,hi=MIN(lo+1,2*PetSampleLimit);
    PetSupport p=shape->samples[lo];
    if (i>lo) {
        // Rotating the two candidate feet avoids a false lift where the
        // supporting corner changes between adjacent samples.
        PetSupport q=shape->samples[hi];
        double s=sin(angle*M_PI/180),c=cos(angle*M_PI/180);
        p.lift=-MIN(p.pivotX*s+p.pivotY*c,q.pivotX*s+q.pivotY*c)-p.baseline;
    }
    p.patchCenter+=(shape->samples[hi].patchCenter-p.patchCenter)*(i-lo);
    p.patchWidth+=(shape->samples[hi].patchWidth-p.patchWidth)*(i-lo);
    return p;
}

PetRoll PetRollStep(PetRoll roll, const PetShape *shape, double diameter,
                    PebblePetBody before, PebblePetBody *after, NSRect visible, double dt) {
    dt=MAX(0,MIN(.05,dt));
    PetSupport p=PetSupportAt(shape,roll.angle);
    double vx=before.velocity.x,vy=before.resting ? 0 : before.velocity.y-1920*dt;
    BOOL grounded=after->position.y<=NSMinY(visible)+.1;
    // Off-centre impacts transfer some rebound into angular motion.
    if (vx*after->velocity.x<0) {
        double arm=vx<0?p.left:p.right;
        after->velocity.x*=1-MIN(.45,fabs(arm));
        roll.speed+=vx*arm*.64;
    }
    if (grounded && vy < -120) {
        after->velocity.y*=1-MIN(.45,fabs(p.foot));
        roll.speed+=(-vy)*p.foot*.68-vx*.09;
    } else if (vy>0 && after->velocity.y<0) {
        after->velocity.y*=1-MIN(.45,fabs(p.top));
        roll.speed-=vy*p.top*.64;
    }
    double target=grounded || after->resting ? shape->rest : 0;
    double travel=grounded ? after->position.x-before.position.x : 0;
    double turn=-travel/MAX(8,diameter*shape->radius)*180/M_PI;
    double damping=grounded ? 16+6*MIN(1,p.patchWidth) : 7;
    roll.speed=MAX(-210,MIN(210,roll.speed));
    int steps=MAX(1,(int)ceil(dt*120));
    double h=dt/steps;
    for (int i=0;i<steps;i++) {
        roll.speed+=((target-roll.angle)*(grounded?195:38)-roll.speed*damping)*h;
        roll.angle+=roll.speed*h+turn/steps;
        if (fabs(roll.angle)>PetRollLimit) {
            roll.angle=copysign(PetRollLimit,roll.angle);
            if (roll.speed*roll.angle>0) roll.speed*=-.18;
        }
    }
    if (after->resting && fabs(roll.angle-target)<.04 && fabs(roll.speed)<.5)
        return (PetRoll){target,0};
    return roll;
}

PetProjection PetShadowAt(double lift, double width) {
    double t=MAX(0,MIN(1,lift/MAX(160,width*2.2)));
    return (PetProjection){1+.55*t,(1-t)*(1-t)};
}
