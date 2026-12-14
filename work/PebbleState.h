#import <Foundation/Foundation.h>
static const char *const PebbleFinishKeys[] = {"raw","matte","river","quartz","volcanic","wet"};
#define PebbleFinishCount (sizeof(PebbleFinishKeys)/sizeof(PebbleFinishKeys[0]))
NSDictionary *PebbleNormalizeStone(id value, NSArray<NSString *> *textures);
NSDictionary *PebbleNormalizeHistory(id value, NSArray<NSString *> *textures);
NSDictionary *PebbleNormalizeHistories(id value, NSArray<NSString *> *textures);
NSArray *PebbleNormalizeFavorites(id value, NSArray<NSString *> *textures);
NSDictionary *PebbleFavoriteIdentity(NSDictionary *stone);
NSDictionary *PebbleStoneIdentity(NSDictionary *stone);
NSArray<NSNumber *> *PebbleTargetDisplays(NSArray<NSNumber *> *connected, NSNumber *selected, BOOL allWhenUnselected);
