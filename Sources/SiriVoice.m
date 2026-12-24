#import "SiriVoice.h"
#import <dlfcn.h>

// SiriTTSService.framework and AssistantServices.framework, loaded at runtime.
@interface SiriTTSAudioData : NSObject
@property(nonatomic, readonly) AudioStreamBasicDescription asbd;
@property(nonatomic, readonly) NSData *audioData;
@property(nonatomic, readonly) NSData *packetDescriptions;
@property(nonatomic, readonly) NSInteger packetCount;
@end

@interface SiriTTSSynthesisVoice : NSObject
- (instancetype)initWithLanguage:(NSString *)language name:(nullable NSString *)name;
@end

@interface SiriTTSSynthesisRequest : NSObject
@property(nonatomic) BOOL disableCompactVoice;
@property(nonatomic) BOOL privacySensitive;
- (instancetype)initWithText:(NSString *)text voice:(SiriTTSSynthesisVoice *)voice;
- (void)setDidGenerateAudio:(void (^)(SiriTTSAudioData *audio))block;
@end

@interface SiriTTSDaemonSession : NSObject
- (void)synthesizeWithRequest:(SiriTTSSynthesisRequest *)request didFinish:(void (^)(NSError *_Nullable error))block;
- (void)cancelWithRequest:(SiriTTSSynthesisRequest *)request;
@end

@interface AFVoiceInfo : NSObject
@property(nonatomic, readonly) NSString *languageCode;
@property(nonatomic, readonly) NSString *name;
@end

@interface AFPreferences : NSObject
+ (instancetype)sharedPreferences;
@property(nonatomic, readonly) AFVoiceInfo *outputVoice;
@end

static SiriTTSDaemonSession *speechService(void) {
  static SiriTTSDaemonSession *session;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dlopen("/System/Library/PrivateFrameworks/SiriTTSService.framework/SiriTTSService", RTLD_LAZY);
    dlopen("/System/Library/PrivateFrameworks/AssistantServices.framework/AssistantServices", RTLD_LAZY);
    session = [NSClassFromString(@"SiriTTSDaemonSession") new];
  });
  return session;
}

/// The service keeps its last 500 sentences here as replayable audio, without a time limit or a way to opt out.
static NSString *cacheFolder(void) {
  return [NSHomeDirectoryForUser(@"mobile") stringByAppendingPathComponent:@"Library/Caches/com.apple.sirittsd/SynthesisCache"];
}

static NSSet<NSString *> *cachedSentences(void) {
  return [NSSet setWithArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:cacheFolder() error:nil] ?: @[]];
}

/// New sentences arrive as PCM, those already in the service's cache as Opus.
static AVAudioBuffer *audioBuffer(SiriTTSAudioData *audio) {
  AudioStreamBasicDescription description = audio.asbd;
  AVAudioFormat *format = [[AVAudioFormat alloc] initWithStreamDescription:&description];
  NSData *data = audio.audioData;
  AVAudioPacketCount packets = (AVAudioPacketCount)audio.packetCount;
  if (!format || data.length == 0 || packets == 0) return nil;
  if (description.mFormatID == kAudioFormatLinearPCM) {
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:packets];
    pcm.frameLength = packets;
    AudioBuffer target = pcm.mutableAudioBufferList->mBuffers[0];
    memcpy(target.mData, data.bytes, MIN(target.mDataByteSize, data.length));
    return pcm;
  }
  if (audio.packetDescriptions.length < packets * sizeof(AudioStreamPacketDescription)) return nil;
  AVAudioCompressedBuffer *packed = [[AVAudioCompressedBuffer alloc] initWithFormat:format packetCapacity:packets maximumPacketSize:data.length];
  memcpy(packed.data, data.bytes, data.length);
  memcpy(packed.packetDescriptions, audio.packetDescriptions.bytes, packets * sizeof(AudioStreamPacketDescription));
  packed.byteLength = (uint32_t)data.length;
  packed.packetCount = packets;
  return packed;
}

@implementation SVSiriSpeech {
  SiriTTSSynthesisRequest *_request;
  BOOL _cancelled;
}

- (instancetype)initWithText:(NSString *)text
                    language:(NSString *)language
                     onAudio:(void (^)(AVAudioBuffer *))onAudio
                    onFinish:(void (^)(NSError *, BOOL))onFinish {
  if (!(self = [super init])) return nil;
  __weak SVSiriSpeech *weakSelf = self;
  void (^deliver)(dispatch_block_t) = ^(dispatch_block_t block) {
    dispatch_async(dispatch_get_main_queue(), ^{
      SVSiriSpeech *speech = weakSelf;
      if (speech && !speech->_cancelled) block();
    });
  };
  SiriTTSDaemonSession *service = speechService();
  Class Request = NSClassFromString(@"SiriTTSSynthesisRequest");
  if (![service respondsToSelector:@selector(synthesizeWithRequest:didFinish:)] ||
      ![Request instancesRespondToSelector:@selector(setDisableCompactVoice:)]) {
    deliver(^{ onFinish([NSError errorWithDomain:@"SVSiriSpeech" code:1 userInfo:@{NSLocalizedDescriptionKey: @"系统不支持"}], NO); });
    return self;
  }
  AFPreferences *preferences = [NSClassFromString(@"AFPreferences") sharedPreferences];
  AFVoiceInfo *chosen = preferences.outputVoice;
  NSString *name = [chosen.languageCode isEqualToString:language] ? chosen.name : nil;
  _request = [[Request alloc] initWithText:text voice:[[NSClassFromString(@"SiriTTSSynthesisVoice") alloc] initWithLanguage:language name:name]];
  _request.disableCompactVoice = YES;  // report a missing Siri voice instead of quietly using a plainer one
  _request.privacySensitive = YES;  // otherwise a hot phone or Low Power Mode sends the text to Apple's servers
  // The file appears just before the first audio. Unlinking it there costs nothing: the service goes on writing to
  // a file without a name, which is gone as soon as it is closed, even if this app does not live to see the end.
  // A sentence it already had comes back exactly as stored, which tells which of the earlier files it is.
  NSSet<NSString *> *earlier = cachedSentences();
  __block BOOL cached = YES;
  void (^forget)(SiriTTSAudioData *) = ^(SiriTTSAudioData *audio) {
    if (!cached) return;
    NSData *stored = audio.asbd.mFormatID == kAudioFormatOpus ? audio.audioData : nil;
    for (NSString *name in cachedSentences()) {
      NSString *path = [cacheFolder() stringByAppendingPathComponent:name];
      if ([earlier containsObject:name]) {
        NSData *file = stored.length ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil] : nil;
        if (!file || [file rangeOfData:stored options:0 range:NSMakeRange(0, file.length)].location == NSNotFound) continue;
      }
      if ([NSFileManager.defaultManager removeItemAtPath:path error:nil]) cached = NO;
    }
  };
  [_request setDidGenerateAudio:^(SiriTTSAudioData *audio) {
    forget(audio);
    AVAudioBuffer *buffer = audioBuffer(audio);
    if (buffer) deliver(^{ onAudio(buffer); });
  }];
  [service synthesizeWithRequest:_request didFinish:^(NSError *error) {
    forget(nil);
    BOOL kept = cached;
    deliver(^{ onFinish(error, kept); });
  }];
  return self;
}

- (void)cancel {
  _cancelled = YES;
  if (_request) [speechService() cancelWithRequest:_request];
}
@end
