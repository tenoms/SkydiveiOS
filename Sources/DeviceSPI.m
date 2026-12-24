#import "DeviceSPI.h"
#import <Accelerate/Accelerate.h>
#import <IOSurface/IOSurfaceRef.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef void (*IOHIDEventCallback)(void *target, void *refcon, void *sender, IOHIDEventRef event);

typedef IOHIDEventSystemClientRef (*fn_ClientCreate)(CFAllocatorRef);
typedef void (*fn_DispatchEvent)(IOHIDEventSystemClientRef, IOHIDEventRef);
typedef IOHIDEventRef (*fn_CreateDigitizer)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
                                            double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef IOHIDEventRef (*fn_CreateFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
                                         double, double, double, double, double, Boolean, Boolean, uint32_t);
typedef IOHIDEventRef (*fn_CreateKeyboard)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, Boolean, uint32_t);
typedef void (*fn_AppendEvent)(IOHIDEventRef, IOHIDEventRef, uint32_t);
typedef void (*fn_SetInt)(IOHIDEventRef, int32_t, int32_t);
typedef int32_t (*fn_GetInt)(IOHIDEventRef, int32_t);
typedef void (*fn_SetFloat)(IOHIDEventRef, int32_t, double);
typedef void (*fn_SetSenderID)(IOHIDEventRef, uint64_t);
typedef uint64_t (*fn_GetSenderID)(IOHIDEventRef);
typedef uint32_t (*fn_GetType)(IOHIDEventRef);
typedef void (*fn_RegisterCallback)(IOHIDEventSystemClientRef, IOHIDEventCallback, void *, void *);
typedef void (*fn_UnregisterCallback)(IOHIDEventSystemClientRef, IOHIDEventCallback, void *, void *);
typedef void (*fn_ScheduleRunLoop)(IOHIDEventSystemClientRef, CFRunLoopRef, CFStringRef);
typedef void (*fn_UnscheduleRunLoop)(IOHIDEventSystemClientRef, CFRunLoopRef, CFStringRef);
typedef void (*fn_CARenderServerRenderDisplay)(kern_return_t, CFStringRef, IOSurfaceRef, int, int);
typedef CFIndex (*fn_CARenderServerGetDirtyFrameCount)(void *);

// Verified working synthetic senderID on iOS 16.3.1 (TrollVNC reference)
static const uint64_t kSyntheticSenderID = 0x8000000817319371ULL;

enum {
  kIOHIDEventTypeDigitizer = 11,
  kIOHIDEventFieldIsBuiltIn = 4,
  kIOHIDDigitizerTransducerTypeHand = 3,
  kIOHIDDigitizerEventRange = 1 << 0,
  kIOHIDDigitizerEventTouch = 1 << 1,
  kIOHIDDigitizerEventPosition = 1 << 2,
  kIOHIDDigitizerEventIdentity = 1 << 5,
  kIOHIDDigitizerEventAttribute = 1 << 6,
  kIOHIDEventFieldDigitizerRange = (11 << 16) + 8,
  kIOHIDEventFieldDigitizerTouch = (11 << 16) + 9,
  kIOHIDEventFieldDigitizerMajorRadius = (11 << 16) + 20,
  kIOHIDEventFieldDigitizerMinorRadius = (11 << 16) + 21,
  kIOHIDEventFieldDigitizerIsDisplayIntegrated = (11 << 16) + 25,
};

static fn_ClientCreate sClientCreate;
static fn_DispatchEvent sDispatchEvent;
static fn_CreateDigitizer sCreateDigitizer;
static fn_CreateFinger sCreateFinger;
static fn_CreateKeyboard sCreateKeyboard;
static fn_AppendEvent sAppendEvent;
static fn_SetInt sSetInt;
static fn_GetInt sGetInt;
static fn_SetFloat sSetFloat;
static fn_SetSenderID sSetSenderID;
static fn_GetSenderID sGetSenderID;
static fn_GetType sGetType;
static fn_RegisterCallback sRegisterCallback;
static fn_UnregisterCallback sUnregisterCallback;
static fn_ScheduleRunLoop sScheduleRunLoop;
static fn_UnscheduleRunLoop sUnscheduleRunLoop;
static fn_CARenderServerRenderDisplay sCARenderDisplay;
static fn_CARenderServerGetDirtyFrameCount sCAGetDirtyCount;

static IOHIDEventSystemClientRef sDispatchClient = NULL;
static IOHIDEventSystemClientRef sMonitorClient = NULL;
static dispatch_queue_t sHIDQueue;
static dispatch_block_t sMonitorBlock;
static _Atomic uint64_t sLastSyntheticNs = 0;

// Capture state
static IOSurfaceRef sCaptureSurface = NULL;
static int sCaptureW = 0, sCaptureH = 0;
static int sNativeW = 0, sNativeH = 0;
static CFIndex sLastDirty = -1;
static CGColorSpaceRef sColorSpace = NULL;
static NSLock *sCaptureLock = nil;

static uint64_t SVNowNs(void) {
  static mach_timebase_info_data_t info;
  if (info.denom == 0) mach_timebase_info(&info);
  return (uint64_t)((__uint128_t)mach_absolute_time() * info.numer / info.denom);
}

void SVLoadDeviceSPI(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    sHIDQueue = dispatch_queue_create("io.github.tenoms.skydive-ios.hid", DISPATCH_QUEUE_SERIAL);
    sCaptureLock = [[NSLock alloc] init];
    void *iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (iokit) {
      sClientCreate = dlsym(iokit, "IOHIDEventSystemClientCreate");
      sDispatchEvent = dlsym(iokit, "IOHIDEventSystemClientDispatchEvent");
      sCreateDigitizer = dlsym(iokit, "IOHIDEventCreateDigitizerEvent");
      sCreateFinger = dlsym(iokit, "IOHIDEventCreateDigitizerFingerEvent");
      sCreateKeyboard = dlsym(iokit, "IOHIDEventCreateKeyboardEvent");
      sAppendEvent = dlsym(iokit, "IOHIDEventAppendEvent");
      sSetInt = dlsym(iokit, "IOHIDEventSetIntegerValue");
      sGetInt = dlsym(iokit, "IOHIDEventGetIntegerValue");
      sSetFloat = dlsym(iokit, "IOHIDEventSetFloatValue");
      sSetSenderID = dlsym(iokit, "IOHIDEventSetSenderID");
      sGetSenderID = dlsym(iokit, "IOHIDEventGetSenderID");
      sGetType = dlsym(iokit, "IOHIDEventGetType");
      sRegisterCallback = dlsym(iokit, "IOHIDEventSystemClientRegisterEventCallback");
      sUnregisterCallback = dlsym(iokit, "IOHIDEventSystemClientUnregisterEventCallback");
      sScheduleRunLoop = dlsym(iokit, "IOHIDEventSystemClientScheduleWithRunLoop");
      sUnscheduleRunLoop = dlsym(iokit, "IOHIDEventSystemClientUnscheduleWithRunLoop");
    }
    void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
    if (qc) {
      sCARenderDisplay = dlsym(qc, "CARenderServerRenderDisplay");
      sCAGetDirtyCount = dlsym(qc, "CARenderServerGetDirtyFrameCount");
    }
    if (sClientCreate) {
      sDispatchClient = sClientCreate(kCFAllocatorDefault);
    }
    sColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if ([NSThread isMainThread]) {
      CGSize ns = UIScreen.mainScreen.nativeBounds.size;
      sNativeW = (int)round(ns.width);
      sNativeH = (int)round(ns.height);
    }
  });
}

BOOL SVDeviceSPIAvailable(void) {
  SVLoadDeviceSPI();
  return (sDispatchClient != NULL && sDispatchEvent != NULL && sCARenderDisplay != NULL);
}

static void dispatchHID(IOHIDEventRef ev) {
  if (!ev || !sDispatchClient || !sDispatchEvent) return;
  sLastSyntheticNs = SVNowNs();
  CFRetain(ev);
  dispatch_async(sHIDQueue, ^{
    if (sSetSenderID) sSetSenderID(ev, kSyntheticSenderID);
    sDispatchEvent(sDispatchClient, ev);
    CFRelease(ev);
  });
}

void SVSendTouch(SVTouchPhase phase, double nx, double ny) {
  SVLoadDeviceSPI();
  if (!sCreateDigitizer || !sCreateFinger || !sAppendEvent) return;
  nx = fmax(0.0, fmin(1.0, nx));
  ny = fmax(0.0, fmin(1.0, ny));
  uint64_t ts = mach_absolute_time();
  Boolean isTouching = (phase == SVTouchPhaseDown || phase == SVTouchPhaseMove);
  uint32_t parentMask = (phase == SVTouchPhaseMove)
      ? (kIOHIDDigitizerEventPosition | kIOHIDDigitizerEventAttribute)
      : (kIOHIDDigitizerEventTouch | kIOHIDDigitizerEventIdentity);
  IOHIDEventRef parent = sCreateDigitizer(
      kCFAllocatorDefault, ts, kIOHIDDigitizerTransducerTypeHand,
      0, 0, parentMask, 0,
      0.0, 0.0, 0.0, 0.0, 0.0,
      false, isTouching, 0);
  if (sSetInt) {
    sSetInt(parent, kIOHIDEventFieldIsBuiltIn, 1);
    sSetInt(parent, kIOHIDEventFieldDigitizerIsDisplayIntegrated, 1);
  }
  uint32_t childMask = (phase == SVTouchPhaseMove)
      ? kIOHIDDigitizerEventPosition
      : (kIOHIDDigitizerEventTouch | kIOHIDDigitizerEventRange);
  IOHIDEventRef finger = sCreateFinger(
      kCFAllocatorDefault, ts, 0, 2, childMask,
      nx, ny, 0.0, 0.0, 0.0,
      isTouching, isTouching, 0);
  if (sSetFloat) {
    sSetFloat(finger, kIOHIDEventFieldDigitizerMajorRadius, isTouching ? 5.0 : 0.0);
    sSetFloat(finger, kIOHIDEventFieldDigitizerMinorRadius, isTouching ? 5.0 : 0.0);
  }
  sAppendEvent(parent, finger, 0);
  CFRelease(finger);
  dispatchHID(parent);
  CFRelease(parent);
}

static void sendKey(uint32_t page, uint32_t usage, BOOL down) {
  SVLoadDeviceSPI();
  if (!sCreateKeyboard) return;
  IOHIDEventRef ev = sCreateKeyboard(kCFAllocatorDefault, mach_absolute_time(), page, usage, down, 0);
  dispatchHID(ev);
  CFRelease(ev);
}

static void tapKey(uint32_t page, uint32_t usage) {
  sendKey(page, usage, YES);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 70 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    sendKey(page, usage, NO);
  });
}

void SVPressHome(void) { tapKey(0x0C, 0x40); }
void SVSendKey(uint32_t usage, BOOL down) { sendKey(0x07, usage, down); }

void SVOpenAppSwitcher(void) {
  // Bottom-edge swipe up and pause slightly triggers iOS App Switcher reliably on Face ID devices.
  SVSendTouch(SVTouchPhaseDown, 0.5, 0.99);
  int steps = 16;
  for (int i = 1; i <= steps; i++) {
    double t = (double)i / (double)steps;
    double y = 0.99 - (0.36 * t);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 18) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      SVSendTouch(SVTouchPhaseMove, 0.5, y);
    });
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 620 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    SVSendTouch(SVTouchPhaseUp, 0.5, 0.63);
  });
}

static BOOL ensureCaptureSurface(int w, int h) {
  if (sCaptureSurface && sCaptureW == w && sCaptureH == h) return YES;
  if (sCaptureSurface) { CFRelease(sCaptureSurface); sCaptureSurface = NULL; }
  int bpe = 4;
  size_t bpr = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, (size_t)(bpe * w));
  if (bpr == 0) bpr = ((size_t)(bpe * w) + 63) & ~(size_t)63;
  CFPropertyListRef csPlist = CGColorSpaceCopyPropertyList(sColorSpace);
  NSDictionary *props = @{
    (__bridge NSString *)kIOSurfaceBytesPerElement: @(bpe),
    (__bridge NSString *)kIOSurfaceBytesPerRow: @(bpr),
    (__bridge NSString *)kIOSurfaceWidth: @(w),
    (__bridge NSString *)kIOSurfaceHeight: @(h),
    (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241), // 'BGRA'
    (__bridge NSString *)kIOSurfaceAllocSize: @(bpr * (size_t)h),
    (__bridge NSString *)kIOSurfaceColorSpace: CFBridgingRelease(csPlist),
  };
  sCaptureSurface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
  sCaptureW = w;
  sCaptureH = h;
  return sCaptureSurface != NULL;
}

static CVPixelBufferRef captureLocked(int width, int height, BOOL onlyIfDirty) CF_RETURNS_RETAINED {
  CFIndex dirty = sCAGetDirtyCount ? sCAGetDirtyCount(NULL) : -1;
  if (onlyIfDirty && dirty >= 0 && dirty == sLastDirty) return NULL;
  if (sNativeW <= 0 || sNativeH <= 0 || !ensureCaptureSurface(sNativeW, sNativeH)) return NULL;
  sCARenderDisplay(0, CFSTR("LCD"), sCaptureSurface, 0, 0);
  sLastDirty = dirty;

  CVPixelBufferRef pb = NULL;
  NSDictionary *attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
  if (CVPixelBufferCreate(NULL, width, height, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &pb) != kCVReturnSuccess) return NULL;
  IOSurfaceLock(sCaptureSurface, kIOSurfaceLockReadOnly, NULL);
  CVPixelBufferLockBaseAddress(pb, 0);
  vImage_Buffer src = {IOSurfaceGetBaseAddress(sCaptureSurface), (vImagePixelCount)sNativeH, (vImagePixelCount)sNativeW, IOSurfaceGetBytesPerRow(sCaptureSurface)};
  vImage_Buffer dst = {CVPixelBufferGetBaseAddress(pb), (vImagePixelCount)height, (vImagePixelCount)width, CVPixelBufferGetBytesPerRow(pb)};
  vImageScale_ARGB8888(&src, &dst, NULL, kvImageNoFlags);
  CVPixelBufferUnlockBaseAddress(pb, 0);
  IOSurfaceUnlock(sCaptureSurface, kIOSurfaceLockReadOnly, NULL);
  return pb;
}

CVPixelBufferRef SVCaptureScreenPixelBuffer(NSInteger width, NSInteger height, BOOL onlyIfDirty) {
  SVLoadDeviceSPI();
  if (!sCARenderDisplay || ![sCaptureLock tryLock]) return NULL;
  @autoreleasepool {
    CVPixelBufferRef pb = captureLocked((int)width, (int)height, onlyIfDirty);
    [sCaptureLock unlock];
    return pb;
  }
}

static void onMonitorHIDEvent(void *target, void *refcon, void *sender, IOHIDEventRef event) {
  if (!event || !sGetType || !sMonitorBlock) return;
  if (sGetType(event) != kIOHIDEventTypeDigitizer) return;
  if (sGetSenderID && sGetSenderID(event) == kSyntheticSenderID) return;
  if (SVNowNs() - sLastSyntheticNs < 350000000ULL) return;
  if (sGetInt && sGetInt(event, kIOHIDEventFieldDigitizerTouch) != 0) sMonitorBlock();
}

void SVStartTouchMonitor(dispatch_block_t onTouch) {
  SVLoadDeviceSPI();
  if (!sClientCreate || !sRegisterCallback || !sScheduleRunLoop) return;
  SVStopTouchMonitor();
  sMonitorBlock = [onTouch copy];
  sMonitorClient = sClientCreate(kCFAllocatorDefault);
  if (!sMonitorClient) return;
  sRegisterCallback(sMonitorClient, onMonitorHIDEvent, NULL, NULL);
  sScheduleRunLoop(sMonitorClient, CFRunLoopGetMain(), kCFRunLoopCommonModes);
}

void SVStopTouchMonitor(void) {
  if (sMonitorClient) {
    if (sUnregisterCallback) sUnregisterCallback(sMonitorClient, onMonitorHIDEvent, NULL, NULL);
    if (sUnscheduleRunLoop) sUnscheduleRunLoop(sMonitorClient, CFRunLoopGetMain(), kCFRunLoopCommonModes);
    CFRelease(sMonitorClient);
    sMonitorClient = NULL;
  }
  sMonitorBlock = nil;
}

// MARK: - System-level overlay window (SpringBoardServices window hosting)

@interface UIWindow (SVPrivate)
- (unsigned int)_contextId;
@end

@interface SBSAccessibilityWindowHostingController : NSObject
- (void)registerWindowWithContextID:(unsigned int)contextID atLevel:(double)level;
- (void)unregisterWindowWithContextID:(unsigned int)contextID;
@end

@interface SVSystemOverlayWindow : UIWindow
@end

@implementation SVSystemOverlayWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_ignoresHitTest { return YES; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

static SBSAccessibilityWindowHostingController *hostingController(void) {
  static SBSAccessibilityWindowHostingController *host;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
    host = [NSClassFromString(@"SBSAccessibilityWindowHostingController") new];
  });
  return host;
}

UIWindow *SVCreateSystemOverlayWindow(CGRect frame, double level) {
  SVSystemOverlayWindow *w = [[SVSystemOverlayWindow alloc] initWithFrame:frame];
  w.windowLevel = level;
  w.userInteractionEnabled = NO;
  w.backgroundColor = UIColor.clearColor;
  return w;
}

unsigned int SVRegisterSystemOverlayWindow(UIWindow *window, double level) {
  if (![window respondsToSelector:@selector(_contextId)]) return 0;
  unsigned int contextId = [window _contextId];
  if (contextId != 0) [hostingController() registerWindowWithContextID:contextId atLevel:level];
  return contextId;
}

void SVUnregisterSystemOverlayWindow(unsigned int contextId) {
  if (contextId != 0) [hostingController() unregisterWindowWithContextID:contextId];
}
