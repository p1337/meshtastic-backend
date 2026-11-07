import Foundation

private func clickExpect(_ condition: @autoclosure () throws -> Bool, _ message: String) {
    let result: Bool
    do {
        result = try condition()
    } catch {
        FileHandle.standardError.write(Data("ClickBridge core test threw for \(message): \(error)\n".utf8))
        exit(1)
    }
    guard result else {
        FileHandle.standardError.write(Data("ClickBridge core test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func clickExpectThrows<T>(
    _ message: String,
    _ operation: () throws -> T
) {
    do {
        _ = try operation()
        clickExpect(false, message)
    } catch {
        // Expected: malformed input and rejected state changes must fail closed.
    }
}

private func data(hex: String) -> Data {
    Data(hex.split(separator: " ").map { UInt8($0, radix: 16)! })
}

private func clickFrame(_ bitmap: UInt32) -> Data {
    var bytes: [UInt8] = [0x23, 0x08]
    var value = bitmap
    repeat {
        var byte = UInt8(value & 0x7F)
        value >>= 7
        if value != 0 { byte |= 0x80 }
        bytes.append(byte)
    } while value != 0
    return Data(bytes)
}

@main
enum ClickBridgeCoreSelfTest {
    static func main() throws {
        try testReferenceVectorsAndButtons()
        testMalformedPacketsFailClosed()
        try testHandshakeBatteryAndIdentity()
        try testControllerRegistryAndState()
        try testGearIntentBoundary()
        print("ClickBridge core self-test passed")
    }

    private static func testReferenceVectorsAndButtons() throws {
        let vectors: [(String, Data, Set<ClickButton>)] = [
            (
                "TrainerHUD navigation capture",
                data(hex: "23 08 FE FF FF FF 0F 1A 04 08 00 10 00 1A 04 08 01 10 00 1A 04 08 02 10 00 1A 04 08 03 10 00"),
                [.left]
            ),
            (
                "TrainerHUD idle capture",
                data(hex: "23 08 FF FF FF FF 0F 1A 04 08 00 10 00 1A 04 08 01 10 00"),
                []
            ),
            ("synthetic Click V2 minus", data(hex: "23 08 FF FD 03"), [.minus]),
            ("synthetic Click V2 plus", data(hex: "23 08 FF DF 03"), [.plus])
        ]
        for (name, bytes, expected) in vectors {
            guard case .buttons(let buttons, _) = try ClickPacketDecoder.decode(bytes) else {
                clickExpect(false, "\(name) must decode as buttons")
                continue
            }
            clickExpect(buttons == expected, "\(name) button set")
        }

        for button in ClickButton.allCases {
            let bitmap = ~button.rawValue
            clickExpect(
                try ClickPacketDecoder.decode(clickFrame(bitmap)) == .buttons([button], bitmap: bitmap),
                "every declared button must round-trip"
            )
        }
        let combined = ~(ClickButton.minus.rawValue | ClickButton.plus.rawValue)
        clickExpect(
            try ClickPacketDecoder.decode(clickFrame(combined)) == .buttons([.minus, .plus], bitmap: combined),
            "simultaneous minus and plus"
        )
    }

    private static func testMalformedPacketsFailClosed() {
        let invalid: [[UInt8]] = [
            [], [0x23], [0x23, 0x08], [0x23, 0x00], [0x23, 0x08, 0xFF],
            [0x23, 0x0A, 0x00], [0x23, 0x0B],
            [0x23, 0x08, 0x00, 0x08, 0x00],
            [0x23, 0x12, 0x80, 0x80, 0x80, 0x01]
        ]
        for bytes in invalid {
            clickExpectThrows("malformed packet \(bytes) must fail") {
                try ClickPacketDecoder.decode(Data(bytes))
            }
        }
        clickExpectThrows("oversized packet must fail") {
            try ClickPacketDecoder.decode(Data(repeating: 0, count: 513))
        }
        clickExpectThrows("overflowing bitmap must fail") {
            try ClickPacketDecoder.decode(Data([0x23, 0x08] + Array(repeating: 0xFF, count: 10)))
        }

        let valid = clickFrame(~ClickButton.minus.rawValue)
        for count in 1..<valid.count {
            clickExpectThrows("every truncated bitmap must fail") {
                try ClickPacketDecoder.decode(Data(valid.prefix(count)))
            }
        }
    }

    private static func testHandshakeBatteryAndIdentity() throws {
        clickExpect(try ClickPacketDecoder.decode(ClickGATT.initialize) == .handshake, "plain handshake")
        clickExpect(
            try ClickPacketDecoder.decode(ClickGATT.initialize + Data([2, 3])) == .handshake,
            "supported handshake reply"
        )
        clickExpect(
            try ClickPacketDecoder.decode(ClickGATT.initialize + Data([2, 3, 1])) == .encryptionRequired,
            "long handshake reply reports encryption"
        )
        clickExpectThrows("unsupported handshake must fail") {
            try ClickPacketDecoder.decode(ClickGATT.initialize + Data([1]))
        }

        for percent in [0, 50, 100] {
            clickExpect(
                try ClickPacketDecoder.decode(Data([0x19, 0x10, UInt8(percent)])) == .battery(percent),
                "battery \(percent) percent"
            )
        }
        clickExpectThrows("battery above 100 must fail") {
            try ClickPacketDecoder.decode(Data([0x19, 0x10, 101]))
        }
        clickExpectThrows("battery on the wrong protobuf field must fail") {
            try ClickPacketDecoder.decode(Data([0x19, 0x08, 12]))
        }

        clickExpect(ClickManufacturerIdentity(data: Data([0x4A, 9, 0x0A]))?.side == .right, "right identity")
        clickExpect(ClickManufacturerIdentity(data: Data([0x4A, 9, 0x0B]))?.side == .left, "left identity")
        clickExpect(ClickManufacturerIdentity(data: Data([0x4A, 9])) == nil, "truncated identity")
        clickExpect(ClickManufacturerIdentity(data: Data([0, 9, 0x0A])) == nil, "wrong manufacturer")
    }

    private static func testControllerRegistryAndState() throws {
        let leftID = UUID()
        let rightID = UUID()
        var registry = ClickControllerRegistry()
        try registry.assign(leftID, to: .left)
        try registry.assign(rightID, to: .right)
        let restored = try JSONDecoder().decode(
            ClickControllerRegistry.self,
            from: JSONEncoder().encode(registry)
        )
        clickExpect(restored.side(for: leftID) == .left, "left assignment round-trip")
        clickExpect(restored.id(for: .right) == rightID, "right assignment round-trip")
        clickExpectThrows("one device cannot occupy both sides") { try registry.assign(leftID, to: .right) }
        clickExpectThrows("one side cannot contain two devices") { try registry.assign(UUID(), to: .left) }

        var leftTracker = ClickButtonTracker()
        var rightTracker = ClickButtonTracker()
        clickExpect(leftTracker.update([.minus], at: 1).map(\.phase) == [.down], "left press edge")
        clickExpect(rightTracker.update([.plus], at: 1).map(\.phase) == [.down], "right press edge")
        clickExpect(leftTracker.update([.minus], at: 1.1).isEmpty, "held press is not duplicated")
        clickExpect(leftTracker.update([], at: 1.7).map(\.phase) == [.up, .longPress], "long release")
        _ = leftTracker.update([.minus], at: 2)
        _ = leftTracker.update([], at: 2.01)
        clickExpect(leftTracker.update([.minus], at: 2.02).isEmpty, "debounce")
        rightTracker.reset()
        clickExpect(rightTracker.update([.plus], at: 2).count == 1, "controllers reset independently")

        var reconnect = ClickReconnectPolicy()
        let delays = (0..<8).compactMap { _ in reconnect.nextDelay() }
        clickExpect(delays == [1, 2, 4, 8, 16, 32, 60, 60], "bounded reconnect delays")
        clickExpect(reconnect.nextDelay() == nil, "reconnect attempt cap")
        reconnect.succeeded()
        clickExpect(reconnect.nextDelay() == 1, "successful reconnect resets backoff")

        var session = ClickSessionMachine()
        clickExpect(!session.advance(to: .receiving), "cannot receive before connection")
        let phases: [ClickSessionPhase] = [
            .connecting, .discovering, .subscribing, .initializing, .awaitingInput, .receiving
        ]
        for phase in phases { clickExpect(session.advance(to: phase), "valid session sequence") }
        clickExpect(session.advance(to: .disconnected), "disconnect")
        clickExpect(!session.advance(to: .receiving), "late input after disconnect is rejected")
        clickExpect(!session.advance(to: .awaitingInput), "late subscription after disconnect is rejected")
    }

    private static func testGearIntentBoundary() throws {
        var noOwner = try ClickGearEngine()
        clickExpectThrows("gear intent requires TrainerCore owner") {
            try noOwner.request(.up, at: 0, trainerOwnerAvailable: false)
        }
        clickExpect(noOwner.acceptedGear == nil && noOwner.pending == nil, "rejected request changes no gear")

        var engine = try ClickGearEngine()
        let intent = try engine.request(.up, at: 0, trainerOwnerAvailable: true)
        clickExpect(intent.gear == 13, "standard start gear shifts to 13")
        clickExpect(engine.acceptedGear == nil, "request alone does not accept a gear")
        clickExpectThrows("only one intent may be pending") {
            try engine.request(.down, at: 1, trainerOwnerAvailable: true)
        }
        try engine.acknowledge(intent, evidence: .trainerCoreAccepted, at: 1)
        clickExpect(engine.acceptedGear == 13, "TrainerCore acknowledgement accepts gear")
        clickExpectThrows("stale acknowledgement must fail") {
            try engine.acknowledge(intent, evidence: .trainerCoreAccepted, at: 2)
        }
        clickExpectThrows("shift interval is enforced") {
            try engine.request(.up, at: 1.01, trainerOwnerAvailable: true)
        }

        for (gear, direction) in [(1, ClickShiftDirection.down), (24, ClickShiftDirection.up)] {
            var boundary = try ClickGearEngine(lastAcceptedGear: gear)
            clickExpectThrows("gear boundary \(gear)") {
                try boundary.request(direction, at: 0, trainerOwnerAvailable: true)
            }
        }

        var configuration = ClickGearConfiguration.standard
        try configuration.resize(64)
        clickExpect(configuration.count == 64, "64 gears are supported")
        try configuration.resize(2)
        clickExpect(configuration.count == 2, "2 gears are supported")
        configuration.ratios[1] = configuration.ratios[0]
        clickExpectThrows("non-increasing ratios must fail") { try configuration.validate() }

        let downEvent = ClickButtonEvent(button: .minus, phase: .down, duration: 0)
        let releaseEvent = ClickButtonEvent(button: .minus, phase: .up, duration: 0.1)
        clickExpect(ClickGearConfiguration.standard.direction(for: downEvent) == .down, "press edge maps to shift")
        clickExpect(ClickGearConfiguration.standard.direction(for: releaseEvent) == nil, "release never shifts")
    }
}
