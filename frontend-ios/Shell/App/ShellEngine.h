// Route C shell: the engine side of Play (ShellMain.m), called by ShellApp.swift's EngineGameLauncher. See ShellMain.m.
#pragma once

#include <stdbool.h>
#include <stdint.h>

#define DM_SHELL_GLUE_VERSION 1

// Sets the log, the environment (keys[i]=values[i], overwriting) and the working folder, dlopens the game's framework, hands its mach
// header to the loader and starts the host's early loading with argv. NULL on success, else a message for the player (the log has
// the details). Once per process.
const char *dm_shell_start_game(const char *const *keys, const char *const *values, int n, const char *const *argv, int argc,
                                const char *executable, const char *marker, const char *log_path, const char *cwd,
                                const char *game_id);
// Runs off the main thread before loading a game framework to push compressed background apps out of physical RAM while preserving headroom.
void dm_shell_purge_memory(int limit_mb);
// After a successful start: the window shows front_ios.m's game view, which starts the game.
void dm_shell_present_game(void);
// Title ID of the currently running game, or NULL when back in the library.
const char *dm_shell_active_game_id(void);
// Requests the running game framework to quit gracefully back to the library.
void dm_shell_request_stop_game(void);

// Wireless virtual gamepad (VirtualPadManager, ShellControllers): dm_shell_start_game resolves the running framework's
// dm_pad_set_player and dm_pad_players with dlsym on its dlopen handle and binds them here; the Swift side writes the
// phone slots through these thread-safe entry points. dm_shell_pad_state reports what is bound so the UI can say
// whether a running framework exports the hooks at all.
#define DM_SHELL_PAD_NONE 0            // no game running
#define DM_SHELL_PAD_READY 1           // hooks resolved; set_player / set_players reach hle_hid.c (direct injection)
#define DM_SHELL_PAD_UNSUPPORTED 2     // a game is running, its framework exports no pad hooks and the proxy failed
#define DM_SHELL_PAD_PROXY 3           // a game is running, its framework exports no pad hooks; the GCController proxy is active
int dm_shell_pad_state(void);
// player 0..7 (player 1..8), buttons = DM_BTN_* mask (dm_input.h), sticks -32767..32767 (+Y up). False when no hook is bound.
bool dm_shell_pad_set_player(int player, uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry);
// bit p: player p + 1 has a controller (player 1 always counts; hle_hid.c dm_pad_players). False when no hook is bound.
bool dm_shell_pad_set_players(uint32_t mask);

// Compatibility rail (VirtualGCControllerProxy.m), used while dm_shell_pad_state() == DM_SHELL_PAD_PROXY: the phone
// slots are published as virtual GCControllers so a game framework built without the exported dm_pad_* hooks still
// receives them through DmGamepad.m. Same slot / button / stick conventions as dm_shell_pad_set_player.
// Installs the +[GCController controllers] swizzle once and enables delivery; returns 1 when the proxy is in place.
int dm_shell_vpad_activate(void);
// connected=0 removes the slot (disconnect notification, pad zeroed and released).
void dm_shell_vpad_set(int slot, int connected, uint64_t buttons, int32_t lx, int32_t ly, int32_t rx, int32_t ry);
// Removes every virtual controller (posting the disconnect notifications); called when a game returns to the library.
void dm_shell_vpad_deactivate(void);
// 1 when the object is one of our virtual GCControllers (so the shell does not count it as a physical Bluetooth pad).
bool dm_shell_vpad_is_virtual(const void *object);
// Runs the registered hook synchronously at the end of dm_shell_vpad_activate() (main thread, after +[GCController
// controllers] is live): VirtualPadManager publishes every already-joined phone into the proxy registry right there.
void dm_shell_vpad_set_activate_hook(void (*hook)(void));
// Live counters of the compatibility proxy for the panel's diagnostics section: connected proxies, allocated proxies,
// +[GCController controllers] queries by the running game, connected proxies with a valueChangedHandler, and the total
// valueChangedHandler calls delivered. NULL pointers are ignored. Safe to call on any thread at any time.
void dm_shell_vpad_diag(int *active, int *allocated, unsigned long long *queries, int *handlers, unsigned long long *calls);
// Copies the newline-separated ring of the last 10 key events (oldest first) into buf (NUL-terminated) and returns
// its full length (the events without a buffer still fit). Pass NULL / 0 to ask only for the length.
int dm_shell_vpad_events(char *buf, int buf_len);
