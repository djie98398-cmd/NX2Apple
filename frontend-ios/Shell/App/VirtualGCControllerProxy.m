// See VirtualGCControllerProxy.h. Everything the engine's DmGamepad.m / pad_apple.h / front_ios.m / haptics_apple.m /
// motion_apple.h / ShellMain.m touch on a GCController is implemented here (audit in the board-3 report):
//   GCController: productCategory, vendorName, extendedGamepad, microGamepad, physicalInputProfile, playerIndex,
//                 input, motion, light, haptics, battery, isAttachedToDevice, +controllers
//   GCExtendedGamepad: buttonA/B/X/Y, leftShoulder, rightShoulder, leftTrigger, rightTrigger, buttonHome,
//                 buttonOptions, buttonMenu, leftThumbstickButton, rightThumbstickButton, dpad, leftThumbstick,
//                 rightThumbstick, valueChangedHandler
//   GCControllerButtonInput: isPressed, value, pressedChangedHandler (inherited storage)
//   GCControllerDirectionPad: up/down/left/right, xAxis, yAxis
//   GCControllerAxisInput: value
// Unsupported hardware properties (motion, light, haptics, battery, input) return nil, which every engine caller
// handles as "no gyro", "no haptics", "no battery" and "not a lone Joy-Con".
#import "VirtualGCControllerProxy.h"

#import <GameController/GameController.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <pthread.h>

// DM_BTN_* of engine/dm/host/dm_input.h (kept literal: the shell executable links no engine headers).
enum {
    VG_BTN_A = 1u << 0, VG_BTN_B = 1u << 1, VG_BTN_X = 1u << 2, VG_BTN_Y = 1u << 3,
    VG_BTN_LS = 1u << 4, VG_BTN_RS = 1u << 5, VG_BTN_L = 1u << 6, VG_BTN_R = 1u << 7,
    VG_BTN_ZL = 1u << 8, VG_BTN_ZR = 1u << 9, VG_BTN_PLUS = 1u << 10, VG_BTN_MINUS = 1u << 11,
    VG_BTN_LEFT = 1u << 12, VG_BTN_UP = 1u << 13, VG_BTN_RIGHT = 1u << 14, VG_BTN_DOWN = 1u << 15,
};

static const int kVGMaxSlots = 8;

#pragma mark - Button, axis and direction pad proxies

@interface VGVirtualButtonInput : GCControllerButtonInput
@property (nonatomic, assign) BOOL vgPressed;
@end

@implementation VGVirtualButtonInput
- (BOOL)isPressed { return _vgPressed; }
- (float)value { return _vgPressed ? 1.0f : 0.0f; }
@end

@interface VGVirtualAxisInput : GCControllerAxisInput
@property (nonatomic, assign) float vgValue;
@end

@implementation VGVirtualAxisInput
- (float)value { return _vgValue; }
@end

@interface VGVirtualDirectionPad : GCControllerDirectionPad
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
- (GCControllerButtonInput *)up { return _vgUp; }
- (GCControllerButtonInput *)down { return _vgDown; }
- (GCControllerButtonInput *)left { return _vgLeft; }
- (GCControllerButtonInput *)right { return _vgRight; }
- (GCControllerAxisInput *)xAxis { return _vgXAxis; }
- (GCControllerAxisInput *)yAxis { return _vgYAxis; }
@end

#pragma mark - Extended gamepad proxy

@interface VGVirtualExtendedGamepad : GCExtendedGamepad
@property (nonatomic, weak) GCController *vgController;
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
- (GCController *)controller { return _vgController; }
- (GCControllerButtonInput *)buttonA { return _vgButtonA; }
- (GCControllerButtonInput *)buttonB { return _vgButtonB; }
- (GCControllerButtonInput *)buttonX { return _vgButtonX; }
- (GCControllerButtonInput *)buttonY { return _vgButtonY; }
- (GCControllerButtonInput *)leftShoulder { return _vgLeftShoulder; }
- (GCControllerButtonInput *)rightShoulder { return _vgRightShoulder; }
- (GCControllerButtonInput *)leftTrigger { return _vgLeftTrigger; }
- (GCControllerButtonInput *)rightTrigger { return _vgRightTrigger; }
- (GCControllerButtonInput *)buttonMenu { return _vgButtonMenu; }
- (GCControllerButtonInput *)buttonOptions { return _vgButtonOptions; }
- (GCControllerButtonInput *)buttonHome { return _vgButtonHome; }
- (GCControllerButtonInput *)leftThumbstickButton { return _vgLeftStickButton; }
- (GCControllerButtonInput *)rightThumbstickButton { return _vgRightStickButton; }
- (GCControllerDirectionPad *)dpad { return _vgDpad; }
- (GCControllerDirectionPad *)leftThumbstick { return _vgLeftStick; }
- (GCControllerDirectionPad *)rightThumbstick { return _vgRightStick; }
- (void (^)(GCExtendedGamepad *, GCControllerElement *))valueChangedHandler { return _vgValueChanged; }
- (void)setValueChangedHandler:(void (^)(GCExtendedGamepad *, GCControllerElement *))handler { _vgValueChanged = [handler copy]; }
@end

#pragma mark - Physical input profile proxy

@interface VGVirtualInputProfile : GCPhysicalInputProfile
// Only the two slots DmGamepad.m's pad_listen / pad_unlisten touch: Home (quit prompt) and Capture/Share.
@property (nonatomic, copy) NSDictionary<GCInputButtonName, GCControllerButtonInput *> *vgButtons;
@end

@implementation VGVirtualInputProfile
- (NSDictionary<GCInputButtonName, GCControllerButtonInput *> *)buttons { return _vgButtons; }
@end

#pragma mark - Virtual controller

@interface VGVirtualController : GCController
@property (nonatomic, assign) int vgSlot;
@property (nonatomic, assign) BOOL vgConnected;
@property (nonatomic, strong) VGVirtualExtendedGamepad *vgGamepad;
@property (nonatomic, strong) VGVirtualInputProfile *vgProfile;
- (instancetype)initWithSlot:(int)slot;
- (void)vgApplyButtons:(uint64_t)buttons lx:(int32_t)lx ly:(int32_t)ly rx:(int32_t)rx ry:(int32_t)ry;
- (void)vgZero;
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
        _vgProfile = [VGVirtualInputProfile new];
        _vgProfile.vgButtons = @{
            GCInputButtonHome: _vgGamepad.vgButtonHome,
            GCInputButtonShare: [VGVirtualButtonInput new],
        };
    }
    return self;
}

// Marker used by GamepadAdapter / VirtualPadManager / ShellMain.m to tell our proxies from real Bluetooth pads.
- (BOOL)dm_virtualPadProxy { return YES; }

- (NSString *)vendorName { return @"Phone Wireless Gamepad"; }
- (NSString *)productCategory { return @"Switch Pro Controller"; }
- (GCExtendedGamepad *)extendedGamepad { return _vgGamepad; }
- (GCMicroGamepad *)microGamepad { return nil; }
- (GCPhysicalInputProfile *)physicalInputProfile { return _vgProfile; }
- (GCControllerLiveInput *)input { return nil; }
- (GCMotion *)motion { return nil; }
- (GCDeviceLight *)light { return nil; }
- (GCDeviceHaptics *)haptics { return nil; }
- (GCDeviceBattery *)battery { return nil; }
- (BOOL)isAttachedToDevice { return NO; }
- (GCControllerPlayerIndex)playerIndex { return _vgPlayerIndex; }
- (void)setPlayerIndex:(GCControllerPlayerIndex)playerIndex { _vgPlayerIndex = playerIndex; }

- (void)vgSetNotifyPending:(BOOL)pending { _vgNotifyPending = pending; }
- (BOOL)vgNotifyPending { return _vgNotifyPending; }

- (void)vgZero {
    [_vgGamepad vgApplyButtons:0 lx:0 ly:0 rx:0 ry:0];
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
@end

#pragma mark - Registry, swizzle and delivery

typedef NSArray<GCController *> *(*VGControllersIMP)(id, SEL);

static pthread_mutex_t g_vg_lock = PTHREAD_MUTEX_INITIALIZER;
static VGVirtualController *g_vg_controllers[kVGMaxSlots];
static BOOL g_vg_active;
static BOOL g_vg_installed;
static VGControllersIMP g_vg_original_controllers;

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
        for (int i = 0; i < kVGMaxSlots; i++) {
            VGVirtualController *c = g_vg_controllers[i];
            if (!c || !c.vgConnected) continue;
            if (!combined) combined = base ? [NSMutableArray arrayWithArray:base] : [NSMutableArray array];
            if (![combined containsObject:c]) [combined addObject:c];
        }
    }
    pthread_mutex_unlock(&g_vg_lock);
    if (combined) return combined;
    return base ?: @[];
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
    if (g_vg_installed) g_vg_active = YES;
    int ok = g_vg_installed ? 1 : 0;
    pthread_mutex_unlock(&g_vg_lock);
    return ok;
}

void dm_shell_vpad_deactivate(void) {
    NSMutableArray<GCController *> *gone = [NSMutableArray array];
    pthread_mutex_lock(&g_vg_lock);
    g_vg_active = NO;
    for (int i = 0; i < kVGMaxSlots; i++) {
        VGVirtualController *c = g_vg_controllers[i];
        if (c && c.vgConnected) {
            c.vgConnected = NO;
            [c vgZero];
            [gone addObject:c];
        }
    }
    pthread_mutex_unlock(&g_vg_lock);
    if (gone.count) vg_post_async(GCControllerDidDisconnectNotification, gone);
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
        if (handler) handler(gamepad, (GCControllerElement *)gamepad);
    };
    if ([NSThread isMainThread]) deliver();
    else dispatch_async(dispatch_get_main_queue(), deliver);
}

void dm_shell_vpad_set(int slot, int connected, uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry) {
    if (slot < 0 || slot >= kVGMaxSlots) return;
    VGVirtualController *c = nil;
    BOOL becameConnected = NO, becameDisconnected = NO, notify = NO;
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
        } else if (g_vg_active && ![c vgNotifyPending]) {
            [c vgSetNotifyPending:YES];
            notify = YES;
        }
    } else {
        if (was) {
            c.vgConnected = NO;
            becameDisconnected = YES;
        } else {
            c.vgConnected = NO;
        }
        [c vgZero];
    }
    pthread_mutex_unlock(&g_vg_lock);

    if (becameConnected) {
        // Add-to-list already happened under the lock; the framework's observer runs on the main thread right away
        // (padsChanged -> pads_slotted -> read_pad), so the initial state reaches the game without an extra tick.
        vg_post(GCControllerDidConnectNotification, c);
    } else if (becameDisconnected) {
        vg_post(GCControllerDidDisconnectNotification, c);
    } else if (notify) {
        vg_deliver_change(c);
    }
}
