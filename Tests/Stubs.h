#import "../Sources/DeviceSPI.h"
#import "../Sources/WebRTCShim.h"
#import "../Sources/SiriVoice.h"

NS_ASSUME_NONNULL_BEGIN
/// Every touch, key press and outgoing message, in the order the app produced them.
extern NSMutableArray<NSString *> *StubEvents;
extern dispatch_block_t _Nullable StubUserTouch;
/// The latest sentence handed to Siri, waiting for the test to play the speech service.
extern NSString *_Nullable StubSiriText;
extern void (^_Nullable StubSiriAudio)(AVAudioBuffer *);
extern void (^_Nullable StubSiriFinish)(NSError *_Nullable, BOOL cached);
NS_ASSUME_NONNULL_END
