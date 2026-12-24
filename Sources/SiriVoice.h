#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// One sentence in the voice Siri is set to use, from the system's own speech service (private, checked on iOS 16).
/// It is always synthesized on the device, and the copy the service keeps on disk is removed while it is being written.
@interface SVSiriSpeech : NSObject
/// Audio arrives in pieces while the rest is still being synthesized. Everything is called on the main queue.
/// Finishes with an error straight away when Siri has no voice installed for `language`. `cached` tells that the
/// service's copy of this sentence could not be found or removed.
- (instancetype)initWithText:(NSString *)text
                    language:(NSString *)language
                     onAudio:(void (^)(AVAudioBuffer *audio))onAudio
                    onFinish:(void (^)(NSError *_Nullable error, BOOL cached))onFinish;
/// Stops synthesis. Nothing is called back afterwards.
- (void)cancel;
@end

NS_ASSUME_NONNULL_END
