#import <AVFoundation/AVFoundation.h>

/// Read-only observations. Never configures or activates an audio session.
NS_ASSUME_NONNULL_BEGIN

@interface BakaAudioDiagnostics : NSObject
- (NSDictionary *)snapshot:(nullable AVQueuePlayer *)player;
+ (NSDictionary *)formatFacts:(NSArray *)descriptions;
- (void)reset;
- (void)recordError:(nullable NSError *)error;
@end

NS_ASSUME_NONNULL_END
