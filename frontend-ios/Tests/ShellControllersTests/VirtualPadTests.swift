import XCTest
import ShellUI
@testable import ShellControllers

/// The pure rules of the wireless phone gamepad: wire parsing, the engine's bit/axis scale, slot allocation and the
/// merged player mask. No Network listener or GameController hardware is touched.
final class VirtualPadTests: XCTestCase {
    func testButtonBitsAndAxesMatchTheEngine() {
        let state = VirtualPadState(buttons: [.a, .x, .zl, .down], lx: 1, ly: -1, rx: 0.5, ry: 0)
        let values = state.dmValues()
        XCTAssertEqual(values.buttons, (1 << 0) | (1 << 2) | (1 << 8) | (1 << 15))
        XCTAssertEqual(values.lx, 32767)
        XCTAssertEqual(values.ly, -32767)
        XCTAssertEqual(values.rx, 16384, "0.5 rounds to half of 32767")
        XCTAssertEqual(values.ry, 0)
        XCTAssertEqual(VirtualPadState(lx: 9, ly: -9).dmValues().lx, 32767, "axes are clamped to -1...1")
        XCTAssertEqual(VirtualPadState(ly: -9).dmValues().ly, -32767)
    }

    func testStateParsesIntegerStringNamesAndArray() {
        let expected = VirtualPadState(buttons: [.a, .b], lx: 0.5)
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":3,"lx":0.5}"#), .state(expected, rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":"3","lx":0.5}"#), .state(expected, rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":"0x3","lx":0.5}"#), .state(expected, rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":"A+B","lx":0.5}"#), .state(expected, rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":["A","b"],"lx":0.5}"#), .state(expected, rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"state","buttons":1,"ly":-1,"rtt":12}"#),
                       .state(VirtualPadState(buttons: [.a], ly: -1), rttMs: 12))
    }

    func testJoinPingAndUnknown() {
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"join","pin":1234,"name":"Alan"}"#), .join(pin: "1234", name: "Alan"))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"ping","id":7}"#), .ping(id: .number(7), rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"ping","t":"abc"}"#), .ping(id: .text("abc"), rttMs: nil))
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"leave"}"#), .leave)
        XCTAssertEqual(VirtualPadClientMessage.parse(text: #"{"type":"nope"}"#), .unknown(type: "nope"))
        XCTAssertNil(VirtualPadClientMessage.parse(text: "not json"))
    }

    func testWelcomeCarriesSlotAndTimeout() {
        let text = VirtualPadServerMessage.welcome(slot: 3, name: "Alan", pinRequired: true, locked: false).jsonString()
        XCTAssertTrue(text.contains("\"type\":\"welcome\""))
        XCTAssertTrue(text.contains("\"slot\":3"))
        XCTAssertTrue(text.contains("\"heartbeatTimeoutMs\":2500"))
        XCTAssertTrue(VirtualPadServerMessage.kicked(reason: "timeout").jsonString().contains("\"reason\":\"timeout\""))
        XCTAssertTrue(VirtualPadServerMessage.pong(id: .number(7), slot: 3).jsonString().contains("\"id\":7"))
    }

    func testSlotAllocationFillsP1ToP8InOrder() {
        // Slot numbers here are 1-based; physicalSlots is the 0-based player index set of physicalOccupiedSlots()
        // (index 0 = slot 1), matching DmGamepad's pad_slots which hands physical pads the lowest slots first.
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: []), 1, "first phone is P1")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [1], physicalSlots: []), 2)
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [1, 2], physicalSlots: []), 3)
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [2], physicalSlots: []), 1, "fills the lowest free slot")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: [0]), 2,
                       "physical index 0 holds slot 1, so the first phone takes P2")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: [0, 1]), 3,
                       "physical indices 0 and 1 hold slots 1 and 2")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [2], physicalSlots: [0]), 3)
        // Eight phones joining one after another get P1...P8.
        var taken: Set<Int> = []
        var order: [Int] = []
        for _ in 0..<8 {
            guard let slot = VirtualPadManager.allocateSlot(takenVirtual: taken, physicalSlots: []) else { break }
            taken.insert(slot)
            order.append(slot)
        }
        XCTAssertEqual(order, [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: [0, 1, 2, 3, 4, 5]), 7,
                       "six physical pads hold slots 1-6, the first phone takes P7")
        XCTAssertNil(VirtualPadManager.allocateSlot(takenVirtual: [7, 8], physicalSlots: [0, 1, 2, 3, 4, 5]),
                     "physical slots 1-6 plus phones on 7 and 8 leave nothing free")
        XCTAssertNil(VirtualPadManager.allocateSlot(takenVirtual: [1, 2, 3, 4, 5, 6, 7, 8], physicalSlots: []))
    }

    func testMergedMaskKeepsPlayerOneAndPhysicalSlots() {
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [], physicalCount: 0), 0b0000_0001)
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [1], physicalCount: 0), 0b0000_0001,
                       "player 1 is always in the mask, a phone on P1 adds nothing")
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [1, 2], physicalCount: 0), 0b0000_0011)
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [8], physicalCount: 0), 0b1000_0001)
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [8], physicalCount: 2), 0b1000_0011)
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [8, 7], physicalCount: 9), 0xFF)
    }

    func testNameSanitizing() {
        XCTAssertEqual(VirtualPadManager.sanitized(name: "  Alan\n"), "Alan")
        XCTAssertEqual(VirtualPadManager.sanitized(name: "   "), "Phone")
        XCTAssertEqual(VirtualPadManager.sanitized(name: nil), "Phone")
        XCTAssertEqual(VirtualPadManager.sanitized(name: String(repeating: "a", count: 40)).count, VirtualPadProtocol.nameMaxLength)
        XCTAssertEqual(VirtualPadManager.makePIN().count, 4)
    }

    // MARK: Dual-rail injection (direct hooks vs GCController compatibility proxy)

    func testInjectionStateRawValuesMatchShellEngineHeader() {
        // ShellEngine.h: DM_SHELL_PAD_NONE 0, DM_SHELL_PAD_READY 1, DM_SHELL_PAD_UNSUPPORTED 2, DM_SHELL_PAD_PROXY 3.
        XCTAssertEqual(VirtualPadInjectionState.none.rawValue, 0)
        XCTAssertEqual(VirtualPadInjectionState.ready.rawValue, 1)
        XCTAssertEqual(VirtualPadInjectionState.unsupported.rawValue, 2)
        XCTAssertEqual(VirtualPadInjectionState.proxy.rawValue, 3)
        XCTAssertEqual(VirtualPadInjectionState(rawValue: 3), .proxy, "dm_shell_pad_state() == 3 routes phones to the proxy")
        XCTAssertNil(VirtualPadInjectionState(rawValue: 9))
    }

    func testQRCodeLinkCarriesPinOnlyWhenEnabledAndIncluded() {
        let base = "http://192.168.1.20:8765/"
        XCTAssertEqual(VirtualPadManager.qrLink(base: base, pinEnabled: true, includePin: true, pin: "0427"), base + "?pin=0427")
        XCTAssertEqual(VirtualPadManager.qrLink(base: base, pinEnabled: true, includePin: false, pin: "0427"), base,
                       "PIN hidden from the QR code")
        XCTAssertEqual(VirtualPadManager.qrLink(base: base, pinEnabled: false, includePin: true, pin: "0427"), base,
                       "no PIN required")
        XCTAssertEqual(VirtualPadManager.qrLink(base: "", pinEnabled: true, includePin: true, pin: "0427"), "")
        XCTAssertEqual(VirtualPadManager.qrLink(base: base + "?x=1", pinEnabled: true, includePin: true, pin: "0427"),
                       base + "?x=1&pin=0427")
        XCTAssertEqual(VirtualPadManager.qrLink(base: base, pinEnabled: true, includePin: true, pin: ""), base)
    }

    func testVirtualProxyMarkerSeparatesPhonesFromPhysicalControllers() {
        XCTAssertEqual(VirtualPadManager.virtualProxyMarker, "dm_virtualPadProxy")
        XCTAssertFalse(VirtualPadManager.isVirtualObject(NSObject()), "a real controller never answers the proxy marker")
        XCTAssertTrue(VirtualPadManager.isVirtualObject(TaggedVirtualPad()), "the ObjC compatibility proxy answers the marker")
        // The adapter and physicalControllerCount both route through isVirtualController(_: GCController), which
        // forwards to the marker test; the selector name is the one VGVirtualController implements.
        // The ObjC proxy classes are plain NSObject subclasses (VirtualGCControllerProxy.m): alloc/init never calls a
        // system GameController initializer, so the objects are always non-nil; the marker selector is answered by
        // respondsToSelector: overrides on those NSObject subclasses, mirrored by TaggedVirtualPad here.
        XCTAssertTrue(TaggedVirtualPad().responds(to: NSSelectorFromString(VirtualPadManager.virtualProxyMarker)))
        XCTAssertFalse(NSObject().responds(to: NSSelectorFromString(VirtualPadManager.virtualProxyMarker)))
    }

    // MARK: Phone → library ShellInput conversion

    func testShellInputMapsPhoneButtonsAndLAndR() {
        XCTAssertEqual(VirtualPadShellInput.action(for: .a), .activate)
        XCTAssertEqual(VirtualPadShellInput.action(for: .b), .back)
        XCTAssertEqual(VirtualPadShellInput.action(for: .x), .settings, "X opens the game's settings")
        XCTAssertEqual(VirtualPadShellInput.action(for: .plus), .settings, "Plus/Start acts as Menu")
        XCTAssertEqual(VirtualPadShellInput.action(for: .y), .controllers, "Y opens Controllers")
        XCTAssertEqual(VirtualPadShellInput.action(for: .minus), .shellSettings, "Minus acts as Options")
        XCTAssertNil(VirtualPadShellInput.action(for: .l), "L/R are directions, not button actions")
        XCTAssertNil(VirtualPadShellInput.action(for: .zl))
        let actions = VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.a, .l]))
        XCTAssertEqual(Set(actions.keys), ["btn.1", "l"])
        XCTAssertEqual(actions["btn.1"], .activate)
        XCTAssertEqual(actions["l"], .left)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.r]))["r"], .right)
    }

    func testShellInputDirectionUsesDpadOrLeftStickWithDeadzone() {
        // D-pad beats the stick on the same axis, like GamepadAdapter.state(of:).
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.up]))["dir"], .up)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.down]))["dir"], .down)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.left]))["dir"], .left)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.right]))["dir"], .right)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(lx: -0.9, ly: 0.1))["dir"], .left)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(lx: 0.2, ly: 0.8))["dir"], .up)
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(lx: 0.1, ly: -0.7))["dir"], .down)
        XCTAssertNil(VirtualPadShellInput.currentActions(for: VirtualPadState(lx: 0.49, ly: 0.49))["dir"],
                     "inside the deadzone nothing is held")
        XCTAssertNil(VirtualPadShellInput.currentActions(for: VirtualPadState(lx: 0.5, ly: 0))["dir"],
                     "PadMapper.deadzone is 0.5 and the comparison is strict")
        XCTAssertEqual(VirtualPadShellInput.currentActions(for: VirtualPadState(buttons: [.left], lx: 0.9))["dir"], .left,
                       "held D-pad left overrides a stick pushed the other way")
        XCTAssertEqual(VirtualPadShellInput.deadzone, PadMapper.deadzone)
    }

    func testShellInputFiresOnRisingEdgeOnlyAndDedupesActions() {
        var input = VirtualPadShellInput()
        var pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.a]))
        XCTAssertEqual(pressed.pressed, [.activate])
        XCTAssertEqual(pressed.released, [])
        // Holding the same button produces no new press.
        pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.a]))
        XCTAssertEqual(pressed.pressed, [])
        XCTAssertEqual(pressed.released, [])
        // Letting go reports the release once.
        pressed = input.changes(slot: 1, state: .neutral)
        XCTAssertEqual(pressed.pressed, [])
        XCTAssertEqual(pressed.released, [.activate])
        // X and Plus both mean settings: one action for the pair, released only when both are up.
        pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.x, .plus]))
        XCTAssertEqual(pressed.pressed, [.settings])
        pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.x]))
        XCTAssertEqual(pressed.released, [])
        pressed = input.changes(slot: 1, state: .neutral)
        XCTAssertEqual(pressed.released, [.settings])
        // D-pad left and L both mean left while held: one press, one release.
        pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.left, .l]))
        XCTAssertEqual(pressed.pressed, [.left])
        pressed = input.changes(slot: 1, state: VirtualPadState(buttons: [.l]))
        XCTAssertEqual(pressed.pressed, [])
        XCTAssertEqual(pressed.released, [])
        pressed = input.changes(slot: 1, state: .neutral)
        XCTAssertEqual(pressed.released, [.left])
        // Two phones are tracked separately.
        _ = input.changes(slot: 1, state: VirtualPadState(buttons: [.a]))
        _ = input.changes(slot: 2, state: VirtualPadState(buttons: [.b]))
        XCTAssertEqual(input.heldActions(slot: 1), [.activate])
        XCTAssertEqual(input.heldActions(slot: 2), [.back])
        XCTAssertEqual(input.reset(slot: 1), [.activate], "a phone leaving releases what it held")
        XCTAssertEqual(input.heldActions(slot: 1), [])
        XCTAssertEqual(input.resetAll(), [.back])
        XCTAssertEqual(input.heldActions(slot: 2), [])
    }

    func testHeldDirectionsRepeatLikeThePhysicalAdapter() {
        XCTAssertTrue(VirtualPadShellInput.isDirection(.left))
        XCTAssertTrue(VirtualPadShellInput.isDirection(.right))
        XCTAssertTrue(VirtualPadShellInput.isDirection(.up))
        XCTAssertTrue(VirtualPadShellInput.isDirection(.down))
        XCTAssertFalse(VirtualPadShellInput.isDirection(.activate))
        XCTAssertFalse(VirtualPadShellInput.isDirection(.settings))
        XCTAssertEqual(RepeatTiming.delay, 0.4)
        XCTAssertEqual(RepeatTiming.interval, 0.12)
        XCTAssertEqual(RepeatTiming.moves(heldFor: 0), 1, "the first press is the initial move")
        XCTAssertEqual(RepeatTiming.moves(heldFor: 0.39), 1)
        XCTAssertEqual(RepeatTiming.moves(heldFor: 0.4), 2)
        XCTAssertEqual(RepeatTiming.moves(heldFor: 0.52), 3)
    }

    // MARK: Proxy diagnostics

    func testDiagnosticsEventLinesKeepTheNewestTen() {
        let text = (1...14).map { "  \($0).00s connect P1" }.joined(separator: "\n")
        let lines = VirtualPadDiagnostics.eventLines(from: text)
        XCTAssertEqual(lines.count, 10)
        XCTAssertEqual(lines.first, "5.00s connect P1")
        XCTAssertEqual(lines.last, "14.00s connect P1")
        XCTAssertEqual(VirtualPadDiagnostics.eventLines(from: ""), [])
        XCTAssertEqual(VirtualPadDiagnostics.eventLines(from: "\n \n"), [])
        XCTAssertEqual(VirtualPadDiagnostics.eventLines(from: "a\nb", limit: 1), ["b"])
        XCTAssertEqual(VirtualPadDiagnostics.eventLines(from: "a", limit: 0), [])
    }

    func testDiagnosticsReportListsEveryMetricAndEvent() {
        let events = ["0.02s activate ok", "0.03s connect P1 b=0x0", "0.05s handler_set P1", "0.10s state_push P1 b=0x1"]
        let diag = VirtualPadDiagnostics(activeProxies: 1, allocatedProxies: 2, controllerQueries: 7,
                                         handlersAttached: 1, handlerCalls: 42, events: events)
        XCTAssertEqual(VirtualPadDiagnostics().activeProxies, 0)
        XCTAssertEqual(VirtualPadDiagnostics().events, [])
        XCTAssertEqual(VirtualPadDiagnostics.modeName(.none), "waiting")
        XCTAssertEqual(VirtualPadDiagnostics.modeName(.ready), "direct")
        XCTAssertEqual(VirtualPadDiagnostics.modeName(.proxy), "compatibility proxy")
        XCTAssertEqual(VirtualPadDiagnostics.modeName(.unsupported), "unavailable")
        let report = VirtualPadDiagnostics.report(diagnostics: diag, injectionState: .proxy)
        XCTAssertTrue(report.contains("Injection: compatibility proxy (3)"))
        XCTAssertTrue(report.contains("Active proxies: 1 (allocated 2)"))
        XCTAssertTrue(report.contains("controllers queries: 7"))
        XCTAssertTrue(report.contains("Handlers attached: 1"))
        XCTAssertTrue(report.contains("valueChangedHandler calls: 42"))
        XCTAssertTrue(report.contains("Events (4/10):"))
        for event in events { XCTAssertTrue(report.contains("  " + event), event) }
        let empty = VirtualPadDiagnostics.report(diagnostics: VirtualPadDiagnostics(), injectionState: .none)
        XCTAssertTrue(empty.contains("Injection: waiting (0)"))
        XCTAssertTrue(empty.contains("(none)"))
        // A full ring never carries more than the limit, whatever the panel hands over.
        let many = VirtualPadDiagnostics(events: (1...30).map { "\($0)" })
        XCTAssertEqual(many.events.count, 10)
        XCTAssertEqual(many.events.last, "30")
    }

    // MARK: Engine DM_PAD_MAP compensation (proxy rail only)

    func testPadMapParsesTheEngineSpec() {
        XCTAssertTrue(VirtualPadPadMap(spec: nil).isIdentity)
        XCTAssertTrue(VirtualPadPadMap(spec: "").isIdentity)
        XCTAssertTrue(VirtualPadPadMap(spec: "  ").isIdentity)
        XCTAssertTrue(VirtualPadPadMap(spec: "garbage,A=,=B,Bogus=A,A=Z").isIdentity, "malformed entries are skipped")
        XCTAssertTrue(VirtualPadPadMap().isIdentity)
        XCTAssertEqual(VirtualPadPadMap.names.count, 16)
        let swap = VirtualPadPadMap(spec: "A=B,B=A")
        XCTAssertFalse(swap.isIdentity)
        XCTAssertTrue(swap.remapsFaceButtons)
        XCTAssertEqual(swap.to[0], 1, "A goes to B")
        XCTAssertEqual(swap.to[1], 0, "B goes to A")
        XCTAssertEqual(swap.to[2], 2)
        XCTAssertEqual(swap.to[3], 3)
        let lower = VirtualPadPadMap(spec: " a = b , b = a ")
        XCTAssertEqual(lower, swap, "names are case-insensitive and trimmed")
        let dropped = VirtualPadPadMap(spec: "X=none")
        XCTAssertEqual(dropped.to[2], -1)
        XCTAssertTrue(dropped.remapsFaceButtons)
        XCTAssertFalse(VirtualPadPadMap(spec: "L=R").remapsFaceButtons, "shoulder swaps are not face swaps")
        XCTAssertEqual(VirtualPadPadMap.index(of: "zl"), 8)
        XCTAssertEqual(VirtualPadPadMap.index(of: "PLUS"), 10)
        XCTAssertNil(VirtualPadPadMap.index(of: "Start"))
    }

    func testPadMapCompensationCancelsShellSwapAB() {
        let swapAB = VirtualPadPadMap(spec: "A=B,B=A")
        // The shell's "Swap A and B" leaves DM_PAD_MAP=A=B,B=A; handing the proxy the inverse makes the engine's
        // pad_map_apply deliver the phone's own Switch A/B, while X and Y stay untouched (the real-device symptom).
        XCTAssertEqual(swapAB.compensated([.a]), [.b])
        XCTAssertEqual(swapAB.compensated([.b]), [.a])
        XCTAssertEqual(swapAB.compensated([.x]), [.x])
        XCTAssertEqual(swapAB.compensated([.y]), [.y])
        XCTAssertEqual(swapAB.compensated([.a, .x]), [.b, .x])
        XCTAssertEqual(swapAB.compensated([.a, .b, .x, .y]), [.a, .b, .x, .y], "a full face press is its own inverse")
        XCTAssertEqual(swapAB.compensated([.zl, .plus, .left]), [.zl, .plus, .left], "other buttons are not moved")
        // Round trip: whatever the phone presses, the engine map turns the compensated mask back into it.
        for mask in [VirtualPadButtons.a, .b, .x, .y, [.a, .b], [.a, .y], [.b, .x], [.a, .b, .x, .y], [.x, .zl, .down]] {
            let sent = swapAB.compensated(mask)
            var delivered: UInt64 = 0
            for source in 0..<16 where sent.rawValue & (1 << UInt64(source)) != 0 {
                if swapAB.to[source] >= 0 { delivered |= 1 << UInt64(swapAB.to[source]) }
            }
            XCTAssertEqual(delivered, mask.rawValue, "mask \(mask.rawValue) round-trips")
        }
        // Identity map is a no-op.
        let identity = VirtualPadPadMap(spec: nil)
        XCTAssertEqual(identity.compensated([.a, .b, .x, .y]), [.a, .b, .x, .y])
    }

    func testPadMapCompensationHandlesFullFaceSwapAndDroppedButtons() {
        let full = VirtualPadPadMap(spec: "A=B,B=A,X=Y,Y=X")
        XCTAssertEqual(full.compensated([.a]), [.b])
        XCTAssertEqual(full.compensated([.b]), [.a])
        XCTAssertEqual(full.compensated([.x]), [.y])
        XCTAssertEqual(full.compensated([.y]), [.x])
        XCTAssertEqual(full.compensated([.a, .x, .l]), [.b, .y, .l])
        // A destination no source maps to can never reach the game: it is dropped rather than pressed wrongly.
        let noX = VirtualPadPadMap(spec: "A=B,B=A,X=none")
        XCTAssertEqual(noX.compensated([.a]), [.b])
        XCTAssertEqual(noX.compensated([.x]), [], "X was dropped by the map")
        XCTAssertEqual(noX.compensated([.x, .y]), [.y])
        XCTAssertEqual(noX.source(for: 0), 1)
        XCTAssertEqual(noX.source(for: 1), 0)
        XCTAssertNil(noX.source(for: 2))
        XCTAssertEqual(noX.source(for: 3), 3, "an untouched button maps to itself")
        // A chain A=B,B=X leaves A unreachable (nothing maps to it), while B is reached by pressing A.
        let chain = VirtualPadPadMap(spec: "A=B,B=X")
        XCTAssertNil(chain.source(for: 0), "no source maps to A")
        XCTAssertEqual(chain.compensated([.a]), [], "A cannot reach the game through this map")
        XCTAssertEqual(chain.compensated([.b]), [.a], "A maps to B, so pressing A yields B after the engine map")
        XCTAssertEqual(chain.compensated([.x]), [.x])
    }

    // MARK: Embedded phone page

    func testPhonePageCarriesSwitchFaceBitsAndPersistentSwaps() {
        let template = VirtualPadWebAssets.pageTemplate
        // The page's face buttons keep the Switch diamond and the engine's bits: right A=1, bottom B=2, top X=4, left Y=8.
        XCTAssertTrue(template.contains(#"data-bit="1" data-name="A""#))
        XCTAssertTrue(template.contains(#"data-bit="2" data-name="B""#))
        XCTAssertTrue(template.contains(#"data-bit="4" data-name="X""#))
        XCTAssertTrue(template.contains(#"data-bit="8" data-name="Y""#))
        XCTAssertTrue(template.contains("face pos-right"))
        XCTAssertTrue(template.contains("face pos-bottom"))
        XCTAssertTrue(template.contains("face pos-top"))
        XCTAssertTrue(template.contains("face pos-left"))
        // Settings drawer: the two swaps (off by default), left-stick follow (on by default), and drag-to-reposition.
        XCTAssertTrue(template.contains("互换 A/B"))
        XCTAssertTrue(template.contains("互换 X/Y"))
        XCTAssertTrue(template.contains("左摇杆跟随"))
        XCTAssertTrue(template.contains(#"id="optSwapAB""#))
        XCTAssertTrue(template.contains(#"id="optSwapXY""#))
        XCTAssertTrue(template.contains(#"id="optStickFollow""#))
        XCTAssertTrue(template.contains(#"id="stickLPad""#))
        XCTAssertTrue(template.contains("swapAB: false, swapXY: false, stickFollow: true"))
        XCTAssertTrue(template.contains("nx2apple.pad.pos"))
        XCTAssertTrue(template.contains(#"id="btnEditPos""#))
        XCTAssertTrue(template.contains(#"id="btnResetPos""#))
        XCTAssertTrue(template.contains(#"id="editBar""#))
        XCTAssertTrue(template.contains(#"data-drag="stickL""#))
        XCTAssertTrue(template.contains(#"data-drag="faces""#))
        XCTAssertTrue(template.contains("localStorage"))
        XCTAssertTrue(template.contains("function mappedMask()"))
        XCTAssertTrue(template.contains("state.buttons = mappedMask();"))
        // New chassis markers used by the dark frosted handheld layout.
        XCTAssertTrue(template.contains("stick-ring"))
        XCTAssertTrue(template.contains(#"data-layout="pro""#))
        XCTAssertTrue(template.contains("joycon"))
        XCTAssertTrue(template.contains("setPointerCapture"), "multi-touch pointer handling is kept")
        XCTAssertTrue(template.contains("WebSocket"), "offline page keeps the LAN socket")
        // The port placeholder is replaced by page(webSocketPort:).
        XCTAssertTrue(template.contains("__WS_PORT__"))
        let page = VirtualPadWebAssets.page(webSocketPort: 8766)
        XCTAssertTrue(page.contains("var WS_PORT = 8766"))
        XCTAssertFalse(page.contains("__WS_PORT__"))
        XCTAssertTrue(page.lowercased().hasPrefix("<!doctype html>"))
    }
}

/// Stands in for VGVirtualController (VirtualGCControllerProxy.m): an object that answers the marker selector only.
private final class TaggedVirtualPad: NSObject {
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == NSSelectorFromString(VirtualPadManager.virtualProxyMarker) { return true }
        return super.responds(to: aSelector)
    }
}
