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

    func testSlotAllocationAvoidsJoinedPhonesAndPhysicalSlots() {
        // Slot numbers here are 1-based; physicalSlots is the 0-based player index set of physicalOccupiedSlots()
        // (index 0 = slot 1), matching DmGamepad's pad_slots which hands physical pads the lowest slots first.
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: []), 8, "highest slot first")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [8], physicalSlots: []), 7)
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: [7, 6]), 6,
                       "physical indices 7 and 6 hold slots 8 and 7; the highest free slot is 6")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [], physicalSlots: [0, 1]), 8,
                       "physical indices 0 and 1 only take slots 1 and 2")
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [8, 7], physicalSlots: []), 6)
        XCTAssertEqual(VirtualPadManager.allocateSlot(takenVirtual: [8, 7], physicalSlots: [0, 1, 2, 3, 4, 5]), nil,
                       "physical slots 1-6 plus phones on 7 and 8 leave nothing free")
        XCTAssertNil(VirtualPadManager.allocateSlot(takenVirtual: [1, 2, 3, 4, 5, 6, 7, 8], physicalSlots: []))
    }

    func testMergedMaskKeepsPlayerOneAndPhysicalSlots() {
        XCTAssertEqual(VirtualPadManager.mergedMask(virtualSlots: [], physicalCount: 0), 0b0000_0001)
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
    }
}

/// Stands in for VGVirtualController (VirtualGCControllerProxy.m): an object that answers the marker selector only.
private final class TaggedVirtualPad: NSObject {
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == NSSelectorFromString(VirtualPadManager.virtualProxyMarker) { return true }
        return super.responds(to: aSelector)
    }
}
