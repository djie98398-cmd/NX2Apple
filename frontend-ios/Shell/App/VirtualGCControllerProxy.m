// See VirtualGCControllerProxy.h. Everything the engine's DmGamepad.m / pad_apple.h / front_ios.m / haptics_apple.m /
// motion_apple.h / ShellMain.m touch on a GCController is implemented here (binary + source audit in the board-5 report):
//   GCController: productCategory, vendorName, extendedGamepad, microGamepad, physicalInputProfile, playerIndex,
//                 input, motion, light, haptics, battery, isAttachedToDevice, +controllers
//   GCExtendedGamepad: buttonA/B/X/Y, leftShoulder, rightShoulder, leftTrigger, rightTrigger, buttonHome,
//                 buttonOptions, buttonMenu, leftThumbstickButton, rightThumbstickButton, dpad, leftThumbstick,
//                 rightThumbstick, valueChangedHandler
//   GCControllerButtonInput: isPressed, value, pressedChangedHandler, preferredSystemGestureState
//   GCControllerDirectionPad: up/down/left/right, xAxis, yAxis
//   GCControllerAxisInput: value
//
// Board-5 refactor: every proxy is a plain NSObject subclass. The board-3 version subclassed GCController /
// GCExtendedGamepad / GCControllerButtonInput / GCControllerDirectionPad and relied on -[super init]; those are
// system classes whose -init is not a supported subclassing entry point (it may return nil or a class-cluster
// object on device), so nothing here calls into a GameController initializer. isKindOfClass: / respondsToSelector:
// are overridden so the proxies still answer as the GameController classes and selectors the engine expects.
//
// Unsupported hardware properties (motion, light, haptics, battery, input) return nil, which every engine caller
// handles as "no gyro", "no haptics", "no battery" and "not a lone Joy-Con".
#import "VirtualGCControllerProxy.h"

#import <GameController/GameController.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdio.h>
#import <string.h>

// DM_BTN_* of engine/dm/host/dm_input.h (kept literal: the shell executable links no engine headers).
enum {
    VG_BTN_A = 1u << 0, VG_BTN_B = 1u << 1, VG_BTN_X = 1u << 2, VG_BTN_Y = 1u << 3,
    VG_BTN_LS = 1u << 4, VG_BTN_RS = 1u << 5, VG_BTN_L = 1u << 6, VG_BTN_R = 1u << 7,
    VG_BTN_ZL = 1u << 8, VG_BTN_ZR = 1u << 9, VG_BTN_PLUS = 1u << 10, VG_BTN_MINUS = 1u << 11,
    VG_BTN_LEFT = 1u << 12, VG_BTN_UP = 1u << 13, VG_BTN_RIGHT = 1u << 14, VG_BTN_DOWN = 1u << 15,
};

static const int kVGMaxSlots = 8;

#pragma mark - Diagnostics ring and helpers

enum {
    kVGEventSlots = 10,
    kVGEventCap = 120,
};

static pthread_mutex_t g_vg_evlock = PTHREAD_MUTEX_INITIALIZER;
static char g_vg_events[kVGEventSlots][kVGEventCap];
static int g_vg_event_head;
static int g_vg_event_count;
static double g_vg_t0;

// Appends one line ("  12.34s handler_set P1") to the 10-entry ring shown in the iPad panel.
static void vg_log(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    double now = CFAbsoluteTimeGetCurrent();
    pthread_mutex_lock(&g_vg_evlock);
    if (g_vg_t0 == 0) g_vg_t0 = now;
    char line[kVGEventCap];
    snprintf(line, sizeof(line), "%6.2fs %s", now - g_vg_t0, msg.UTF8String ?: "");
    memcpy(g_vg_events[g_vg_event_head], line, sizeof(line));
    g_vg_event_head = (g_vg_event_head + 1) % kVGEventSlots;
    if (g_vg_event_count < kVGEventSlots) g_vg_event_count++;
    pthread_mutex_unlock(&g_vg_evlock);
}

// True when the selector's name is one of the NULL-terminated names list.
static BOOL vg_sel_in(SEL sel, const char *const *names) {
    if (!sel) return NO;
    const char *s = sel_getName(sel);
    for (int i = 0; names[i]; i++) {
        if (strcmp(s, names[i]) == 0) return YES;
    }
    return NO;
}

// Answers isKindOfClass: for the GameController classes a proxy stands in for, falling back to NSObject.
static BOOL vg_is_kind(Class aClass, Class a, Class b, Class c, Class d) {
    if (!aClass) return NO;
    if (aClass == a || (b && aClass == b) || (c && aClass == c) || (d && aClass == d)) return YES;
    return aClass == [NSObject class];
}

#pragma mark - Button input proxy (GCControllerButtonInput)

static const char *const kVGButtonSelectors[] = {
    "isPressed", "value", "isAnalog", "pressedChangedHandler", "setPressedChangedHandler:",
    "preferredSystemGestureState", "setPreferredSystemGestureState:", "dm_virtualPadProxy", NULL,
};

@interface VGVirtualButtonInput : NSObject
@property (nonatomic, assign) BOOL vgPressed;
@property (nonatomic, copy) GCControllerButtonValueChangedHandler vgPressedChangedHandler;
@property (nonatomic, assign) GCSystemGestureState vgPreferredSystemGestureState;
@end

@implementation VGVirtualButtonInput
- (BOOL)dm_virtualPadProxy { return YES; }
- (BOOL)isPressed { return _vgPressed; }
- (float)value { return _vgPressed ? 1.0f : 0.0f; }
- (BOOL)isAnalog { return NO; }
- (GCControllerButtonValueChangedHandler)pressedChangedHandler { return _vgPressedChangedHandler; }
- (void)setPressedChangedHandler:(GCControllerButtonValueChangedHandler)handler {
    _vgPressedChangedHandler = [handler copy];
}
- (GCSystemGestureState)preferredSystemGestureState { return _vgPreferredSystemGestureState; }
- (void)setPreferredSystemGestureState:(GCSystemGestureState)state { _vgPreferredSystemGestureState = state; }
- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCControllerButtonInput class], [GCControllerElement class], Nil, Nil) ||
           [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGButtonSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Axis input proxy (GCControllerAxisInput)

static const char *const kVGAxisSelectors[] = {
    "value", "isAnalog", "valueChangedHandler", "setValueChangedHandler:", "dm_virtualPadProxy", NULL,
};

@interface VGVirtualAxisInput : NSObject
@property (nonatomic, assign) float vgValue;
@property (nonatomic, strong) id vgValueChangedHandler;
@end

@implementation VGVirtualAxisInput
- (BOOL)dm_virtualPadProxy { return YES; }
- (float)value { return _vgValue; }
- (BOOL)isAnalog { return YES; }
- (id)valueChangedHandler { return _vgValueChangedHandler; }
- (void)setValueChangedHandler:(id)handler { _vgValueChangedHandler = handler; }
- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCControllerAxisInput class], [GCControllerElement class], Nil, Nil) ||
           [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGAxisSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Direction pad proxy (GCControllerDirectionPad)

static const char *const kVGDpadSelectors[] = {
    "up", "down", "left", "right", "xAxis", "yAxis", "isAnalog", "valueChangedHandler",
    "setValueChangedHandler:", "dm_virtualPadProxy", NULL,
};

@interface VGVirtualDirectionPad : NSObject
@property (nonatomic, strong) VGVirtualButtonInput *vgUp;
@property (nonatomic, strong) VGVirtualButtonInput *vgDown;
@property (nonatomic, strong) VGVirtualButtonInput *vgLeft;
@property (nonatomic, strong) VGVirtualButtonInput *vgRight;
@property (nonatomic, strong) VGVirtualAxisInput *vgXAxis;
@property (nonatomic, strong) VGVirtualAxisInput *vgYAxis;
@end

@implementation VGVirtualDirectionPad
- (instancetype)init {
    if ((self = [super init])) {
        _vgUp = [VGVirtualButtonInput new];
        _vgDown = [VGVirtualButtonInput new];
        _vgLeft = [VGVirtualButtonInput new];
        _vgRight = [VGVirtualButtonInput new];
        _vgXAxis = [VGVirtualAxisInput new];
        _vgYAxis = [VGVirtualAxisInput new];
    }
    return self;
}
- (BOOL)dm_virtualPadProxy { return YES; }
- (GCControllerButtonInput *)up { return (GCControllerButtonInput *)(id)_vgUp; }
- (GCControllerButtonInput *)down { return (GCControllerButtonInput *)(id)_vgDown; }
- (GCControllerButtonInput *)left { return (GCControllerButtonInput *)(id)_vgLeft; }
- (GCControllerButtonInput *)right { return (GCControllerButtonInput *)(id)_vgRight; }
- (GCControllerAxisInput *)xAxis { return (GCControllerAxisInput *)(id)_vgXAxis; }
- (GCControllerAxisInput *)yAxis { return (GCControllerAxisInput *)(id)_vgYAxis; }
- (BOOL)isAnalog { return YES; }
- (id)valueChangedHandler { return nil; }
- (void)setValueChangedHandler:(id)handler { (void)handler; }
- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCControllerDirectionPad class], [GCControllerElement class], Nil, Nil) ||
           [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGDpadSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Extended gamepad proxy (GCExtendedGamepad)

static const char *const kVGExtendedSelectors[] = {
    "buttonA", "buttonB", "buttonX", "buttonY", "leftShoulder", "rightShoulder", "leftTrigger", "rightTrigger",
    "buttonMenu", "buttonOptions", "buttonHome", "leftThumbstickButton", "rightThumbstickButton",
    "dpad", "leftThumbstick", "rightThumbstick", "controller", "valueChangedHandler",
    "setValueChangedHandler:", "dm_virtualPadProxy", NULL,
};

@protocol VGVirtualHandlerOwner <NSObject>
- (void)vgNoteHandlerSet:(BOOL)set;
@end

@interface VGVirtualExtendedGamepad : NSObject
@property (nonatomic, weak) id<VGVirtualHandlerOwner> vgController;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonA;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonB;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonX;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonY;
@property (nonatomic, strong) VGVirtualButtonInput *vgLeftShoulder;
@property (nonatomic, strong) VGVirtualButtonInput *vgRightShoulder;
@property (nonatomic, strong) VGVirtualButtonInput *vgLeftTrigger;
@property (nonatomic, strong) VGVirtualButtonInput *vgRightTrigger;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonMenu;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonOptions;
@property (nonatomic, strong) VGVirtualButtonInput *vgButtonHome;
@property (nonatomic, strong) VGVirtualButtonInput *vgLeftStickButton;
@property (nonatomic, strong) VGVirtualButtonInput *vgRightStickButton;
@property (nonatomic, strong) VGVirtualDirectionPad *vgDpad;
@property (nonatomic, strong) VGVirtualDirectionPad *vgLeftStick;
@property (nonatomic, strong) VGVirtualDirectionPad *vgRightStick;
// DmGamepad.m's read type: void (^)(GCExtendedGamepad *profile, GCControllerElement *el).
@property (nonatomic, copy) void (^vgValueChanged)(GCExtendedGamepad *gamepad, GCControllerElement *element);
@end

@implementation VGVirtualExtendedGamepad
- (instancetype)init {
    if ((self = [super init])) {
        _vgButtonA = [VGVirtualButtonInput new];
        _vgButtonB = [VGVirtualButtonInput new];
        _vgButtonX = [VGVirtualButtonInput new];
        _vgButtonY = [VGVirtualButtonInput new];
        _vgLeftShoulder = [VGVirtualButtonInput new];
        _vgRightShoulder = [VGVirtualButtonInput new];
        _vgLeftTrigger = [VGVirtualButtonInput new];
        _vgRightTrigger = [VGVirtualButtonInput new];
        _vgButtonMenu = [VGVirtualButtonInput new];
        _vgButtonOptions = [VGVirtualButtonInput new];
        _vgButtonHome = [VGVirtualButtonInput new];
        _vgLeftStickButton = [VGVirtualButtonInput new];
        _vgRightStickButton = [VGVirtualButtonInput new];
        _vgDpad = [VGVirtualDirectionPad new];
        _vgLeftStick = [VGVirtualDirectionPad new];
        _vgRightStick = [VGVirtualDirectionPad new];
    }
    return self;
}
- (BOOL)dm_virtualPadProxy { return YES; }
- (GCController *)controller { return (GCController *)(id)_vgController; }
- (GCControllerButtonInput *)buttonA { return (GCControllerButtonInput *)(id)_vgButtonA; }
- (GCControllerButtonInput *)buttonB { return (GCControllerButtonInput *)(id)_vgButtonB; }
- (GCControllerButtonInput *)buttonX { return (GCControllerButtonInput *)(id)_vgButtonX; }
- (GCControllerButtonInput *)buttonY { return (GCControllerButtonInput *)(id)_vgButtonY; }
- (GCControllerButtonInput *)leftShoulder { return (GCControllerButtonInput *)(id)_vgLeftShoulder; }
- (GCControllerButtonInput *)rightShoulder { return (GCControllerButtonInput *)(id)_vgRightShoulder; }
- (GCControllerButtonInput *)leftTrigger { return (GCControllerButtonInput *)(id)_vgLeftTrigger; }
- (GCControllerButtonInput *)rightTrigger { return (GCControllerButtonInput *)(id)_vgRightTrigger; }
- (GCControllerButtonInput *)buttonMenu { return (GCControllerButtonInput *)(id)_vgButtonMenu; }
- (GCControllerButtonInput *)buttonOptions { return (GCControllerButtonInput *)(id)_vgButtonOptions; }
- (GCControllerButtonInput *)buttonHome { return (GCControllerButtonInput *)(id)_vgButtonHome; }
- (GCControllerButtonInput *)leftThumbstickButton { return (GCControllerButtonInput *)(id)_vgLeftStickButton; }
- (GCControllerButtonInput *)rightThumbstickButton { return (GCControllerButtonInput *)(id)_vgRightStickButton; }
- (GCControllerDirectionPad *)dpad { return (GCControllerDirectionPad *)(id)_vgDpad; }
- (GCControllerDirectionPad *)leftThumbstick { return (GCControllerDirectionPad *)(id)_vgLeftStick; }
- (GCControllerDirectionPad *)rightThumbstick { return (GCControllerDirectionPad *)(id)_vgRightStick; }
- (void (^)(GCExtendedGamepad *, GCControllerElement *))valueChangedHandler { return _vgValueChanged; }
- (void)setValueChangedHandler:(void (^)(GCExtendedGamepad *, GCControllerElement *))handler {
    BOOL had = _vgValueChanged != nil;
    _vgValueChanged = [handler copy];
    BOOL has = _vgValueChanged != nil;
    if (had != has) [_vgController vgNoteHandlerSet:has];
}
- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCExtendedGamepad class], [GCPhysicalInputProfile class], Nil, Nil) ||
           [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGExtendedSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Physical input profile proxy (GCPhysicalInputProfile)

static const char *const kVGProfileSelectors[] = {
    "buttons", "dpads", "valueDidChangeHandler", "setValueDidChangeHandler:", "dm_virtualPadProxy", NULL,
};

@interface VGVirtualInputProfile : NSObject
@property (nonatomic, copy) NSDictionary<GCInputButtonName, GCControllerButtonInput *> *vgButtons;
@property (nonatomic, copy) NSDictionary<NSString *, GCControllerDirectionPad *> *vgDpads;
@end

@implementation VGVirtualInputProfile
- (BOOL)dm_virtualPadProxy { return YES; }
- (NSDictionary<GCInputButtonName, GCControllerButtonInput *> *)buttons { return _vgButtons; }
- (NSDictionary<NSString *, GCControllerDirectionPad *> *)dpads { return _vgDpads; }
- (id)valueDidChangeHandler { return nil; }
- (void)setValueDidChangeHandler:(id)handler { (void)handler; }
- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCPhysicalInputProfile class], [GCControllerElement class], Nil, Nil) ||
           [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGProfileSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Virtual controller

static const char *const kVGControllerSelectors[] = {
    "dm_virtualPadProxy", "vendorName", "productCategory", "extendedGamepad", "microGamepad",
    "physicalInputProfile", "playerIndex", "setPlayerIndex:", "input", "motion", "light", "haptics",
    "battery", "isAttachedToDevice", "isConnected", NULL,
};

@interface VGVirtualController : NSObject <VGVirtualHandlerOwner>
@property (nonatomic, assign) int vgSlot;
@property (nonatomic, assign) BOOL vgConnected;
@property (nonatomic, strong) VGVirtualExtendedGamepad *vgGamepad;
@property (nonatomic, strong) VGVirtualInputProfile *vgProfile;
@property (nonatomic, strong) VGVirtualButtonInput *vgShare;
@property (nonatomic, assign) uint64_t vgLoggedButtons;
- (instancetype)initWithSlot:(int)slot;
- (void)vgApplyButtons:(uint64_t)buttons lx:(int32_t)lx ly:(int32_t)ly rx:(int32_t)rx ry:(int32_t)ry;
- (void)vgZero;
- (void)vgClearHandlers;
- (void)vgNoteHandlerSet:(BOOL)set;
- (void)vgSetNotifyPending:(BOOL)pending;
- (BOOL)vgNotifyPending;
@end

@implementation VGVirtualController {
    GCControllerPlayerIndex _vgPlayerIndex;
    BOOL _vgNotifyPending;
}

- (instancetype)initWithSlot:(int)slot {
    if ((self = [super init])) {
        _vgSlot = slot;
        _vgPlayerIndex = GCControllerPlayerIndexUnset;
        _vgGamepad = [VGVirtualExtendedGamepad new];
        _vgGamepad.vgController = self;
        _vgShare = [VGVirtualButtonInput new];
        _vgProfile = [VGVirtualInputProfile new];
        _vgProfile.vgButtons = @{
            GCInputButtonHome: (GCControllerButtonInput *)(id)_vgGamepad.vgButtonHome,
            GCInputButtonShare: (GCControllerButtonInput *)(id)_vgShare,
        };
        _vgProfile.vgDpads = @{
            GCInputDirectionPad: (GCControllerDirectionPad *)(id)_vgGamepad.vgDpad,
            GCInputLeftThumbstick: (GCControllerDirectionPad *)(id)_vgGamepad.vgLeftStick,
            GCInputRightThumbstick: (GCControllerDirectionPad *)(id)_vgGamepad.vgRightStick,
        };
    }
    return self;
}

// Marker used by GamepadAdapter / VirtualPadManager / ShellMain.m to tell our proxies from real Bluetooth pads.
- (BOOL)dm_virtualPadProxy { return YES; }

- (NSString *)vendorName { return @"Phone Wireless Gamepad"; }
- (NSString *)productCategory { return @"Switch Pro Controller"; }
- (GCExtendedGamepad *)extendedGamepad { return (GCExtendedGamepad *)(id)_vgGamepad; }
- (GCMicroGamepad *)microGamepad { return nil; }
- (GCPhysicalInputProfile *)physicalInputProfile { return (GCPhysicalInputProfile *)(id)_vgProfile; }
- (GCControllerLiveInput *)input { return nil; }
- (GCMotion *)motion { return nil; }
- (GCDeviceLight *)light { return nil; }
- (GCDeviceHaptics *)haptics { return nil; }
- (GCDeviceBattery *)battery { return nil; }
- (BOOL)isAttachedToDevice { return NO; }
- (BOOL)isConnected { return _vgConnected; }
- (GCControllerPlayerIndex)playerIndex { return _vgPlayerIndex; }
- (void)setPlayerIndex:(GCControllerPlayerIndex)playerIndex { _vgPlayerIndex = playerIndex; }

- (void)vgSetNotifyPending:(BOOL)pending { _vgNotifyPending = pending; }
- (BOOL)vgNotifyPending { return _vgNotifyPending; }

- (void)vgZero {
    [self vgApplyButtons:0 lx:0 ly:0 rx:0 ry:0];
}

- (void)vgNoteHandlerSet:(BOOL)set {
    vg_log(@"%@ P%d", set ? @"handler_set" : @"handler_clear", _vgSlot + 1);
}

// Drops every block the running framework attached, so an old game's handler is never called by the next one.
- (void)vgClearHandlers {
    _vgGamepad.valueChangedHandler = nil;
    _vgGamepad.vgButtonHome.pressedChangedHandler = nil;
    _vgShare.vgPressedChangedHandler = nil;
}

- (void)vgApplyButtons:(uint64_t)b lx:(int32_t)lx ly:(int32_t)ly rx:(int32_t)rx ry:(int32_t)ry {
    VGVirtualExtendedGamepad *g = _vgGamepad;
    // Nintendo labels: dm_pad_labelled() sees "Switch Pro Controller", so dm_pad_face() maps buttonA..buttonY 1:1.
    g.vgButtonA.vgPressed = (b & VG_BTN_A) != 0;
    g.vgButtonB.vgPressed = (b & VG_BTN_B) != 0;
    g.vgButtonX.vgPressed = (b & VG_BTN_X) != 0;
    g.vgButtonY.vgPressed = (b & VG_BTN_Y) != 0;
    g.vgLeftShoulder.vgPressed = (b & VG_BTN_L) != 0;
    g.vgRightShoulder.vgPressed = (b & VG_BTN_R) != 0;
    g.vgLeftTrigger.vgPressed = (b & VG_BTN_ZL) != 0;
    g.vgRightTrigger.vgPressed = (b & VG_BTN_ZR) != 0;
    g.vgButtonMenu.vgPressed = (b & VG_BTN_PLUS) != 0;
    g.vgButtonOptions.vgPressed = (b & VG_BTN_MINUS) != 0;
    g.vgLeftStickButton.vgPressed = (b & VG_BTN_LS) != 0;
    g.vgRightStickButton.vgPressed = (b & VG_BTN_RS) != 0;
    g.vgDpad.vgLeft.vgPressed = (b & VG_BTN_LEFT) != 0;
    g.vgDpad.vgRight.vgPressed = (b & VG_BTN_RIGHT) != 0;
    g.vgDpad.vgUp.vgPressed = (b & VG_BTN_UP) != 0;
    g.vgDpad.vgDown.vgPressed = (b & VG_BTN_DOWN) != 0;
    // The host convention is +Y up (dm_input.h); GameController's stick yAxis is +1 at the top too, so no flip here.
    // DmGamepad.m applies its own radial deadzone on these normalized values.
    g.vgLeftStick.vgXAxis.vgValue = lx / 32767.0f;
    g.vgLeftStick.vgYAxis.vgValue = ly / 32767.0f;
    g.vgRightStick.vgXAxis.vgValue = rx / 32767.0f;
    g.vgRightStick.vgYAxis.vgValue = ry / 32767.0f;
}

- (BOOL)isKindOfClass:(Class)aClass {
    return vg_is_kind(aClass, [GCController class], [NSObject class], Nil, Nil) || [super isKindOfClass:aClass];
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    return vg_sel_in(aSelector, kVGControllerSelectors) || [super respondsToSelector:aSelector];
}
@end

#pragma mark - Registry, swizzle and delivery

typedef NSArray<GCController *> *(*VGControllersIMP)(id, SEL);

static pthread_mutex_t g_vg_lock = PTHREAD_MUTEX_INITIALIZER;
static VGVirtualController *g_vg_controllers[kVGMaxSlots];
static BOOL g_vg_active;
static BOOL g_vg_installed;
static uint64_t g_vg_generation;
static VGControllersIMP g_vg_original_controllers;
static unsigned long long g_vg_queries;
static unsigned long long g_vg_handler_calls;
static void (*g_vg_activate_hook)(void);

static void vg_post(NSNotificationName name, GCController *controller) {
    if ([NSThread isMainThread]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:name object:controller];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:name object:controller];
        });
    }
}

static void vg_post_async(NSNotificationName name, NSArray<GCController *> *controllers) {
    if ([NSThread isMainThread]) {
        for (GCController *c in controllers) [[NSNotificationCenter defaultCenter] postNotificationName:name object:c];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            for (GCController *c in controllers) [[NSNotificationCenter defaultCenter] postNotificationName:name object:c];
        });
    }
}

static NSArray<GCController *> *vg_controllers_impl(id self, SEL _cmd) {
    NSArray<GCController *> *base = g_vg_original_controllers ? g_vg_original_controllers(self, _cmd) : nil;
    NSMutableArray<GCController *> *combined = nil;
    pthread_mutex_lock(&g_vg_lock);
    if (g_vg_active) {
        g_vg_queries++;   // every +[GCController controllers] the running game makes while the proxy is active
        for (int i = 0; i < kVGMaxSlots; i++) {
            VGVirtualController *c = g_vg_controllers[i];
            if (!c || !c.vgConnected) continue;
            if (!combined) combined = base ? [NSMutableArray arrayWithArray:base] : [NSMutableArray array];
            if (![combined containsObject:c]) [combined addObject:(GCController *)(id)c];
        }
    }
    pthread_mutex_unlock(&g_vg_lock);
    if (combined) return combined;
    return base ?: @[];
}

// Re-announces every connected proxy that still has no valueChangedHandler, at 0.5 s, 1.5 s and 3.0 s after activation.
// A game whose DmGamepad installs its notification observers after the first connect notification (or which reads
// +controllers only later) then still picks the already-joined phones up; proxies the game already listens to are
// left alone, so there is no duplicate work in the normal order.
static void vg_reannounce(uint64_t generation, double at) {
    NSMutableArray<VGVirtualController *> *pending = [NSMutableArray array];
    pthread_mutex_lock(&g_vg_lock);
    if (!g_vg_active || generation != g_vg_generation) {
        pthread_mutex_unlock(&g_vg_lock);
        return;
    }
    for (int i = 0; i < kVGMaxSlots; i++) {
        VGVirtualController *c = g_vg_controllers[i];
        if (c && c.vgConnected && c.vgGamepad.valueChangedHandler == nil) [pending addObject:c];
    }
    pthread_mutex_unlock(&g_vg_lock);
    for (VGVirtualController *c in pending) {
        vg_log(@"reannounce P%d (no handler) @%.1fs", c.vgSlot + 1, at);
        vg_post(GCControllerDidConnectNotification, (GCController *)(id)c);
    }
    if (at >= 3.0) {
        for (VGVirtualController *c in pending) {
            if (c.vgGamepad.valueChangedHandler == nil) vg_log(@"handler_missing P%d after 3.0s", c.vgSlot + 1);
        }
    }
}

int dm_shell_vpad_activate(void) {
    pthread_mutex_lock(&g_vg_lock);
    if (!g_vg_installed) {
        Method method = class_getClassMethod([GCController class], @selector(controllers));
        if (method) {
            g_vg_original_controllers = (VGControllersIMP)method_setImplementation(method, (IMP)vg_controllers_impl);
            g_vg_installed = g_vg_original_controllers != NULL;
        }
    }
    if (g_vg_installed) {
        g_vg_active = YES;
        g_vg_generation += 1;
    }
    int ok = g_vg_installed ? 1 : 0;
    uint64_t generation = g_vg_generation;
    pthread_mutex_unlock(&g_vg_lock);
    if (!ok) {
        vg_log(@"activate FAILED (no +[GCController controllers] method)");
        return 0;
    }
    vg_log(@"activate ok");
    // Publish already-joined phones into the registry now (no 0.4 s wait for the heartbeat tick): the game's first
    // +[GCController controllers] scan and DmGamepad's init-time padsChanged:nil then already find them.
    void (*hook)(void) = NULL;
    pthread_mutex_lock(&g_vg_lock);
    hook = g_vg_activate_hook;
    pthread_mutex_unlock(&g_vg_lock);
    if (hook) hook();
    static const double kCheckAt[] = { 0.5, 1.5, 3.0 };
    for (int i = 0; i < 3; i++) {
        double delay = kCheckAt[i];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            vg_reannounce(generation, delay);
        });
    }
    return 1;
}

void dm_shell_vpad_set_activate_hook(void (*hook)(void)) {
    pthread_mutex_lock(&g_vg_lock);
    g_vg_activate_hook = hook;
    pthread_mutex_unlock(&g_vg_lock);
}

void dm_shell_vpad_deactivate(void) {
    NSMutableArray<GCController *> *gone = [NSMutableArray array];
    NSMutableArray<VGVirtualController *> *clear = [NSMutableArray array];
    pthread_mutex_lock(&g_vg_lock);
    g_vg_active = NO;
    g_vg_generation += 1;   // cancels pending re-announcements of this activation
    for (int i = 0; i < kVGMaxSlots; i++) {
        VGVirtualController *c = g_vg_controllers[i];
        if (!c) continue;
        if (c.vgConnected) {
            c.vgConnected = NO;
            [c vgZero];
            [gone addObject:(GCController *)(id)c];
        }
        [clear addObject:c];
    }
    pthread_mutex_unlock(&g_vg_lock);
    if (gone.count || clear.count) vg_log(@"deactivate (%lu connected)", (unsigned long)gone.count);
    if (gone.count) vg_post_async(GCControllerDidDisconnectNotification, gone);
    // The framework's disconnect observer has run by now (inline on the main thread, else posted above): drop its blocks.
    for (VGVirtualController *c in clear) [c vgClearHandlers];
}

bool dm_shell_vpad_is_virtual(const void *object) {
    if (!object) return false;
    return [(__bridge id)object isKindOfClass:[VGVirtualController class]];
}

// Delivers one state change to the framework: the extended gamepad's valueChangedHandler runs on the main thread
// (inline when already there, so a button press reaches hle_hid.c in the same turn). Several state frames that
// arrive before the handler runs are coalesced: read_pad() always reads the proxy's latest values.
static void vg_deliver_change(VGVirtualController *c) {
    void (^deliver)(void) = ^{
        VGVirtualExtendedGamepad *gamepad = nil;
        BOOL connected = NO;
        pthread_mutex_lock(&g_vg_lock);
        if (c.vgConnected) {
            gamepad = c.vgGamepad;
            connected = YES;
        }
        [c vgSetNotifyPending:NO];
        pthread_mutex_unlock(&g_vg_lock);
        if (!connected || !gamepad) return;
        void (^handler)(GCExtendedGamepad *, GCControllerElement *) = gamepad.valueChangedHandler;
        if (handler) {
            pthread_mutex_lock(&g_vg_lock);
            g_vg_handler_calls++;
            pthread_mutex_unlock(&g_vg_lock);
            handler((GCExtendedGamepad *)gamepad, (GCControllerElement *)gamepad);
        }
    };
    if ([NSThread isMainThread]) deliver();
    else dispatch_async(dispatch_get_main_queue(), deliver);
}

void dm_shell_vpad_set(int slot, int connected, uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry) {
    if (slot < 0 || slot >= kVGMaxSlots) return;
    VGVirtualController *c = nil;
    BOOL becameConnected = NO, becameDisconnected = NO, notify = NO, logState = NO;
    pthread_mutex_lock(&g_vg_lock);
    if (!g_vg_controllers[slot]) g_vg_controllers[slot] = [[VGVirtualController alloc] initWithSlot:slot];
    c = g_vg_controllers[slot];
    BOOL was = c.vgConnected;
    if (connected) {
        [c vgSetNotifyPending:NO];   // values are applied before the block below; read_pad sees them
        c.vgConnected = YES;
        [c vgApplyButtons:buttons lx:lx ly:ly rx:rx ry:ry];
        if (!was) {
            becameConnected = YES;
            c.vgLoggedButtons = buttons;
        } else if (g_vg_active && ![c vgNotifyPending]) {
            [c vgSetNotifyPending:YES];
            notify = YES;
            if (buttons != c.vgLoggedButtons) {
                c.vgLoggedButtons = buttons;
                logState = YES;
            }
        }
    } else {
        if (was) {
            c.vgConnected = NO;
            becameDisconnected = YES;
        }
        [c vgZero];
    }
    pthread_mutex_unlock(&g_vg_lock);

    if (becameConnected) {
        // Add-to-list already happened under the lock; the framework's observer runs on the main thread right away
        // (padsChanged -> pads_slotted -> read_pad), so the initial state reaches the game without an extra tick.
        vg_log(@"connect P%d b=0x%llx", slot + 1, (unsigned long long)buttons);
        vg_post(GCControllerDidConnectNotification, (GCController *)(id)c);
    } else if (becameDisconnected) {
        vg_log(@"disconnect P%d", slot + 1);
        vg_post(GCControllerDidDisconnectNotification, (GCController *)(id)c);
        [c vgClearHandlers];
    } else if (notify) {
        if (logState) vg_log(@"state_push P%d b=0x%llx", slot + 1, (unsigned long long)buttons);
        vg_deliver_change(c);
    }
}

void dm_shell_vpad_diag(int *active, int *allocated, unsigned long long *queries, int *handlers, unsigned long long *calls) {
    int a = 0, al = 0, h = 0;
    unsigned long long q = 0, ca = 0;
    pthread_mutex_lock(&g_vg_lock);
    q = g_vg_queries;
    ca = g_vg_handler_calls;
    for (int i = 0; i < kVGMaxSlots; i++) {
        VGVirtualController *c = g_vg_controllers[i];
        if (!c) continue;
        al++;
        if (c.vgConnected) {
            a++;
            if (c.vgGamepad.valueChangedHandler != nil) h++;
        }
    }
    pthread_mutex_unlock(&g_vg_lock);
    if (active) *active = a;
    if (allocated) *allocated = al;
    if (queries) *queries = q;
    if (handlers) *handlers = h;
    if (calls) *calls = ca;
}

int dm_shell_vpad_events(char *buf, int buf_len) {
    char tmp[kVGEventSlots * (kVGEventCap + 2)];
    int len = 0;
    tmp[0] = '\0';
    pthread_mutex_lock(&g_vg_evlock);
    int start = (g_vg_event_head - g_vg_event_count + kVGEventSlots) % kVGEventSlots;
    for (int i = 0; i < g_vg_event_count; i++) {
        const char *e = g_vg_events[(start + i) % kVGEventSlots];
        int n = snprintf(tmp + len, sizeof(tmp) - (size_t)len, "%s%s", i ? "\n" : "", e);
        if (n < 0 || len + n >= (int)sizeof(tmp)) break;
        len += n;
    }
    pthread_mutex_unlock(&g_vg_evlock);
    if (buf && buf_len > 0) {
        int copy = len < buf_len - 1 ? len : buf_len - 1;
        memcpy(buf, tmp, (size_t)copy);
        buf[copy] = '\0';
    }
    return len;
}
