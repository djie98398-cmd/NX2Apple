// Same-process GameController compatibility bridge for the wireless phone gamepad (VirtualPadManager,
// ShellControllers). Only used while a game framework is running without the exported dm_pad_set_player /
// dm_pad_players hooks (dm_shell_pad_state() == DM_SHELL_PAD_PROXY): the framework's DmGamepad.m then sees each
// joined phone as a virtual GCController through the usual GameController surface, so old game builds accept
// phone players without being rebuilt.
//
//   +[GCController controllers]            swizzled: system controllers followed by the joined virtual ones
//   GCControllerDidConnect / DidDisconnect posted on the main thread with the virtual controller as object
//   GCExtendedGamepad.valueChangedHandler  called on the main thread after each state change
//
// Board-5: the proxies are plain NSObject subclasses that answer isKindOfClass: / respondsToSelector: for the
// GameController classes and selectors the engine reads; no system GameController initializer is called.
// Activation re-announces connected proxies that still have no valueChangedHandler at 0.5 s, 1.5 s and 3.0 s.
//
// Nothing here links engine code: the button bits are the DM_BTN_* layout of engine/dm/host/dm_input.h and the
// sticks are -32767...32767 with +Y up, as documented in ShellEngine.h.
#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Installs the +[GCController controllers] swizzle once and enables delivery of virtual controllers. Idempotent;
// returns 1 when the proxy is in place. Call on the launch path before the game framework starts.
int dm_shell_vpad_activate(void);
// Removes every virtual controller (posting the disconnect notifications, dropping the framework's handler blocks)
// and stops delivery; the swizzle stays installed for the process lifetime and simply returns the system controllers
// while inactive.
void dm_shell_vpad_deactivate(void);
// Publishes one phone slot (0..7 = players 1..8). connected=1 joins it (connect notification on first publish),
// connected=0 leaves it (disconnect notification, state zeroed). buttons = DM_BTN_* mask, sticks -32767..32767.
void dm_shell_vpad_set(int slot, int connected, uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry);
// 1 for an object created by this module (our virtual GCController), 0 for anything else (real controllers).
bool dm_shell_vpad_is_virtual(const void *object);
// Registers a C function called synchronously at the end of dm_shell_vpad_activate(), after the swizzle is live and
// the proxy is active (main thread). VirtualPadManager uses it to publish already-joined phones without waiting for
// the next 0.4 s tick. NULL clears it; the hook is not retained.
void dm_shell_vpad_set_activate_hook(void (*hook)(void));

// Diagnostics for the iPad panel (all out pointers optional):
//   active     connected proxies (non-nil objects the running game can see)
//   allocated  proxy objects ever created (slots 0..7, reused across games)
//   queries    +[GCController controllers] calls answered while the proxy is active
//   handlers   connected proxies whose valueChangedHandler is currently set by the game
//   calls      times a non-nil valueChangedHandler was invoked by a phone state change
void dm_shell_vpad_diag(int *active, int *allocated, unsigned long long *queries, int *handlers, unsigned long long *calls);
// Copies the last 10 diagnostic events ("  12.34s handler_set P1"), oldest first, newline separated and NUL
// terminated, into buf (at most buf_len bytes). Returns the length the full text needs (like snprintf).
int dm_shell_vpad_events(char *buf, int buf_len);

#ifdef __cplusplus
}
#endif
