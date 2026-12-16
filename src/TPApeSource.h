#import "TPEngines.h"

@interface TPApeSource : NSObject <TPPCMSource> {
@private
    void *_decoder;
    int _channels;
    double _sampleRate;
    long long _totalFrames;
}
@end
