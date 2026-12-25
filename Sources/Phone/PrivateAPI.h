// System functions that have no public header, checked on iOS 16.3.1.
#import <IOSurface/IOSurfaceRef.h>
#import <mach/boolean.h>

CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED

// IOKit: touch and key events
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEvent *IOHIDEventRef;
typedef struct CF_BRIDGED_TYPE(id) __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef void (*IOHIDEventCallback)(void *_Nullable target, void *_Nullable context, void *_Nullable sender, IOHIDEventRef event);

IOHIDEventSystemClientRef _Nullable IOHIDEventSystemClientCreate(CFAllocatorRef _Nullable allocator);
void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);
void IOHIDEventSystemClientRegisterEventCallback(IOHIDEventSystemClientRef client, IOHIDEventCallback callback, void *_Nullable target, void *_Nullable context);
void IOHIDEventSystemClientUnregisterEventCallback(IOHIDEventSystemClientRef client, IOHIDEventCallback callback, void *_Nullable target, void *_Nullable context);
void IOHIDEventSystemClientScheduleWithRunLoop(IOHIDEventSystemClientRef client, CFRunLoopRef loop, CFStringRef mode);
void IOHIDEventSystemClientUnscheduleWithRunLoop(IOHIDEventSystemClientRef client, CFRunLoopRef loop, CFStringRef mode);

IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef _Nullable allocator, uint64_t time, uint32_t transducer, uint32_t index, uint32_t identity, uint32_t changes, uint32_t buttons,
                                             double x, double y, double z, double pressure, double twist, boolean_t inRange, boolean_t touching, uint32_t options);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef _Nullable allocator, uint64_t time, uint32_t index, uint32_t identity, uint32_t changes,
                                                   double x, double y, double z, double pressure, double twist, boolean_t inRange, boolean_t touching, uint32_t options);
IOHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef _Nullable allocator, uint64_t time, uint32_t page, uint32_t usage, boolean_t down, uint32_t options);
void IOHIDEventAppendEvent(IOHIDEventRef parent, IOHIDEventRef child, uint32_t options);
void IOHIDEventSetIntegerValue(IOHIDEventRef event, uint32_t field, int32_t value);
int32_t IOHIDEventGetIntegerValue(IOHIDEventRef event, uint32_t field);
void IOHIDEventSetFloatValue(IOHIDEventRef event, uint32_t field, double value);
void IOHIDEventSetSenderID(IOHIDEventRef event, uint64_t sender);
uint64_t IOHIDEventGetSenderID(IOHIDEventRef event);
uint32_t IOHIDEventGetType(IOHIDEventRef event);

// QuartzCore: the picture on the display
void CARenderServerRenderDisplay(kern_return_t port, CFStringRef display, IOSurfaceRef surface, int x, int y);
CFIndex CARenderServerGetDirtyFrameCount(void *_Nullable reserved);

// libproc: what is running
int proc_listallpids(void *_Nullable ids, int size);
int proc_name(int id, void *name, uint32_t size);

CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
