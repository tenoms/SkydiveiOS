#import <CoreVideo/CoreVideo.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Resolves the IOKit HID and CARenderServer SPI (verified on iOS 16.3.1 under TrollStore).
FOUNDATION_EXPORT void SVLoadDeviceSPI(void);
FOUNDATION_EXPORT BOOL SVDeviceSPIAvailable(void);

typedef NS_ENUM(NSInteger, SVTouchPhase) { SVTouchPhaseDown, SVTouchPhaseMove, SVTouchPhaseUp };

/// One synthetic finger event, in 0...1 display coordinates.
FOUNDATION_EXPORT void SVSendTouch(SVTouchPhase phase, double nx, double ny);
/// One key transition on the HID keyboard page.
FOUNDATION_EXPORT void SVSendKey(uint32_t usage, BOOL down);
FOUNDATION_EXPORT void SVPressHome(void);
FOUNDATION_EXPORT void SVOpenAppSwitcher(void);

/// Silent screen capture: CARenderServerRenderDisplay -> IOSurface -> scaled CVPixelBuffer.
/// Returns NULL when `onlyIfDirty` is set and nothing changed since the last capture.
FOUNDATION_EXPORT _Nullable CVPixelBufferRef SVCaptureScreenPixelBuffer(NSInteger width, NSInteger height, BOOL onlyIfDirty) CF_RETURNS_RETAINED;

/// Calls `onTouch` whenever a real finger lands on the screen. Synthetic touches are ignored.
FOUNDATION_EXPORT void SVStartTouchMonitor(dispatch_block_t onTouch);
FOUNDATION_EXPORT void SVStopTouchMonitor(void);

/// A pass-through window hosted by SpringBoard, so it stays visible over every app.
FOUNDATION_EXPORT UIWindow *SVCreateSystemOverlayWindow(CGRect frame, double level);
FOUNDATION_EXPORT unsigned int SVRegisterSystemOverlayWindow(UIWindow *window, double level);
FOUNDATION_EXPORT void SVUnregisterSystemOverlayWindow(unsigned int contextId);

NS_ASSUME_NONNULL_END
