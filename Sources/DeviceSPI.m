#import "DeviceSPI.h"
#import <Accelerate/Accelerate.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

typedef struct __IOSurface *IOSurfaceRef;
#define kIOSurfaceLockReadOnly 0x00000001
extern IOSurfaceRef IOSurfaceCreate(CFDictionaryRef properties);
extern size_t IOSurfaceAlignProperty(CFStringRef property, size_t value);
extern kern_return_t IOSurfaceLock(IOSurfaceRef buffer, uint32_t options, uint32_t *seed);
extern kern_return_t IOSurfaceUnlock(IOSurfaceRef buffer, uint32_t options, uint32_t *seed);
extern size_t IOSurfaceGetBytesPerRow(IOSurfaceRef buffer);
extern void *IOSurfaceGetBaseAddress(IOSurfaceRef buffer);
extern const CFStringRef kIOSurfaceWidth;
extern const CFStringRef kIOSurfaceHeight;
extern const CFStringRef kIOSurfaceBytesPerElement;
extern const CFStringRef kIOSurfaceBytesPerRow;
extern const CFStringRef kIOSurfacePixelFormat;
extern const CFStringRef kIOSurfaceAllocSize;
extern const CFStringRef kIOSurfaceColorSpace;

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
static SVTouchMonitorBlock sMonitorBlock;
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

uint64_t SVLastSyntheticDispatchNs(void) {
  return sLastSyntheticNs;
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

typedef enum { SVPhaseDown = 0, SVPhaseMove = 1, SVPhaseUp = 2 } SVTouchPhase;

static void sendTouchPhase(double nx, double ny, SVTouchPhase phase) {
  SVLoadDeviceSPI();
  if (!sCreateDigitizer || !sCreateFinger || !sAppendEvent) return;
  nx = fmax(0.0, fmin(1.0, nx));
  ny = fmax(0.0, fmin(1.0, ny));
  uint64_t ts = mach_absolute_time();
  Boolean isTouching = (phase == SVPhaseDown || phase == SVPhaseMove);
  uint32_t parentMask = (phase == SVPhaseMove)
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
  uint32_t childMask = (phase == SVPhaseMove)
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

void SVTouchDownNormalized(double nx, double ny) { sendTouchPhase(nx, ny, SVPhaseDown); }
void SVTouchMoveNormalized(double nx, double ny) { sendTouchPhase(nx, ny, SVPhaseMove); }
void SVTouchUpNormalized(double nx, double ny) { sendTouchPhase(nx, ny, SVPhaseUp); }

void SVTapNormalized(double nx, double ny, double holdSeconds) {
  sendTouchPhase(nx, ny, SVPhaseDown);
  double delay = fmax(0.04, fmin(0.4, holdSeconds));
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    sendTouchPhase(nx, ny, SVPhaseUp);
  });
}

void SVDoubleTapNormalized(double nx, double ny) {
  SVTapNormalized(nx, ny, 0.05);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 140 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    SVTapNormalized(nx, ny, 0.05);
  });
}

void SVLongPressNormalized(double nx, double ny, double durationSeconds) {
  double hold = fmax(0.5, fmin(3.0, durationSeconds));
  sendTouchPhase(nx, ny, SVPhaseDown);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(hold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    sendTouchPhase(nx, ny, SVPhaseUp);
  });
}

void SVSwipeNormalized(double x1, double y1, double x2, double y2, double durationSeconds) {
  double dur = fmax(0.12, fmin(2.0, durationSeconds));
  int steps = MAX(6, MIN(48, (int)round(dur / 0.016)));
  double stepMs = (dur * 1000.0) / steps;
  sendTouchPhase(x1, y1, SVPhaseDown);
  for (int i = 1; i <= steps; i++) {
    double t = (double)i / (double)steps;
    double ease = t * t * (3.0 - 2.0 * t);
    double x = x1 + (x2 - x1) * ease;
    double y = y1 + (y2 - y1) * ease;
    SVTouchPhase ph = (i < steps) ? SVPhaseMove : SVPhaseUp;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * stepMs * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
      sendTouchPhase(x, y, ph);
    });
  }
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
void SVPressLock(void) { tapKey(0x0C, 0x30); }
void SVPressVolume(BOOL up) { tapKey(0x0C, up ? 0xE9 : 0xEA); }

void SVOpenAppSwitcher(void) {
  // Bottom-edge swipe up and pause slightly triggers iOS App Switcher reliably on Face ID devices.
  sendTouchPhase(0.5, 0.99, SVPhaseDown);
  int steps = 16;
  for (int i = 1; i <= steps; i++) {
    double t = (double)i / (double)steps;
    double y = 0.99 - (0.36 * t);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 18) * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      sendTouchPhase(0.5, y, SVPhaseMove);
    });
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 620 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    sendTouchPhase(0.5, 0.63, SVPhaseUp);
  });
}

void SVSendKeyCombo(uint32_t usagePage, uint32_t usage, uint32_t modifiers) {
  // modifiers bitmask: 1=cmd(0xE3), 2=shift(0xE1), 4=alt(0xE2), 8=ctrl(0xE0)
  static const uint32_t mods[4] = {0xE3, 0xE1, 0xE2, 0xE0};
  for (int i = 0; i < 4; i++) {
    if (modifiers & (1u << i)) sendKey(0x07, mods[i], YES);
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    sendKey(usagePage, usage, YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      sendKey(usagePage, usage, NO);
      for (int i = 3; i >= 0; i--) {
        if (modifiers & (1u << i)) sendKey(0x07, mods[i], NO);
      }
    });
  });
}

void SVSendPasteShortcut(void) {
  SVSendKeyCombo(0x07, 0x19, 1); // Cmd+V
}

void SVSendASCIIKey(uint32_t usage, BOOL shift) {
  SVSendKeyCombo(0x07, usage, shift ? 2 : 0);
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

CVPixelBufferRef SVCaptureScreenPixelBuffer(NSInteger targetWidth,
                                            NSInteger targetHeight,
                                            BOOL onlyIfDirty,
                                            NSInteger *outDirtyCount) {
  SVLoadDeviceSPI();
  if (!sCARenderDisplay) return NULL;
  if (![sCaptureLock tryLock]) return NULL;
  @autoreleasepool {
    CFIndex dirty = sCAGetDirtyCount ? sCAGetDirtyCount(NULL) : -1;
    if (outDirtyCount) *outDirtyCount = (NSInteger)dirty;
    if (onlyIfDirty && dirty >= 0 && dirty == sLastDirty) {
      [sCaptureLock unlock];
      return NULL;
    }
    int nw = sNativeW, nh = sNativeH;
    if (nw <= 0 || nh <= 0) {
      if ([NSThread isMainThread]) {
        CGSize ns = UIScreen.mainScreen.nativeBounds.size;
        nw = sNativeW = (int)round(ns.width);
        nh = sNativeH = (int)round(ns.height);
      } else {
        [sCaptureLock unlock];
        return NULL;
      }
    }
    if (nw <= 0 || nh <= 0 || !ensureCaptureSurface(nw, nh)) {
      [sCaptureLock unlock];
      return NULL;
    }
    sCARenderDisplay(0, CFSTR("LCD"), sCaptureSurface, 0, 0);
    sLastDirty = dirty;

    int tw = (int)(targetWidth > 0 ? targetWidth : nw);
    int th = (int)(targetHeight > 0 ? targetHeight : nh);
    CVPixelBufferRef pb = NULL;
    NSDictionary *attrs = @{
      (id)kCVPixelBufferCGImageCompatibilityKey: @YES,
      (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES,
      (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    if (CVPixelBufferCreate(kCFAllocatorDefault, tw, th, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &pb) != kCVReturnSuccess || !pb) {
      [sCaptureLock unlock];
      return NULL;
    }
    IOSurfaceLock(sCaptureSurface, kIOSurfaceLockReadOnly, NULL);
    CVPixelBufferLockBaseAddress(pb, 0);
    void *srcBase = IOSurfaceGetBaseAddress(sCaptureSurface);
    size_t srcBpr = IOSurfaceGetBytesPerRow(sCaptureSurface);
    void *dstBase = CVPixelBufferGetBaseAddress(pb);
    size_t dstBpr = CVPixelBufferGetBytesPerRow(pb);
    if (srcBase && dstBase) {
      if (tw == nw && th == nh && srcBpr == dstBpr) {
        memcpy(dstBase, srcBase, srcBpr * (size_t)nh);
      } else {
        vImage_Buffer srcBuf = { .data = srcBase, .height = (vImagePixelCount)nh, .width = (vImagePixelCount)nw, .rowBytes = srcBpr };
        vImage_Buffer dstBuf = { .data = dstBase, .height = (vImagePixelCount)th, .width = (vImagePixelCount)tw, .rowBytes = dstBpr };
        vImageScale_ARGB8888(&srcBuf, &dstBuf, NULL, kvImageNoFlags);
      }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    IOSurfaceUnlock(sCaptureSurface, kIOSurfaceLockReadOnly, NULL);
    [sCaptureLock unlock];
    return pb;
  }
}

static void onMonitorHIDEvent(void *target, void *refcon, void *sender, IOHIDEventRef event) {
  if (!event || !sGetType || !sMonitorBlock) return;
  if (sGetType(event) != kIOHIDEventTypeDigitizer) return;
  if (sGetSenderID && sGetSenderID(event) == kSyntheticSenderID) return;
  if (SVNowNs() - sLastSyntheticNs < 350000000ULL) return;
  BOOL isDown = sGetInt ? (sGetInt(event, kIOHIDEventFieldDigitizerTouch) != 0) : NO;
  sMonitorBlock(0, 0, isDown);
}

void SVStartTouchMonitor(SVTouchMonitorBlock handler) {
  SVLoadDeviceSPI();
  if (!sClientCreate || !sRegisterCallback || !sScheduleRunLoop) return;
  SVStopTouchMonitor();
  sMonitorBlock = [handler copy];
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

@interface SVSystemOverlayWindow : UIWindow
@end

@implementation SVSystemOverlayWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_ignoresHitTest { return YES; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

static id sWindowHostingController = nil;

static id SVGetWindowHostingController(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
    Class cls = NSClassFromString(@"SBSAccessibilityWindowHostingController");
    if (cls) {
      sWindowHostingController = [[cls alloc] init];
    }
  });
  return sWindowHostingController;
}

UIWindow *SVCreateSystemOverlayWindow(CGRect frame, double level) {
  SVSystemOverlayWindow *w = [[SVSystemOverlayWindow alloc] initWithFrame:frame];
  w.windowLevel = level;
  w.userInteractionEnabled = NO;
  w.backgroundColor = UIColor.clearColor;
  return w;
}

unsigned int SVRegisterSystemOverlayWindow(UIWindow *window, double level) {
  if (!window) return 0;
  SEL ctxSel = NSSelectorFromString(@"_contextId");
  if (![window respondsToSelector:ctxSel]) return 0;
  unsigned int ctxId = 0;
  NSMethodSignature *ctxSig = [window methodSignatureForSelector:ctxSel];
  if (ctxSig) {
    NSInvocation *ctxInv = [NSInvocation invocationWithMethodSignature:ctxSig];
    [ctxInv setTarget:window];
    [ctxInv setSelector:ctxSel];
    [ctxInv invoke];
    [ctxInv getReturnValue:&ctxId];
  }
  if (ctxId == 0) return 0;
  id host = SVGetWindowHostingController();
  SEL regSel = NSSelectorFromString(@"registerWindowWithContextID:atLevel:");
  if (host && [host respondsToSelector:regSel]) {
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"v@:Id"];
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:host];
    [inv setSelector:regSel];
    [inv setArgument:&ctxId atIndex:2];
    [inv setArgument:&level atIndex:3];
    [inv invoke];
  }
  return ctxId;
}

void SVUnregisterSystemOverlayWindow(unsigned int contextId) {
  if (contextId == 0) return;
  id host = SVGetWindowHostingController();
  SEL unregSel = NSSelectorFromString(@"unregisterWindowWithContextID:");
  if (host && [host respondsToSelector:unregSel]) {
    NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"v@:I"];
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:host];
    [inv setSelector:unregSel];
    [inv setArgument:&contextId atIndex:2];
    [inv invoke];
  }
}
