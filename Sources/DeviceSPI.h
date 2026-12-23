#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SVTouchMonitorBlock)(double nx, double ny, BOOL isDown);

/// Initializes IOKit HID and QuartzCore CARenderServer SPI (verified on iOS 16.3.1 TrollStore).
FOUNDATION_EXPORT void SVLoadDeviceSPI(void);
FOUNDATION_EXPORT BOOL SVDeviceSPIAvailable(void);

/// Synthetic touch & swipe events in normalized display coordinates (0..1).
FOUNDATION_EXPORT void SVTapNormalized(double nx, double ny, double holdSeconds);
FOUNDATION_EXPORT void SVDoubleTapNormalized(double nx, double ny);
FOUNDATION_EXPORT void SVLongPressNormalized(double nx, double ny, double durationSeconds);
FOUNDATION_EXPORT void SVSwipeNormalized(double x1, double y1, double x2, double y2, double durationSeconds);
FOUNDATION_EXPORT void SVTouchDownNormalized(double nx, double ny);
FOUNDATION_EXPORT void SVTouchMoveNormalized(double nx, double ny);
FOUNDATION_EXPORT void SVTouchUpNormalized(double nx, double ny);

/// Hardware & keyboard shortcuts.
FOUNDATION_EXPORT void SVPressHome(void);
FOUNDATION_EXPORT void SVPressLock(void);
FOUNDATION_EXPORT void SVPressVolume(BOOL up);
FOUNDATION_EXPORT void SVOpenAppSwitcher(void);
FOUNDATION_EXPORT void SVSendPasteShortcut(void);
FOUNDATION_EXPORT void SVSendKeyCombo(uint32_t usagePage, uint32_t usage, uint32_t modifiers);
FOUNDATION_EXPORT void SVSendASCIIKey(uint32_t usage, BOOL shift);

/// Silent background/foreground screen capture via CARenderServerRenderDisplay -> IOSurface -> scaled CVPixelBuffer.
FOUNDATION_EXPORT _Nullable CVPixelBufferRef SVCaptureScreenPixelBuffer(NSInteger targetWidth,
                                                                       NSInteger targetHeight,
                                                                       BOOL onlyIfDirty,
                                                                       NSInteger *outDirtyCount) CF_RETURNS_RETAINED;

/// Passive global touch monitoring for user-yield detection.
FOUNDATION_EXPORT void SVStartTouchMonitor(SVTouchMonitorBlock handler);
FOUNDATION_EXPORT void SVStopTouchMonitor(void);
/// True while an event originated from our own synthetic dispatcher (within recent window).
FOUNDATION_EXPORT uint64_t SVLastSyntheticDispatchNs(void);

/// System-level pass-through overlay window hosted via SpringBoardServices so annotations stay visible over all apps.
FOUNDATION_EXPORT UIWindow *SVCreateSystemOverlayWindow(CGRect frame, double level);
FOUNDATION_EXPORT unsigned int SVRegisterSystemOverlayWindow(UIWindow *window, double level);
FOUNDATION_EXPORT void SVUnregisterSystemOverlayWindow(unsigned int contextId);

NS_ASSUME_NONNULL_END
