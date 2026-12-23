#import <AudioToolbox/AudioToolbox.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// STIME v3 H.264 SEI timing NAL (without Annex-B start code), byte-compatible with frame_timing.py.
FOUNDATION_EXPORT NSData *SDTimingNAL(uint64_t ntpMs, uint64_t elapsedUs);

/// Injects an Annex-B STIME v3 SEI timing NAL before the first VCL NAL unit (type 1..5).
/// Returns nil if no VCL NAL is present.
FOUNDATION_EXPORT NSData *_Nullable SDInjectTimingNAL(NSData *annexB, uint64_t ntpMs, uint64_t elapsedUs);

@interface SDFrameStamp : NSObject
@property(nonatomic, readonly) uint64_t captureMs;
@property(nonatomic, readonly) uint64_t elapsedUs;
@property(nonatomic, readonly) NSInteger width;
@property(nonatomic, readonly) NSInteger height;
@end

@interface SDFrameIndex : NSObject
@property(nonatomic, readonly) NSInteger count;
@property(nonatomic, readonly) uint64_t startNs;
- (void)invalidate;
- (SDFrameStamp *)recordWidth:(NSInteger)width height:(NSInteger)height;
- (nullable SDFrameStamp *)lookupCaptureMs:(uint64_t)captureMs;
@end

@protocol SDWebRTCPeerDelegate <NSObject>
- (void)webrtcDidOpenDataChannel;
- (void)webrtcDidReceiveMessage:(NSString *)text;
- (void)webrtcDidCloseDataChannel;
- (void)webrtcDidChangeConnectionState:(NSInteger)state;
@end

@interface SDWebRTCPeer : NSObject
@property(nonatomic, readonly) SDFrameIndex *frames;
@property(nonatomic, weak, nullable) id<SDWebRTCPeerDelegate> delegate;
@property(nonatomic, readonly) BOOL isChannelOpen;
@property(nonatomic, readonly) uint64_t bufferedAmount;

+ (BOOL)isAvailable;
- (nullable instancetype)initWithStunURL:(NSString *)stunURL;

- (void)createOfferWithCompletion:(void (^)(NSString *_Nullable sdp, NSError *_Nullable error))completion;
- (void)waitForICEGatheringWithTimeout:(NSTimeInterval)timeout completion:(void (^)(NSString *_Nullable sdp))completion;
- (void)setRemoteAnswerSDP:(NSString *)sdp completion:(void (^)(NSError *_Nullable error))completion;

- (void)pushPixelBuffer:(CVPixelBufferRef)pixelBuffer timestampNs:(int64_t)timestampNs;
- (void)pushAudioPCM:(NSData *)pcm24kMonoInt16;
- (void)clearAudio;
- (void)requestEncoderRecovery;
- (BOOL)sendText:(NSString *)text;
- (void)pollRTTWithCompletion:(void (^)(NSNumber *_Nullable rttMs))completion;
- (void)close;
@end

NS_ASSUME_NONNULL_END
