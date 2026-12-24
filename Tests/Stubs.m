#import "Stubs.h"

NSMutableArray<NSString *> *StubEvents;
dispatch_block_t StubUserTouch;
NSString *StubSiriText;
void (^StubSiriAudio)(AVAudioBuffer *);
void (^StubSiriFinish)(NSError *, BOOL);

__attribute__((constructor)) static void setUp(void) { StubEvents = [NSMutableArray new]; }
static void record(NSString *event) { [StubEvents addObject:event]; }

void SVSendTouch(SVTouchPhase phase, double nx, double ny) {
  record([NSString stringWithFormat:@"%@ %.2f,%.2f", @[@"down", @"move", @"up"][phase], nx, ny]);
}
void SVSendKey(uint32_t usage, BOOL down) { record([NSString stringWithFormat:@"key%@%02X", down ? @"+" : @"-", usage]); }
void SVPressHome(void) { record(@"home"); }
void SVOpenAppSwitcher(void) { record(@"switcher"); }
void SVStartTouchMonitor(dispatch_block_t onTouch) { StubUserTouch = onTouch; }
void SVStopTouchMonitor(void) { StubUserTouch = nil; }
UIWindow *SVCreateSystemOverlayWindow(CGRect frame, double level) { return [[UIWindow alloc] initWithFrame:frame]; }
unsigned int SVRegisterSystemOverlayWindow(UIWindow *window, double level) { return 0; }
void SVUnregisterSystemOverlayWindow(unsigned int contextId) {}

@implementation SDFrameStamp
@end

@implementation SDFrameIndex
- (NSInteger)count { return 1; }
- (SDFrameStamp *)lookupCaptureMs:(uint64_t)ms { return ms > 1 ? [SDFrameStamp new] : nil; }  // 1 stands for a forgotten frame
@end

@implementation SDWebRTCPeer
+ (BOOL)isAvailable { return YES; }
- (instancetype)initWithStunURL:(NSString *)url { _frames = [SDFrameIndex new]; return [super init]; }
- (BOOL)isChannelOpen { return YES; }
- (BOOL)sendText:(NSString *)text { record(text); return YES; }
- (void)createOfferWithCompletion:(void (^)(NSString *, NSError *))completion {}
- (void)waitForICEGatheringWithTimeout:(NSTimeInterval)timeout completion:(void (^)(NSString *))completion {}
- (void)setRemoteAnswerSDP:(NSString *)sdp completion:(void (^)(NSError *))completion {}
- (void)pushPixelBuffer:(CVPixelBufferRef)buffer timestampNs:(int64_t)ns {}
- (void)pushAudioPCM:(NSData *)pcm {}
- (void)clearAudio {}
- (void)requestEncoderRecovery {}
- (void)pollRTTWithCompletion:(void (^)(NSNumber *))completion {}
- (void)close {}
@end

@implementation SVSiriSpeech
- (instancetype)initWithText:(NSString *)text language:(NSString *)language onAudio:(void (^)(AVAudioBuffer *))onAudio onFinish:(void (^)(NSError *, BOOL))onFinish {
  StubSiriText = text;
  StubSiriAudio = onAudio;
  StubSiriFinish = onFinish;
  return [super init];
}
- (void)cancel {}
@end
