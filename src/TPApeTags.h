#import <Foundation/Foundation.h>

@class TPID3Info;

#ifdef __cplusplus
extern "C" {
#endif

TPID3Info *TPApeReadTagsForPath(NSString *path);
NSData *TPApeReadArtworkForPath(NSString *path);

#ifdef __cplusplus
}
#endif
