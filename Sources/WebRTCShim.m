#import "WebRTCShim.h"
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <objc/runtime.h>
#import <os/log.h>

// MARK: - Timing helpers (STIME v3, matching skydive/frame_timing.py byte-for-byte)

static const uint8_t kSTimeHeader[17] = {
    0x05, 0x28, 0x76, 0x8b, 0xb5, 0x8b, 0x6d, 0x65, 0x47,
    0x3f, 0xa6, 0x8d, 0x53, 0x54, 0x49, 0x4d, 0x45,
};
static const uint64_t kNTPOffsetMs = 2208988800000ULL;

static uint64_t SDNowMonotonicNs(void) {
  static mach_timebase_info_data_t info;
  if (info.denom == 0) mach_timebase_info(&info);
  uint64_t t = mach_absolute_time();
  return (uint64_t)((__uint128_t)t * info.numer / info.denom);
}

static uint64_t SDNowEpochMs(void) {
  return (uint64_t)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

NSData *SDTimingNAL(uint64_t ntpMs, uint64_t elapsedUs) {
  uint64_t seconds = ntpMs / 1000ULL;
  uint64_t ms = ntpMs % 1000ULL;
  uint64_t fraction = ((ms << 32) + 999ULL) / 1000ULL;
  uint64_t flags = (1ULL << 63);

  uint8_t raw[18 + 24];
  memcpy(raw, kSTimeHeader, 17);
  raw[17] = 0x03; // version 3
  uint32_t s32 = CFSwapInt32HostToBig((uint32_t)(seconds & 0xFFFFFFFFULL));
  uint32_t f32 = CFSwapInt32HostToBig((uint32_t)(fraction & 0xFFFFFFFFULL));
  uint64_t e64 = CFSwapInt64HostToBig(elapsedUs);
  uint64_t fl64 = CFSwapInt64HostToBig(flags);
  memcpy(raw + 18, &s32, 4);
  memcpy(raw + 22, &f32, 4);
  memcpy(raw + 26, &e64, 8);
  memcpy(raw + 34, &fl64, 8);

  NSMutableData *nal = [NSMutableData dataWithCapacity:sizeof(raw) + 12];
  uint8_t nalType = 6; // SEI
  [nal appendBytes:&nalType length:1];
  int zeros = 0;
  for (size_t i = 0; i < sizeof(raw); i++) {
    uint8_t b = raw[i];
    if (zeros == 2 && b <= 3) {
      uint8_t epb = 3;
      [nal appendBytes:&epb length:1];
      zeros = 0;
    }
    [nal appendBytes:&b length:1];
    zeros = (b == 0) ? (zeros + 1) : 0;
  }
  uint8_t tail = 0x80;
  [nal appendBytes:&tail length:1];
  return nal;
}

static BOOL SDFindStartCode(const uint8_t *bytes, size_t len, size_t from, size_t *outPos, size_t *outSize) {
  for (size_t i = from; i + 3 <= len; i++) {
    if (bytes[i] == 0 && bytes[i + 1] == 0) {
      if (bytes[i + 2] == 1) {
        *outPos = i;
        *outSize = 3;
        return YES;
      }
      if (i + 3 < len && bytes[i + 2] == 0 && bytes[i + 3] == 1) {
        *outPos = i;
        *outSize = 4;
        return YES;
      }
    }
  }
  return NO;
}

NSData *_Nullable SDInjectTimingNAL(NSData *annexB, uint64_t ntpMs, uint64_t elapsedUs) {
  const uint8_t *bytes = annexB.bytes;
  size_t len = annexB.length;
  size_t pos = 0, scSize = 0;
  while (SDFindStartCode(bytes, len, pos, &pos, &scSize)) {
    size_t nalStart = pos + scSize;
    if (nalStart >= len) break;
    uint8_t type = bytes[nalStart] & 0x1F;
    if (type >= 1 && type <= 5) {
      static const uint8_t startCode4[4] = {0, 0, 0, 1};
      NSData *sei = SDTimingNAL(ntpMs, elapsedUs);
      NSMutableData *out = [NSMutableData dataWithCapacity:len + 4 + sei.length];
      [out appendBytes:bytes length:pos];
      [out appendBytes:startCode4 length:4];
      [out appendData:sei];
      [out appendBytes:bytes + pos length:len - pos];
      return out;
    }
    pos = nalStart + 1;
  }
  return nil;
}

// MARK: - SDFrameIndex

@implementation SDFrameStamp
- (instancetype)initWithCaptureMs:(uint64_t)c elapsedUs:(uint64_t)e width:(NSInteger)w height:(NSInteger)h {
  if ((self = [super init])) {
    _captureMs = c;
    _elapsedUs = e;
    _width = w;
    _height = h;
  }
  return self;
}
@end

@implementation SDFrameIndex {
  NSLock *_lock;
  uint64_t _startNs;
  uint64_t _ntpBaseMs;
  uint64_t _lastMs;
  NSInteger _count;
  NSMutableArray<SDFrameStamp *> *_recent;
}
- (instancetype)init {
  if ((self = [super init])) {
    _lock = [NSLock new];
    _startNs = SDNowMonotonicNs();
    _ntpBaseMs = SDNowEpochMs() + kNTPOffsetMs;
    _recent = [NSMutableArray arrayWithCapacity:64];
  }
  return self;
}
- (uint64_t)startNs { return _startNs; }
- (NSInteger)count {
  [_lock lock];
  NSInteger c = _count;
  [_lock unlock];
  return c;
}
- (void)invalidate {
  [_lock lock];
  [_recent removeAllObjects];
  [_lock unlock];
}
- (SDFrameStamp *)recordWidth:(NSInteger)width height:(NSInteger)height {
  [_lock lock];
  uint64_t now = SDNowMonotonicNs();
  uint64_t elapsedUs = (now >= _startNs) ? (now - _startNs) / 1000ULL : 0;
  uint64_t candidate = _ntpBaseMs + elapsedUs / 1000ULL;
  uint64_t stampMs = (_lastMs + 1ULL > candidate) ? (_lastMs + 1ULL) : candidate;
  _lastMs = stampMs;
  _count += 1;
  SDFrameStamp *stamp = [[SDFrameStamp alloc] initWithCaptureMs:stampMs elapsedUs:elapsedUs width:width height:height];
  if (_recent.count >= 64) [_recent removeObjectAtIndex:0];
  [_recent addObject:stamp];
  [_lock unlock];
  return stamp;
}
- (nullable SDFrameStamp *)lookupCaptureMs:(uint64_t)captureMs {
  [_lock lock];
  SDFrameStamp *found = nil;
  for (NSInteger i = (NSInteger)_recent.count - 1; i >= 0; i--) {
    if (_recent[i].captureMs == captureMs) {
      found = _recent[i];
      break;
    }
  }
  [_lock unlock];
  return found;
}
@end

// MARK: - Minimal LiveKitWebRTC runtime declarations (loaded from @rpath/LiveKitWebRTC.framework)

typedef NS_ENUM(NSInteger, SDSdpType) {
  SDSdpTypeOffer = 0,
  SDSdpTypePrAnswer = 1,
  SDSdpTypeAnswer = 2,
  SDSdpTypeRollback = 3,
};

@interface LKRTCIceServer : NSObject
- (instancetype)initWithURLStrings:(NSArray<NSString *> *)urlStrings;
@end

@interface LKRTCConfiguration : NSObject
@property(nonatomic, copy) NSArray<LKRTCIceServer *> *iceServers;
@property(nonatomic) NSInteger bundlePolicy;   // 2 = maxBundle
@property(nonatomic) NSInteger sdpSemantics;   // 1 = unifiedPlan
@end

@interface LKRTCMediaConstraints : NSObject
- (instancetype)initWithMandatoryConstraints:(nullable NSDictionary<NSString *, NSString *> *)mandatory
                         optionalConstraints:(nullable NSDictionary<NSString *, NSString *> *)optional;
@end

@interface LKRTCSessionDescription : NSObject
@property(nonatomic, readonly) SDSdpType type;
@property(nonatomic, readonly) NSString *sdp;
- (instancetype)initWithType:(SDSdpType)type sdp:(NSString *)sdp;
@end

@interface LKRTCDataBuffer : NSObject
@property(nonatomic, readonly) NSData *data;
@property(nonatomic, readonly) BOOL isBinary;
- (instancetype)initWithData:(NSData *)data isBinary:(BOOL)isBinary;
@end

@interface LKRTCDataChannelConfiguration : NSObject
@property(nonatomic) BOOL isOrdered;
@property(nonatomic) BOOL isNegotiated;
@property(nonatomic) int channelId;
@end

@protocol LKRTCDataChannelDelegate <NSObject>
- (void)dataChannelDidChangeState:(id)dataChannel;
- (void)dataChannel:(id)dataChannel didReceiveMessageWithBuffer:(LKRTCDataBuffer *)buffer;
@end

@interface LKRTCDataChannel : NSObject
@property(nonatomic, weak, nullable) id<LKRTCDataChannelDelegate> delegate;
@property(nonatomic, readonly) NSInteger readyState; // 1 = open
@property(nonatomic, readonly) uint64_t bufferedAmount;
- (BOOL)sendData:(LKRTCDataBuffer *)data;
- (void)close;
@end

@interface LKRTCVideoCodecInfo : NSObject
@property(nonatomic, readonly) NSString *name;
- (instancetype)initWithName:(NSString *)name;
@end

@interface LKRTCEncodedImage : NSObject
@property(nonatomic, strong) NSData *buffer;
@property(nonatomic) int32_t encodedWidth;
@property(nonatomic) int32_t encodedHeight;
@end

@protocol LKRTCCodecSpecificInfo <NSObject>
@end

@interface LKRTCVideoEncoderSettings : NSObject
@property(nonatomic) uint16_t width;
@property(nonatomic) uint16_t height;
@property(nonatomic) unsigned int startBitrate;
@property(nonatomic) unsigned int maxBitrate;
@property(nonatomic) unsigned int minBitrate;
@property(nonatomic) uint32_t maxFramerate;
@property(nonatomic) NSUInteger mode;
@end

typedef BOOL (^SDRTCEncoderCallback)(LKRTCEncodedImage *frame, id<LKRTCCodecSpecificInfo> info);

@protocol LKRTCVideoEncoder <NSObject>
- (void)setCallback:(SDRTCEncoderCallback)callback;
- (NSInteger)startEncodeWithSettings:(LKRTCVideoEncoderSettings *)settings numberOfCores:(int)numberOfCores;
- (NSInteger)releaseEncoder;
- (NSInteger)encode:(id)frame codecSpecificInfo:(nullable id<LKRTCCodecSpecificInfo>)info frameTypes:(NSArray<NSNumber *> *)frameTypes;
- (int)setBitrate:(uint32_t)bitrateKbit framerate:(uint32_t)framerate;
- (NSString *)implementationName;
- (nullable id)scalingSettings;
@optional
@property(nonatomic, readonly) NSInteger resolutionAlignment;
@property(nonatomic, readonly) BOOL applyAlignmentToAllSimulcastLayers;
@property(nonatomic, readonly) BOOL supportsNativeHandle;
@end

@protocol LKRTCVideoEncoderFactory <NSObject>
- (nullable id<LKRTCVideoEncoder>)createEncoder:(LKRTCVideoCodecInfo *)info;
- (NSArray<LKRTCVideoCodecInfo *> *)supportedCodecs;
@end

@interface LKRTCVideoEncoderFactoryH264 : NSObject <LKRTCVideoEncoderFactory>
@end

@interface LKRTCVideoDecoderFactoryH264 : NSObject
@end

@interface LKRTCCVPixelBuffer : NSObject
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)pixelBuffer;
@end

@interface LKRTCVideoFrame : NSObject
- (instancetype)initWithBuffer:(id)buffer rotation:(NSInteger)rotation timeStampNs:(int64_t)timeStampNs;
@end

@interface LKRTCVideoSource : NSObject
- (void)capturer:(id)capturer didCaptureVideoFrame:(LKRTCVideoFrame *)frame;
@end

@interface LKRTCPeerConnection : NSObject
@property(nonatomic, readonly, nullable) LKRTCSessionDescription *localDescription;
- (nullable LKRTCDataChannel *)dataChannelForLabel:(NSString *)label configuration:(LKRTCDataChannelConfiguration *)config;
- (id)addTrack:(id)track streamIds:(NSArray<NSString *> *)streamIds;
- (void)offerForConstraints:(LKRTCMediaConstraints *)constraints completionHandler:(void (^)(LKRTCSessionDescription *_Nullable sdp, NSError *_Nullable error))completion;
- (void)setLocalDescription:(LKRTCSessionDescription *)sdp completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)setRemoteDescription:(LKRTCSessionDescription *)sdp completionHandler:(void (^)(NSError *_Nullable error))completion;
- (BOOL)setBweMinBitrateBps:(nullable NSNumber *)minBitrateBps
          currentBitrateBps:(nullable NSNumber *)currentBitrateBps
              maxBitrateBps:(nullable NSNumber *)maxBitrateBps;
- (void)statisticsWithCompletionHandler:(void (^)(id report))completion;
- (void)close;
@end

typedef OSStatus (^SDAudioInputBlock)(AudioUnitRenderActionFlags *ioActionFlags,
                                      const AudioTimeStamp *inTimeStamp,
                                      NSInteger busNumber,
                                      UInt32 inNumberFrames,
                                      AudioBufferList *ioData);
typedef OSStatus (^SDDeliverRecordedBlock)(AudioUnitRenderActionFlags *ioActionFlags,
                                           const AudioTimeStamp *inTimeStamp,
                                           NSInteger busNumber,
                                           UInt32 inNumberFrames,
                                           AudioBufferList *ioData,
                                           void *renderContext,
                                           SDAudioInputBlock inputBlock);
typedef OSStatus (^SDGetPlayoutBlock)(AudioUnitRenderActionFlags *ioActionFlags,
                                      const AudioTimeStamp *inTimeStamp,
                                      NSInteger busNumber,
                                      UInt32 inNumberFrames,
                                      AudioBufferList *ioData);

@protocol LKRTCAudioDeviceDelegate <NSObject>
- (void)notifyAudioInputParametersChange;
- (void)notifyAudioOutputParametersChange;
- (void)notifyAudioInputInterrupted;
- (void)notifyAudioOutputInterrupted;
- (void)dispatchAsync:(dispatch_block_t)block;
- (void)dispatchSync:(dispatch_block_t)block;
- (SDDeliverRecordedBlock)deliverRecordedData;
- (SDGetPlayoutBlock)getPlayoutData;
- (double)preferredInputSampleRate;
- (double)preferredInputIOBufferDuration;
- (double)preferredOutputSampleRate;
- (double)preferredOutputIOBufferDuration;
@end

@interface LKRTCPeerConnectionFactory : NSObject
- (instancetype)initWithEncoderFactory:(nullable id<LKRTCVideoEncoderFactory>)encoderFactory
                        decoderFactory:(nullable id)decoderFactory
                           audioDevice:(nullable id)audioDevice;
- (LKRTCVideoSource *)videoSourceForScreenCast:(BOOL)forScreenCast;
- (id)videoTrackWithSource:(LKRTCVideoSource *)source trackId:(NSString *)trackId;
- (id)audioSourceWithConstraints:(nullable LKRTCMediaConstraints *)constraints;
- (id)audioTrackWithSource:(id)source trackId:(NSString *)trackId;
- (nullable LKRTCPeerConnection *)peerConnectionWithConfiguration:(LKRTCConfiguration *)configuration
                                                       constraints:(LKRTCMediaConstraints *)constraints
                                                          delegate:(nullable id)delegate;
@end

// MARK: - Timed H.264 Encoder wrapper

@interface SDTimedH264Encoder : NSObject <LKRTCVideoEncoder>
- (instancetype)initWithInner:(id<LKRTCVideoEncoder>)inner frames:(SDFrameIndex *)frames;
- (void)requestRecovery;
@end

@implementation SDTimedH264Encoder {
  id<LKRTCVideoEncoder> _inner;
  SDFrameIndex *_frames;
  LKRTCVideoEncoderSettings *_lastSettings;
  int _lastCores;
  int _encodeErrCount;
  uint64_t _encodeCalls;
  uint64_t _encodedCallbacks;
  uint32_t _bitrateCalls;
  uint32_t _lastBitrateKbit;
  uint32_t _lastFramerate;
  _Atomic BOOL _needsRestart;
  _Atomic BOOL _forceKeyFrame;
}
- (instancetype)initWithInner:(id<LKRTCVideoEncoder>)inner frames:(SDFrameIndex *)frames {
  if ((self = [super init])) {
    _inner = inner;
    _frames = frames;
  }
  return self;
}
- (void)requestRecovery {
  _needsRestart = YES;
  _forceKeyFrame = YES;
}
- (void)setCallback:(SDRTCEncoderCallback)callback {
  SDFrameIndex *frames = _frames;
  __weak SDTimedH264Encoder *weakSelf = self;
  [_inner setCallback:^BOOL(LKRTCEncodedImage *frame, id<LKRTCCodecSpecificInfo> info) {
    NSData *raw = frame.buffer;
    BOOL patchedOK = NO;
    if (raw.length > 0) {
      SDFrameStamp *stamp = [frames recordWidth:frame.encodedWidth height:frame.encodedHeight];
      NSData *patched = SDInjectTimingNAL(raw, stamp.captureMs, stamp.elapsedUs);
      if (patched != nil) {
        frame.buffer = patched;
        patchedOK = YES;
      }
    }
    BOOL cbRet = callback(frame, info);
    SDTimedH264Encoder *strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_encodedCallbacks++;
      if (strongSelf->_encodedCallbacks <= 3 || strongSelf->_encodedCallbacks % 25 == 0) {
        os_log(OS_LOG_DEFAULT, "[SkydiveiOS] H264_ENCODED n=%llu len=%lu patched=%d ret=%d",
               strongSelf->_encodedCallbacks, (unsigned long)raw.length, patchedOK ? 1 : 0, cbRet ? 1 : 0);
      }
    }
    return cbRet;
  }];
}
- (NSInteger)startEncodeWithSettings:(LKRTCVideoEncoderSettings *)settings numberOfCores:(int)numberOfCores {
  _lastSettings = settings;
  _lastCores = numberOfCores;
  _encodeErrCount = 0;
  _needsRestart = NO;
  _forceKeyFrame = YES;
  NSInteger rc = [_inner startEncodeWithSettings:settings numberOfCores:numberOfCores];
  os_log(OS_LOG_DEFAULT, "[SkydiveiOS] H264_START rc=%ld impl=%{public}@ %ux%u start=%u min=%u max=%u fps=%u mode=%lu cores=%d",
         (long)rc, [_inner implementationName],
         (unsigned)settings.width, (unsigned)settings.height,
         settings.startBitrate, settings.minBitrate, settings.maxBitrate,
         settings.maxFramerate, (unsigned long)settings.mode, numberOfCores);
  return rc;
}
- (NSInteger)releaseEncoder { return [_inner releaseEncoder]; }
- (NSInteger)encode:(id)frame codecSpecificInfo:(id<LKRTCCodecSpecificInfo>)info frameTypes:(NSArray<NSNumber *> *)frameTypes {
  _encodeCalls++;
  if (_needsRestart && _lastSettings) {
    _needsRestart = NO;
    [_inner releaseEncoder];
    NSInteger rrc = [_inner startEncodeWithSettings:_lastSettings numberOfCores:_lastCores];
    if (_lastBitrateKbit > 0) {
      [_inner setBitrate:_lastBitrateKbit framerate:MAX(1u, _lastFramerate)];
    }
    _forceKeyFrame = YES;
    os_log(OS_LOG_DEFAULT, "[SkydiveiOS] H264_RECOVER rc=%ld calls=%llu cb=%llu br=%u",
           (long)rrc, _encodeCalls, _encodedCallbacks, _lastBitrateKbit);
  }
  NSArray<NSNumber *> *effectiveTypes = frameTypes;
  if (_forceKeyFrame) {
    _forceKeyFrame = NO;
    effectiveTypes = @[@(3)]; // RTCFrameTypeVideoFrameKey
  }
  if (_encodeCalls <= 5 || _encodeCalls % 25 == 0) {
    os_log(OS_LOG_DEFAULT, "[SkydiveiOS] H264_ENCODE n=%llu types=%{public}@ cb=%llu",
           _encodeCalls, [effectiveTypes componentsJoinedByString:@","] ?: @"", _encodedCallbacks);
  }
  NSInteger rc = [_inner encode:frame codecSpecificInfo:info frameTypes:effectiveTypes];
  if (rc != 0) {
    _encodeErrCount++;
    if (_encodeErrCount == 1 || _encodeErrCount % 15 == 0) {
      os_log_error(OS_LOG_DEFAULT, "[SkydiveiOS] H264_ENCODE_ERR rc=%ld count=%d", (long)rc, _encodeErrCount);
    }
    if (_lastSettings && _encodeErrCount % 3 == 0) {
      _needsRestart = YES;
    }
  } else if (_encodeErrCount > 0) {
    _encodeErrCount = 0;
  }
  return rc;
}
- (int)setBitrate:(uint32_t)bitrateKbit framerate:(uint32_t)framerate {
  _bitrateCalls++;
  BOOL edge = (_bitrateCalls <= 5) || (bitrateKbit == 0) || (_lastBitrateKbit == 0 && bitrateKbit > 0);
  _lastBitrateKbit = bitrateKbit;
  _lastFramerate = framerate;
  if (edge) {
    os_log(OS_LOG_DEFAULT, "[SkydiveiOS] H264_BITRATE n=%u kbit=%u fps=%u", _bitrateCalls, bitrateKbit, framerate);
  }
  return [_inner setBitrate:bitrateKbit framerate:framerate];
}
- (NSString *)implementationName { return [_inner implementationName]; }
- (id)scalingSettings { return [_inner scalingSettings]; }
- (NSInteger)resolutionAlignment {
  return [_inner respondsToSelector:@selector(resolutionAlignment)] ? _inner.resolutionAlignment : 2;
}
- (BOOL)applyAlignmentToAllSimulcastLayers {
  return [_inner respondsToSelector:@selector(applyAlignmentToAllSimulcastLayers)] ? _inner.applyAlignmentToAllSimulcastLayers : NO;
}
- (BOOL)supportsNativeHandle {
  return [_inner respondsToSelector:@selector(supportsNativeHandle)] ? _inner.supportsNativeHandle : NO;
}
@end

@interface SDTimedH264EncoderFactory : NSObject <LKRTCVideoEncoderFactory>
- (instancetype)initWithFrames:(SDFrameIndex *)frames;
- (void)requestEncoderRecovery;
@end

@implementation SDTimedH264EncoderFactory {
  id<LKRTCVideoEncoderFactory> _inner;
  SDFrameIndex *_frames;
  __weak SDTimedH264Encoder *_currentEncoder;
}
- (instancetype)initWithFrames:(SDFrameIndex *)frames {
  if ((self = [super init])) {
    Class cls = NSClassFromString(@"LKRTCVideoEncoderFactoryH264");
    _inner = cls ? [cls new] : nil;
    _frames = frames;
  }
  return self;
}
- (void)requestEncoderRecovery {
  [_currentEncoder requestRecovery];
}
- (id<LKRTCVideoEncoder>)createEncoder:(LKRTCVideoCodecInfo *)info {
  id<LKRTCVideoEncoder> inner = [_inner createEncoder:info];
  os_log(OS_LOG_DEFAULT, "[SkydiveiOS] CREATE_ENC name=%{public}@ inner=%p", info ? [info valueForKey:@"name"] : @"nil", inner);
  if (!inner) return nil;
  SDTimedH264Encoder *wrapped = [[SDTimedH264Encoder alloc] initWithInner:inner frames:_frames];
  _currentEncoder = wrapped;
  return wrapped;
}
- (NSArray<LKRTCVideoCodecInfo *> *)supportedCodecs {
  NSArray *list = _inner ? [_inner supportedCodecs] : @[];
  os_log(OS_LOG_DEFAULT, "[SkydiveiOS] SUPPORTED_CODECS count=%lu", (unsigned long)list.count);
  return list;
}
@end

// MARK: - Custom 24 kHz mono Int16 virtual audio device (never opens mic hardware itself)

@interface SDCustomAudioDevice : NSObject
@property(nonatomic, readonly) double deviceInputSampleRate;
@property(nonatomic, readonly) double inputIOBufferDuration;
@property(nonatomic, readonly) NSInteger inputNumberOfChannels;
@property(nonatomic, readonly) double inputLatency;
@property(nonatomic, readonly) double deviceOutputSampleRate;
@property(nonatomic, readonly) double outputIOBufferDuration;
@property(nonatomic, readonly) NSInteger outputNumberOfChannels;
@property(nonatomic, readonly) double outputLatency;
@property(nonatomic, readonly) BOOL isInitialized;
@property(nonatomic, readonly) BOOL isPlayoutInitialized;
@property(nonatomic, readonly) BOOL isPlaying;
@property(nonatomic, readonly) BOOL isRecordingInitialized;
@property(nonatomic, readonly) BOOL isRecording;
- (void)pushPCM:(NSData *)data;
- (void)clearPCM;
- (void)shutdown;
@end

@implementation SDCustomAudioDevice {
  __weak id<LKRTCAudioDeviceDelegate> _delegate;
  dispatch_queue_t _queue;
  dispatch_source_t _timer;
  NSLock *_pcmLock;
  NSMutableData *_pcm;
  uint64_t _sampleTime;
  uint64_t _tickCount;
  uint64_t _nonZeroTicks;
  BOOL _initialized, _playoutInit, _playing, _recInit, _recording;
}
static const double kSampleRate = 24000.0;
static const UInt32 kFramesPerTick = 240; // 10 ms at 24 kHz
static const NSUInteger kMaxBufferedBytes = 24000 * 2; // 1 second cap

- (instancetype)init {
  if ((self = [super init])) {
    _queue = dispatch_queue_create("skydive.webrtc.audio", DISPATCH_QUEUE_SERIAL);
    _pcmLock = [NSLock new];
    _pcm = [NSMutableData dataWithCapacity:9600];
  }
  return self;
}
- (double)deviceInputSampleRate { return kSampleRate; }
- (double)inputIOBufferDuration { return 0.01; }
- (NSInteger)inputNumberOfChannels { return 1; }
- (double)inputLatency { return 0.01; }
- (double)deviceOutputSampleRate { return kSampleRate; }
- (double)outputIOBufferDuration { return 0.01; }
- (NSInteger)outputNumberOfChannels { return 1; }
- (double)outputLatency { return 0.01; }
- (BOOL)isInitialized { return _initialized; }
- (BOOL)isPlayoutInitialized { return _playoutInit; }
- (BOOL)isPlaying { return _playing; }
- (BOOL)isRecordingInitialized { return _recInit; }
- (BOOL)isRecording { return _recording; }

- (BOOL)initializeWithDelegate:(id<LKRTCAudioDeviceDelegate>)delegate {
  _delegate = delegate;
  _initialized = YES;
  return YES;
}
- (BOOL)terminateDevice {
  [self shutdown];
  _initialized = NO;
  return YES;
}
- (BOOL)initializePlayout { _playoutInit = YES; return YES; }
- (BOOL)startPlayout { _playing = YES; return YES; }
- (BOOL)stopPlayout { _playing = NO; return YES; }
- (BOOL)initializeRecording { _recInit = YES; return YES; }

- (BOOL)startRecording {
  if (_recording) return YES;
  _recording = YES;
  os_log(OS_LOG_DEFAULT, "[SkydiveiOS] AUDIO_DEV_START delegate=%p", _delegate);
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
  dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 10 * NSEC_PER_MSEC, 1 * NSEC_PER_MSEC);
  __weak SDCustomAudioDevice *weakSelf = self;
  dispatch_source_set_event_handler(timer, ^{
    [weakSelf tick];
  });
  _timer = timer;
  dispatch_resume(timer);
  return YES;
}

- (BOOL)stopRecording {
  _recording = NO;
  if (_timer) {
    dispatch_source_cancel(_timer);
    _timer = nil;
  }
  return YES;
}

- (void)shutdown {
  [self stopRecording];
  [self stopPlayout];
  [self clearPCM];
}

- (void)pushPCM:(NSData *)data {
  if (data.length == 0) return;
  [_pcmLock lock];
  [_pcm appendData:data];
  if (_pcm.length > kMaxBufferedBytes) {
    NSUInteger drop = _pcm.length - kMaxBufferedBytes;
    drop -= (drop % 2);
    [_pcm replaceBytesInRange:NSMakeRange(0, drop) withBytes:NULL length:0];
  }
  [_pcmLock unlock];
}

- (void)clearPCM {
  [_pcmLock lock];
  [_pcm setLength:0];
  [_pcmLock unlock];
}

- (void)tick {
  id<LKRTCAudioDeviceDelegate> delegate = _delegate;
  if (!_recording || !delegate) return;
  SDDeliverRecordedBlock deliver = [delegate deliverRecordedData];
  if (!deliver) return;

  const NSUInteger needBytes = kFramesPerTick * 2;
  uint8_t buf[kFramesPerTick * 2];
  [_pcmLock lock];
  NSUInteger avail = MIN(_pcm.length, needBytes);
  if (avail > 0) {
    memcpy(buf, _pcm.bytes, avail);
    [_pcm replaceBytesInRange:NSMakeRange(0, avail) withBytes:NULL length:0];
  }
  [_pcmLock unlock];
  if (avail < needBytes) {
    memset(buf + avail, 0, needBytes - avail);
  }
  _tickCount++;
  int16_t peak = 0;
  const int16_t *samples = (const int16_t *)buf;
  for (UInt32 i = 0; i < kFramesPerTick; i++) {
    int16_t v = samples[i];
    if (v < 0) v = (v == INT16_MIN) ? INT16_MAX : (int16_t)(-v);
    if (v > peak) peak = v;
  }
  if (peak > 20) _nonZeroTicks++;

  AudioUnitRenderActionFlags flags = 0;
  AudioTimeStamp ts;
  memset(&ts, 0, sizeof(ts));
  ts.mSampleTime = (Float64)_sampleTime;
  ts.mFlags = kAudioTimeStampSampleTimeValid;
  _sampleTime += kFramesPerTick;

  __block const uint8_t *ptr = buf;
  SDAudioInputBlock inputBlock = ^OSStatus(AudioUnitRenderActionFlags *ioFlags,
                                           const AudioTimeStamp *inTS,
                                           NSInteger bus,
                                           UInt32 inFrames,
                                           AudioBufferList *ioData) {
    if (!ioData || ioData->mNumberBuffers < 1 || !ioData->mBuffers[0].mData) return noErr;
    UInt32 copyBytes = MIN(ioData->mBuffers[0].mDataByteSize, inFrames * 2);
    copyBytes = MIN(copyBytes, (UInt32)needBytes);
    memcpy(ioData->mBuffers[0].mData, ptr, copyBytes);
    ioData->mBuffers[0].mDataByteSize = copyBytes;
    return noErr;
  };
  OSStatus rc = deliver(&flags, &ts, 0, kFramesPerTick, NULL, NULL, inputBlock);
  if (_tickCount == 1 || _tickCount % 300 == 0) {
    os_log(OS_LOG_DEFAULT, "[SkydiveiOS] AUDIO_TICK n=%llu nonZero=%llu peak=%d avail=%lu rc=%d",
           _tickCount, _nonZeroTicks, (int)peak, (unsigned long)avail, (int)rc);
  }
}
@end

// MARK: - SDWebRTCPeer

@interface SDWebRTCPeer () <LKRTCDataChannelDelegate>
@end

@implementation SDWebRTCPeer {
  LKRTCPeerConnectionFactory *_factory;
  LKRTCPeerConnection *_pc;
  LKRTCDataChannel *_channel;
  LKRTCVideoSource *_videoSource;
  SDCustomAudioDevice *_audioDevice;
  SDTimedH264EncoderFactory *_encoderFactory;
  void (^_iceWaiter)(NSString *_Nullable sdp);
  uint64_t _pushedCount;
  BOOL _closed;
}

+ (BOOL)loadFramework {
  static BOOL loaded = NO;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    if (NSClassFromString(@"LKRTCPeerConnectionFactory") != nil) {
      loaded = YES;
      return;
    }
    NSString *fwPath = [[[NSBundle mainBundle] privateFrameworksPath]
        stringByAppendingPathComponent:@"LiveKitWebRTC.framework/LiveKitWebRTC"];
    if (fwPath && dlopen(fwPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL) != NULL) {
      loaded = (NSClassFromString(@"LKRTCPeerConnectionFactory") != nil);
    }
  });
  return loaded;
}

+ (BOOL)isAvailable { return [self loadFramework]; }

- (nullable instancetype)initWithStunURL:(NSString *)stunURL {
  if (![SDWebRTCPeer loadFramework]) return nil;
  if ((self = [super init])) {
    _frames = [SDFrameIndex new];
    _audioDevice = [SDCustomAudioDevice new];
    _encoderFactory = [[SDTimedH264EncoderFactory alloc] initWithFrames:_frames];

    Class factoryCls = NSClassFromString(@"LKRTCPeerConnectionFactory");
    Class decCls = NSClassFromString(@"LKRTCVideoDecoderFactoryH264");
    Class cfgCls = NSClassFromString(@"LKRTCConfiguration");
    Class iceCls = NSClassFromString(@"LKRTCIceServer");
    Class consCls = NSClassFromString(@"LKRTCMediaConstraints");
    Class dcCfgCls = NSClassFromString(@"LKRTCDataChannelConfiguration");

    id decoderFactory = decCls ? [decCls new] : nil;
    _factory = [[factoryCls alloc] initWithEncoderFactory:_encoderFactory
                                           decoderFactory:decoderFactory
                                              audioDevice:_audioDevice];
    if (!_factory) return nil;

    LKRTCConfiguration *cfg = [cfgCls new];
    cfg.iceServers = @[[[iceCls alloc] initWithURLStrings:@[stunURL]]];
    cfg.bundlePolicy = 2; // maxBundle
    cfg.sdpSemantics = 1; // unifiedPlan

    LKRTCMediaConstraints *constraints = [[consCls alloc] initWithMandatoryConstraints:nil optionalConstraints:nil];
    _pc = [_factory peerConnectionWithConfiguration:cfg constraints:constraints delegate:self];
    if (!_pc) return nil;

    id audioSource = [_factory audioSourceWithConstraints:nil];
    id audioTrack = [_factory audioTrackWithSource:audioSource trackId:@"audio0"];
    [_pc addTrack:audioTrack streamIds:@[@"stream0"]];

    _videoSource = [_factory videoSourceForScreenCast:YES];
    id videoTrack = [_factory videoTrackWithSource:_videoSource trackId:@"video0"];
    [_pc addTrack:videoTrack streamIds:@[@"stream0"]];

    LKRTCDataChannelConfiguration *dcCfg = [dcCfgCls new];
    dcCfg.isOrdered = YES;
    dcCfg.isNegotiated = YES;
    dcCfg.channelId = 0;
    _channel = [_pc dataChannelForLabel:@"" configuration:dcCfg];
    _channel.delegate = self;
  }
  return self;
}

- (BOOL)isChannelOpen { return _channel && _channel.readyState == 1; }
- (uint64_t)bufferedAmount { return _channel ? _channel.bufferedAmount : 0; }

- (void)createOfferWithCompletion:(void (^)(NSString *_Nullable sdp, NSError *_Nullable error))completion {
  Class consCls = NSClassFromString(@"LKRTCMediaConstraints");
  LKRTCMediaConstraints *cons = [[consCls alloc] initWithMandatoryConstraints:@{
    @"OfferToReceiveAudio": @"true",
    @"OfferToReceiveVideo": @"false",
  } optionalConstraints:nil];
  [_pc offerForConstraints:cons completionHandler:^(LKRTCSessionDescription *sdp, NSError *err) {
    if (!sdp || err) {
      completion(nil, err);
      return;
    }
    [self->_pc setLocalDescription:sdp completionHandler:^(NSError *setErr) {
      completion(setErr ? nil : sdp.sdp, setErr);
    }];
  }];
}

- (void)waitForICEGatheringWithTimeout:(NSTimeInterval)timeout completion:(void (^)(NSString *_Nullable sdp))completion {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_closed) {
      completion(nil);
      return;
    }
    self->_iceWaiter = [completion copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [self finishICEGathering];
    });
  });
}

- (void)finishICEGathering {
  void (^waiter)(NSString *_Nullable) = _iceWaiter;
  if (!waiter) return;
  _iceWaiter = nil;
  waiter(_pc.localDescription.sdp);
}

- (void)setRemoteAnswerSDP:(NSString *)sdp completion:(void (^)(NSError *_Nullable error))completion {
  NSMutableArray<NSString *> *summary = [NSMutableArray array];
  for (NSString *line in [sdp componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
    if ([line hasPrefix:@"m="] || [line hasPrefix:@"a=rtpmap:"] || [line hasPrefix:@"a=send"] || [line hasPrefix:@"a=recv"] || [line hasPrefix:@"a=inactive"]) {
      [summary addObject:line];
    }
  }
  os_log(OS_LOG_DEFAULT, "[SkydiveiOS] REMOTE_SDP=%{public}@", [summary componentsJoinedByString:@" | "]);
  Class sdpCls = NSClassFromString(@"LKRTCSessionDescription");
  LKRTCSessionDescription *desc = [[sdpCls alloc] initWithType:SDSdpTypeAnswer sdp:sdp];
  __weak SDWebRTCPeer *weakSelf = self;
  [_pc setRemoteDescription:desc completionHandler:^(NSError *err) {
    SDWebRTCPeer *strongSelf = weakSelf;
    if (!err && strongSelf && strongSelf->_pc && [strongSelf->_pc respondsToSelector:@selector(setBweMinBitrateBps:currentBitrateBps:maxBitrateBps:)]) {
      BOOL ok = [strongSelf->_pc setBweMinBitrateBps:@(150000) currentBitrateBps:@(800000) maxBitrateBps:@(2500000)];
      os_log(OS_LOG_DEFAULT, "[SkydiveiOS] BWE_SET ok=%d", ok ? 1 : 0);
    }
    completion(err);
  }];
}

- (void)pushPixelBuffer:(CVPixelBufferRef)pixelBuffer timestampNs:(int64_t)timestampNs {
  if (_closed || !_videoSource || !pixelBuffer) return;
  _pushedCount++;
  if (_pushedCount == 1) {
    os_log(OS_LOG_DEFAULT, "[SkydiveiOS] PUSH_FIRST_PB %zux%zu fmt=0x%x ts=%lld",
           CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer),
           CVPixelBufferGetPixelFormatType(pixelBuffer), timestampNs);
  }
  Class pbCls = NSClassFromString(@"LKRTCCVPixelBuffer");
  Class vfCls = NSClassFromString(@"LKRTCVideoFrame");
  id buf = [[pbCls alloc] initWithPixelBuffer:pixelBuffer];
  LKRTCVideoFrame *frame = [[vfCls alloc] initWithBuffer:buf rotation:0 timeStampNs:timestampNs];
  [_videoSource capturer:self didCaptureVideoFrame:frame];
}

- (void)requestEncoderRecovery {
  [_encoderFactory requestEncoderRecovery];
}

- (void)pushAudioPCM:(NSData *)pcm24kMonoInt16 {
  if (_closed) return;
  [_audioDevice pushPCM:pcm24kMonoInt16];
}

- (void)clearAudio {
  [_audioDevice clearPCM];
}

- (BOOL)sendText:(NSString *)text {
  if (_closed || !_channel || _channel.readyState != 1) return NO;
  NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
  if (!data) return NO;
  Class bufCls = NSClassFromString(@"LKRTCDataBuffer");
  LKRTCDataBuffer *buffer = [[bufCls alloc] initWithData:data isBinary:NO];
  return [_channel sendData:buffer];
}

- (void)pollRTTWithCompletion:(void (^)(NSNumber *_Nullable rttMs))completion {
  if (_closed || !_pc) {
    completion(nil);
    return;
  }
  [_pc statisticsWithCompletionHandler:^(id report) {
    NSDictionary *stats = [report respondsToSelector:@selector(statistics)] ? [report valueForKey:@"statistics"] : nil;
    NSNumber *found = nil;
    for (id item in stats.allValues) {
      NSString *type = [item valueForKey:@"type"];
      if ([type isEqualToString:@"candidate-pair"]) {
        NSDictionary *vals = [item valueForKey:@"values"];
        if ([[vals[@"state"] description] isEqualToString:@"succeeded"]) {
          id rtt = vals[@"currentRoundTripTime"];
          if ([rtt isKindOfClass:[NSNumber class]] && [rtt doubleValue] >= 0) {
            found = @(round([rtt doubleValue] * 10000.0) / 10.0);
            break;
          }
        }
      }
    }
    completion(found);
  }];
}

- (void)close {
  if (_closed) return;
  _closed = YES;
  [self finishICEGathering];
  [_audioDevice shutdown];
  if (_channel) {
    _channel.delegate = nil;
    [_channel close];
    _channel = nil;
  }
  if (_pc) {
    [_pc close];
    _pc = nil;
  }
  _videoSource = nil;
}

// MARK: - LKRTCDataChannelDelegate

- (void)dataChannelDidChangeState:(id)dataChannel {
  NSInteger state = ((LKRTCDataChannel *)dataChannel).readyState;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (state == 1) [self.delegate webrtcDidOpenDataChannel];
    else if (state == 3) [self.delegate webrtcDidCloseDataChannel];
  });
}

- (void)dataChannel:(id)dataChannel didReceiveMessageWithBuffer:(LKRTCDataBuffer *)buffer {
  if (!buffer.data) return;
  NSString *text = [[NSString alloc] initWithData:buffer.data encoding:NSUTF8StringEncoding];
  if (!text) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    [self.delegate webrtcDidReceiveMessage:text];
  });
}

// MARK: - LKRTCPeerConnectionDelegate (minimal required methods)

- (void)peerConnection:(id)pc didChangeSignalingState:(NSInteger)stateChanged {}
- (void)peerConnection:(id)pc didAddStream:(id)stream {}
- (void)peerConnection:(id)pc didRemoveStream:(id)stream {}
- (void)peerConnectionShouldNegotiate:(id)pc {}
- (void)peerConnection:(id)pc didChangeIceConnectionState:(NSInteger)newState {}
- (void)peerConnection:(id)pc didChangeIceGatheringState:(NSInteger)newState {
  if (newState == 2) { // complete
    dispatch_async(dispatch_get_main_queue(), ^{ [self finishICEGathering]; });
  }
}
- (void)peerConnection:(id)pc didGenerateIceCandidate:(id)candidate {}
- (void)peerConnection:(id)pc didRemoveIceCandidates:(NSArray *)candidates {}
- (void)peerConnection:(id)pc didOpenDataChannel:(id)dataChannel {}
- (void)peerConnection:(id)pc didChangeConnectionState:(NSInteger)newState {
  dispatch_async(dispatch_get_main_queue(), ^{
    [self.delegate webrtcDidChangeConnectionState:newState];
  });
}

@end
