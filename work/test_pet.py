"""Real native movement/placement tests; does not change production preferences."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

work=Path(__file__).resolve().parent
source=r'''
#import "PebblePetPhysics.h"
#import <math.h>
#define CHECK(x) do {if(!(x)){NSLog(@"Failed line %d: %s",__LINE__,#x);return 1;}}while(0)
int main(){@autoreleasepool{
 NSRect visible=NSMakeRect(-1920,30,1920,1050);NSSize size=NSMakeSize(200,210);
 uint8_t wedge[10000]={0},mirror[10000]={0},flat[10000]={0},roundStone[10000]={0};
 for(int y=0;y<100;y++)for(int x=0;x<100;x++){
    if(y<80+x/5) wedge[100*y+x]=mirror[100*y+99-x]=255;
    if(y>=25 && y<75)flat[100*y+x]=255;
    if(hypot(x-49.5,y-49.5)<49.5)roundStone[100*y+x]=255;
 }
 PetShape a,b,slab,ball;
 PetMeasureShape(&a,wedge,100,100);PetMeasureShape(&b,mirror,100,100);
 PetMeasureShape(&slab,flat+2500,100,50);PetMeasureShape(&ball,roundStone,100,100);
 CHECK(a.rest>0 && a.rest==-b.rest && a.rest<=12 && slab.rest==0);
 CHECK(fabs(PetSupportAt(&slab,0).foot)<.001);
 CHECK(PetSupportAt(&slab,0).patchWidth>.95);
 CHECK(PetSupportAt(&ball,0).patchWidth<.4);
 for(int i=-80;i<=80;i++){
    double t=i*.25;
    PetSupport l=PetSupportAt(&a,t),r=PetSupportAt(&b,-t);
    CHECK(fabs(l.patchCenter+r.patchCenter)<1e-7);
    CHECK(fabs(l.patchWidth-r.patchWidth)<1e-7);
    CHECK(fabs(l.lift-r.lift)<1e-7);
    double bottom=2;
    for(int x=0;x<100;x++){
        double y=(50-(79+x/5)-.5)/100.-(.5/.85-.5);
        bottom=MIN(bottom,(x-49.5)/100.*sin(t*M_PI/180)+y*cos(t*M_PI/180));
    }
    CHECK(fabs(bottom+l.lift+.5/.85)<.001);
 }
 double slabRise=PetSupportAt(&slab,15).lift-PetSupportAt(&slab,0).lift;
 double ballRise=PetSupportAt(&ball,15).lift-PetSupportAt(&ball,0).lift;
 CHECK(slabRise>.10 && fabs(ballRise)<.015);
 PebblePetBody still={NSMakePoint(-900,30),NSZeroPoint,YES},landed=still;
 PetRoll roll=PetRollStep((PetRoll){0,0},&a,140,(PebblePetBody){NSMakePoint(-900,32),NSMakePoint(0,-520),NO},&landed,visible,.03);
 CHECK(roll.speed>0);
 BOOL overshoot=NO;
 for(int i=0;i<120;i++){
    roll=PetRollStep(roll,&a,140,still,&landed,visible,1./30);
    CHECK(fabs(roll.angle)<=PetRollLimit);
    if(roll.angle>a.rest)overshoot=YES;
 }
 CHECK(overshoot && roll.angle==a.rest && roll.speed==0);
 PebblePetBody moving={still.position,NSMakePoint(200,0),NO},sliding=moving;
 sliding.position.x+=6;
 PetRoll rock=PetRollStep((PetRoll){0},&slab,140,moving,&sliding,visible,.03);
 PetRoll sphere=PetRollStep((PetRoll){0},&ball,140,moving,&sliding,visible,.03);
 CHECK(rock.angle<sphere.angle && sphere.angle<0);
 PebblePetBody incoming={NSMakePoint(-201,130),NSMakePoint(500,0),NO};
 PebblePetBody direct=PebblePetAdvance(incoming,visible,size,.03),glancing=direct;
 PetRoll centered=PetRollStep((PetRoll){0},&slab,140,incoming,&direct,visible,.03);
 PetRoll eccentric=PetRollStep((PetRoll){0},&a,140,incoming,&glancing,visible,.03);
 CHECK(fabs(centered.speed)<.01 && fabs(eccentric.speed)>1 && fabs(glancing.velocity.x)<fabs(direct.velocity.x));
 PetProjection low=PetShadowAt(0,120),raisedShadow=PetShadowAt(100,120);
 CHECK(low.opacity==1 && raisedShadow.opacity<low.opacity && raisedShadow.spread>low.spread && PetShadowAt(500,120).opacity==0);
 NSRect bad=NSMakeRect(NAN,INFINITY,200,210),fixed=PebblePetConstrainFrame(bad,visible);
 CHECK(isfinite(fixed.origin.x)&&isfinite(fixed.origin.y));CHECK(NSContainsRect(visible,fixed));
 PebblePetBody body={NSMakePoint(-1000,700),NSMakePoint(900,700),NO};BOOL bounced=NO;
 for(int i=0;i<1200;i++){
   double previous=body.velocity.y;body=PebblePetAdvance(body,visible,size,1.0/30);
   CHECK(NSContainsRect(visible,(NSRect){body.position,size}));
   CHECK(isfinite(body.velocity.x)&&isfinite(body.velocity.y));
   if(previous<0&&body.velocity.y>0)bounced=YES;
 }
 CHECK(bounced&&body.resting);CHECK(body.position.y==30);CHECK(body.velocity.x==0&&body.velocity.y==0);
 body=(PebblePetBody){NSMakePoint(-1920,50),NSMakePoint(-900,-1000),NO};
 body=PebblePetAdvance(body,visible,size,1000);CHECK(body.position.x>=-1920);CHECK(body.velocity.x>=0);
 body.velocity=NSMakePoint(NAN,INFINITY);body=PebblePetAdvance(body,visible,size,NAN);
 CHECK(isfinite(body.velocity.x)&&isfinite(body.position.y));
 for(int i=0;i<10000;i++){
   body=(PebblePetBody){NSMakePoint((int)arc4random_uniform(6000)-4000,(int)arc4random_uniform(3000)-1000),NSMakePoint((int)arc4random_uniform(8000)-4000,(int)arc4random_uniform(8000)-4000),NO};
   body=PebblePetAdvance(body,visible,size,.033);CHECK(NSContainsRect(visible,(NSRect){body.position,size}));
 }
 for(id corrupt in @[[NSNull null],@[],@"bad",@{@"x":@"wrong"},@{@"x":@(NAN)},@{@"display":@"missing",@"x":@100}]){
   NSRect frame=PebblePetRestoreFrame(corrupt,NSScreen.screens,size);CHECK(isfinite(frame.origin.x)&&isfinite(frame.origin.y));
   if(NSScreen.screens.count){BOOL contained=NO;for(NSScreen *screen in NSScreen.screens)if(NSContainsRect(screen.visibleFrame,frame))contained=YES;CHECK(contained);}
 }
 for(NSScreen *screen in NSScreen.screens){NSRect a=PebblePetConstrainFrame(NSMakeRect(NSMinX(screen.visibleFrame)+55,NSMinY(screen.visibleFrame),200,210),screen.visibleFrame);
   NSDictionary *saved=PebblePetPlacement(a,screen);NSRect b=PebblePetRestoreFrame(saved,NSScreen.screens,size);CHECK(fabs(a.origin.x-b.origin.x)<.01);CHECK(a.origin.y==b.origin.y);}
 CHECK(NSEqualSizes(PebblePetRestoreFrame(nil,@[],size).size,size));

 CHECK(PebblePetShouldSkip(NSMakePoint(600,100)));CHECK(PebblePetShouldSkip(NSMakePoint(-600,-100)));
 CHECK(!PebblePetShouldSkip(NSMakePoint(200,0)));CHECK(!PebblePetShouldSkip(NSMakePoint(600,500)));
 CHECK(!PebblePetShouldSkip(NSMakePoint(NAN,0)));
 NSRect water=NSMakeRect(-3200,30,6400,1600);
 NSSize small=NSMakeSize(160,164), large=NSMakeSize(252,256);
 NSPoint gesture=NSMakePoint(800,120);
 NSPoint light=PebblePetThrowVelocity(gesture,small),heavy=PebblePetThrowVelocity(gesture,large);
 CHECK(light.x>heavy.x && light.y>heavy.y && heavy.x<gesture.x);
 PebblePetBody falling={NSMakePoint(-2000,32),NSMakePoint(200,-450),NO};
 PebblePetBody lightImpact=PebblePetAdvance(falling,water,small,.016);
 PebblePetBody heavyImpact=PebblePetAdvance(falling,water,large,.016);
 CHECK(lightImpact.velocity.y>heavyImpact.velocity.y && fabs(heavyImpact.velocity.x)<fabs(lightImpact.velocity.x));
 PebblePetSkip lightSkip=PebblePetBeginSkip(falling,water,small,5);
 PebblePetSkip heavySkip=PebblePetBeginSkip(falling,water,large,5);
 CHECK(fabs(lightSkip.body.velocity.x)>fabs(heavySkip.body.velocity.x));
 for(NSNumber *limit in @[@3,@5,@7]){
   PebblePetSkip skip=PebblePetBeginSkip((PebblePetBody){NSMakePoint(-2600,330),NSMakePoint(900,0),NO},water,size,limit.unsignedIntegerValue);
   NSUInteger last=0;double firstX=skip.body.position.x;
   for(int i=0;i<1000 && skip.active;i++){
     skip=PebblePetAdvanceSkip(skip,water,size,1.0/60);
     CHECK(NSContainsRect(water,(NSRect){skip.body.position,size}));
     CHECK(skip.bounces>=last&&skip.bounces<=limit.unsignedIntegerValue);last=skip.bounces;
     CHECK(skip.body.position.y>=skip.waterline-.01);
     if(skip.sliding)CHECK(skip.body.position.y==skip.waterline && skip.body.velocity.y==0);
   }
   CHECK(!skip.active && skip.bounces==limit.unsignedIntegerValue);CHECK(skip.body.position.x-firstX>200);
   CHECK(skip.sliding && skip.body.resting && skip.body.position.y==NSMinY(water));
   body=skip.body;for(int i=0;i<1000;i++)body=PebblePetAdvance(body,water,size,.033);
   CHECK(body.resting&&body.position.y==NSMinY(water));
 }
 // Same wall-clock time, including fractional frames across water contacts.
 PebblePetSkip slow=PebblePetBeginSkip((PebblePetBody){NSMakePoint(-1700,30),NSMakePoint(780,0),NO},water,size,7);
 PebblePetSkip fast=slow;
 for(int i=0;i<30 && slow.active && fast.active;i++){
    slow=PebblePetAdvanceSkip(slow,water,size,1./30);
    for(int j=0;j<2;j++)fast=PebblePetAdvanceSkip(fast,water,size,1./60);
    CHECK(slow.bounces==fast.bounces);
    if(slow.active && fast.active){
        CHECK(fabs(slow.body.position.x-fast.body.position.x)<.001);
        CHECK(fabs(slow.body.position.y-fast.body.position.y)<.001);
    }
 }
 CHECK(slow.bounces==7);
 PebblePetSkip high=PebblePetBeginSkip((PebblePetBody){NSMakePoint(-1700,330),NSMakePoint(500,-110),NO},water,size,3);
 CHECK(high.body.velocity.y==-110 && high.waterline==NSMinY(water));
 for(int i=0;i<500 && high.bounces==0;i++)high=PebblePetAdvanceSkip(high,water,size,.016);
 CHECK(high.bounces==1 && high.impactPosition.y==NSMinY(water) && high.impactPosition.x>-1530);
 PebblePetSkip edge=PebblePetBeginSkip((PebblePetBody){NSMakePoint(NSMaxX(visible)-size.width,100),NSMakePoint(900,0),NO},visible,size,5);
 edge=PebblePetAdvanceSkip(edge,visible,size,.05);CHECK(!edge.active&&edge.bounces==0);
 for(NSValue *point in @[[NSValue valueWithPoint:NSMakePoint(-1920,30)],[NSValue valueWithPoint:NSMakePoint(-220,870)]]){
   NSRect bubble=PebblePetBubbleFrame((NSRect){point.pointValue,size},visible,NSMakeSize(240,100));
   CHECK(NSContainsRect(visible,bubble));
 }
 NSLog(@"Skipping: 3/5/7 diminishing hops, gesture gate, virtual waterline, edges, settling and bubble bounds verified.");
 NSLog(@"Pet gravity, bounded throws, rebound/settle, negative display coordinates, malformed placement, restore and 10000 random bounds verified.");
}return 0;}
'''
with TemporaryDirectory(prefix='pebble-pet-test-') as tmp:
    root=Path(tmp);(root/'test.m').write_text(source)
    subprocess.run(['clang','-fobjc-arc','-framework','AppKit','-I',str(work),str(work/'PebblePetPhysics.m'),str(root/'test.m'),'-o',str(root/'test')],check=True)
    subprocess.run([str(root/'test')],check=True)
