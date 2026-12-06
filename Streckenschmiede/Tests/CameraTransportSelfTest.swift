import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ label: String) {
    guard value() else { fatalError("Camera transport test failed: " + label) }
}
@main
enum CameraTransportSelfTest {
    static func main() throws {
        let payload = Data((0..<515).map { UInt8(truncatingIfNeeded: $0) })
        let original = CameraRTMPMessage(timestamp: 12345, type: 9, stream: 1, body: payload)
        let encoded = CameraRTMPDecoder.encode(original, channel: 6)
        var decoder = CameraRTMPDecoder()
        var received: [CameraRTMPMessage] = []
        let wire = Array(encoded)
        for offset in stride(from: 0, to: wire.count, by: 13) {
            received += try decoder.receive(Data(wire[offset..<min(offset+13,wire.count)]))
        }
        expect(received.count == 1, "fragmented message")
        expect(received.first?.body == payload && received.first?.timestamp == 12345 &&
            received.first?.stream == 1 && received.first?.type == 9, "video preserved")
        let long = CameraRTMPMessage(timestamp: 0x01000012, type: 9, stream: 1, body: payload)
        let ext = try decoder.receive(CameraRTMPDecoder.encode(long, channel: 6))
        expect(ext.first?.timestamp == 0x01000012 && ext.first?.body == payload, "extended timestamp")
        let control = CameraRTMPMessage(timestamp: 0, type: 1, stream: 0,
            body: Data([UInt8].cameraBE32(256)))
        _ = try decoder.receive(CameraRTMPDecoder.encode(control, channel: 2))
        expect(decoder.chunkSize == 256, "chunk-size negotiation")
        let a = CameraRTMPDecoder.encode(original, channel: 7, chunkSize: 256)
        let b = CameraRTMPDecoder.encode(long, channel: 8, chunkSize: 256)
        let splitA = 12 + 256, splitB = 16 + 256
        var interleaved: [CameraRTMPMessage] = []
        interleaved += try decoder.receive(Data(a.prefix(splitA)))
        interleaved += try decoder.receive(Data(b.prefix(splitB)))
        expect(interleaved.isEmpty, "interleaved incomplete messages")
        interleaved += try decoder.receive(Data(a.dropFirst(splitA)))
        interleaved += try decoder.receive(Data(b.dropFirst(splitB)))
        expect(interleaved.count == 2 && interleaved.allSatisfy { $0.body == payload }, "interleaving")
        var delta = CameraRTMPDecoder()
        let initial = CameraRTMPMessage(timestamp: 100, type: 20, stream: 1, body: Data([1,2]))
        _ = try delta.receive(CameraRTMPDecoder.encode(initial, channel: 3))
        let d = try delta.receive(Data([0x43,0,0,40,0,0,2,20,3,4]))
        let d2 = try delta.receive(Data([0xc3,5,6]))
        expect(d.first?.timestamp == 140 && d2.first?.timestamp == 180, "compressed delta headers")
        let values = try CameraAMF.decode(CameraAMF.encode([.string("connect"), .number(1),
            .object(["app": .string("live"), "objectEncoding": .number(0)])]))
        expect(values.count == 3 && values[0].string == "connect" && values[1].number == 1 &&
            values[2].fields?["app"]?.string == "live", "AMF connect")
        do {
            var invalid = CameraRTMPDecoder()
            _ = try invalid.receive(Data([3,0,0,0,0xff,0xff,0xff,9,1,0,0,0]))
            fatalError("oversized message accepted")
        } catch CameraWireError.limit { }
        // Public DJI R SDK reference vector (mode-switch frame, protocol_data_segment.md).
        let golden: [UInt8] = [0xaa,0x1b,0,1,0,0,0,0,5,0,0x57,0xee,0x1d,4,0,0,0x33,0xff,0x0a,1,0x47,0x39,0x36,0xf4,0xfa,0xe1,0xd0]
        guard let frame = OsmoControlFrame.decode(golden) else { fatalError("DJI CRC reference") }
        expect(frame.encode() == Data(golden), "DJI frame roundtrip")
        var osmo = OsmoFrameDecoder()
        expect(osmo.receive(Data([0x55,0x77] + Array(golden.prefix(8)))).isEmpty, "partial DJI notification")
        let frames = osmo.receive(Data(golden.dropFirst(8)))
        expect(frames.count == 1 && frames[0].commandID == 4 && frames[0].sequence == 5, "DJI fragments")
        var corrupt = golden; corrupt[20] ^= 1
        expect(OsmoControlFrame.decode(corrupt) == nil, "DJI bad CRC rejected")
        expect(OsmoControlFrame.pairingPayload(controller: 123, identity: [2,3,4,5,6,7], verify: true, code: 1234).count == 33, "pairing payload length")
        expect(OsmoControlFrame.recordingPayload(device: 0xff44, start: false) == [0x44,0xff,0,0,1,0,0,0,0], "record stop")
        let disconnected = CameraConnectionCapabilities(live: false, bluetooth: false)
        expect(!disconnected.connected && !disconnected.live && !disconnected.bluetooth,
               "unconfirmed connection hides all camera controls")
        let wifi = CameraConnectionCapabilities(live: true, bluetooth: false)
        expect(wifi.connected && wifi.live && !wifi.bluetooth,
               "Wi-Fi-only link exposes video without requiring Bluetooth")
        let ble = CameraConnectionCapabilities(live: false, bluetooth: true)
        expect(ble.connected && !ble.live && ble.bluetooth,
               "BLE-only link exposes camera control without suggesting video is available")
        let both = CameraConnectionCapabilities(live: true, bluetooth: true)
        expect(both.connected && both.live && both.bluetooth, "both confirmed links expose both capabilities")
        // Independently documented DJI DUML GetWifiSsid wire vector.
        let wifiGolden: [UInt8] = [0x55,0x0d,0x04,0x33,0x02,0x07,0x00,0xa0,0x40,0x07,0x07,0x74,0x72]
        let wifiFrame = OsmoDumlFrame(sender: 2, receiver: 7, sequence: 0xa000,
                                     flags: 0x40, set: 7, id: 7, payload: [])
        expect(wifiFrame.encode() == Data(wifiGolden), "DUML published Wi-Fi vector")
        expect(OsmoDumlFrame.decode(wifiGolden) == wifiFrame, "DUML CRC roundtrip")
        var wifiDecoder = OsmoDumlDecoder()
        expect(wifiDecoder.receive(Data(wifiGolden.prefix(5))).isEmpty, "DUML partial packet")
        expect(wifiDecoder.receive(Data(wifiGolden.dropFirst(5))) == [wifiFrame], "DUML fragment reassembly")
        var invalidWiFi = wifiGolden; invalidWiFi[9] ^= 1
        expect(OsmoDumlFrame.decode(invalidWiFi) == nil, "DUML checksum rejects corruption")
        expect(OsmoDumlFrame.unpackReply([0,3,65,66,67]) == "ABC", "DUML packed reply")
        expect(OsmoDumlFrame.unpackReply([0,4,65,66,67]) == nil, "DUML rejects truncated credentials")
        // DUML session-open reference from a DJI Mimo BLE capture.
        let mimo: [UInt8] = [0x55,0x0f,0x04,0xa2,0x02,0xf0,0x1b,0xcb,0x40,0x00,0x2b,0x04,0x00,0x9a,0xb9]
        guard let mediaFrame = OsmoMediaFrame.decode(mimo) else { fatalError("DUML CRC reference") }
        expect(mediaFrame.encode() == Data(mimo), "DUML reference vector roundtrip")
        var mediaDecoder = OsmoMediaDecoder()
        expect(mediaDecoder.receive(Data(golden + Array(mimo.prefix(6)))).isEmpty,
               "skip R SDK frame and retain incomplete media frame")
        let media = mediaDecoder.receive(Data(mimo.dropFirst(6)))
        expect(media.count == 1 && media[0].commandID == 0x2b, "fragmented mixed BLE protocol")
        let ack = mediaFrame.acknowledgement([0])
        expect(ack.sender == mediaFrame.receiver && ack.sequence == mediaFrame.sequence && ack.flags == 0xc0,
               "reply swaps addresses and preserves sequence")
        expect(OsmoMediaCommands.credential([0,4,66,105,107,101]) == "Bike", "BLE SSID response")
        expect(OsmoMediaCommands.credential([0,8,66,105]) == nil, "truncated credential refused")
        expect(OsmoMediaCommands.credential([1,1,65]) == nil, "failed credential response refused")
        let handshake = OsmoAPDatagram.handshake(base: 0x87b8)
        expect(handshake.count == 40, "AP handshake payload length")
        let packet = OsmoAPDatagram(session: 0x1234, sequence: 0, type: 0, payload: handshake)
        let wirePacket = packet.encode()
        let parsed = OsmoAPDatagram.decode(wirePacket)
        expect(wirePacket.count == 48 && parsed?.session == 0x1234 && parsed?.payload == handshake,
               "AP packet framing and handshake roundtrip")
        var badHeader = Array(wirePacket); badHeader[7] ^= 1
        expect(OsmoAPDatagram.decode(Data(badHeader)) == nil, "bad header checksum rejected")
        expect(OsmoAPDatagram.window(video: 1, download: 2, control: 3).count == 26, "three ACK windows")
        expect(OsmoAPDatagram.ahead(0, of: 65528), "video sequence wrap")
        expect(!OsmoAPDatagram.ahead(65528, of: 0), "late packet across wrap")
        expect(OsmoAPDatagram.deviceInfo.count == 62, "device info payload")
        let command = OsmoAPDatagram.command(sequence: 0x8008, counter: 1, frame: mediaFrame)
        expect(command.count == 12 + mimo.count &&
               Array(command).cameraLE16(0) == 0x8000, "routing header references preceding sequence")
        let annex: [UInt8] = [
            0,0,0,1,9,0x10,
            0,0,1,0xff,0x12,
            0,0,1,0x67,0x64,0,0x20,0xab,
            0,0,1,0x68,0xce,0x06,
            0,0,1,0x65,0x88,0x21,
            0,0,0,1,9,0x30,
            0,0,1,0x41,0x99,
            0,0,1,9,0x30,
            0,0,1,0x41,0x44,
            0,0,1,9,0x30,
            0,0,1,0x41,0x22]
        var assembler = OsmoAPVideoAssembler()
        var samples: [CameraRTMPMessage] = []
        var seq: UInt16 = 0xffe0
        for offset in stride(from: 0, to: annex.count, by: 7) {
            samples += assembler.receive(sequence: seq, payload: Data(annex[offset..<min(offset+7,annex.count)]),
                                         timestamp: UInt32(offset*10))
            seq &+= 8
        }
        expect(samples.count >= 3, "split Annex-B preview generates config and complete frames")
        expect(samples.first?.body.prefix(2) == Data([0x17,0]), "SPS and PPS converted to AVC configuration")
        expect(samples[1].body.prefix(2) == Data([0x17,1]), "IDR frame")
        expect(samples[2].body.prefix(2) == Data([0x27,1]), "P-frame after IDR")
        let gap = assembler.receive(sequence: seq &+ 16, payload: Data([
            0,0,1,9,0x30,0,0,1,0x41,0x55,
            0,0,1,9,0x30,0,0,1,0x41,0x66]), timestamp: 1000)
        expect(gap.isEmpty, "packet loss waits for a new IDR instead of publishing broken dependent frames")
        expect(CameraPreviewRotation.automatic.resolved(nil) == .normal, "no orientation metadata does not guess")
        expect(CameraPreviewRotation.right.resolved(nil).swapsAxes, "right rotation swaps aspect-fit axes")
        expect(CameraPreviewRotation.left.resolved(nil).swapsAxes, "left rotation swaps aspect-fit axes")
        expect(!CameraPreviewRotation.upsideDown.resolved(nil).swapsAxes, "180 degrees retains axes")
        expect(CameraPreviewRotation.normal.rotated(by: -1, detected: nil) == .left, "rotate left wraps")
        expect(CameraPreviewRotation.left.rotated(by: 1, detected: nil) == .normal, "rotate right wraps")
        expect(CameraPreviewRotation.automatic.rotated(by: 2, detected: .normal) == .upsideDown, "manual 180 degree correction")
        let upsideDown = CameraPictureOrientation(quarterTurns: 2)
        expect(CameraPreviewRotation.automatic.resolved(upsideDown) == upsideDown, "auto uses explicit metadata")
        expect(CameraPreviewRotation.normal.resolved(upsideDown) == .normal, "manual mode overrides metadata")
        // Standard SEI vectors: flip bits, CCW angle, repetition and extension.
        func orientationNAL(angle: UInt16, h: Bool = false, v: Bool = false,
                            persistent: Bool = true) -> [UInt8] {
            var bits: [UInt8] = [0, h ? 1 : 0, v ? 1 : 0]
            for i in stride(from: 15, through: 0, by: -1) {
                bits.append(UInt8((angle >> i) & 1))
            }
            bits += persistent ? [0,1,0] : [1]
            bits += [0,1]
            while bits.count % 8 != 0 { bits.append(0) }
            var body: [UInt8] = []
            for i in stride(from: 0, to: bits.count, by: 8) {
                var byte: UInt8 = 0
                for bit in bits[i..<i+8] { byte = (byte << 1) | bit }
                body.append(byte)
            }
            var rbsp: [UInt8] = [47, UInt8(body.count)]
            rbsp += body
            rbsp.append(0x80)
            var nal: [UInt8] = [6]
            var zeros = 0
            for b in rbsp {
                if zeros >= 2 && b <= 3 { nal.append(3); zeros = 0 }
                nal.append(b); zeros = b == 0 ? zeros+1 : 0
            }
            return nal
        }
        let ccw90 = orientationNAL(angle: 16_384)
        let signal = CameraOrientationMetadata.parseSEI(ccw90[...])
        expect(signal == .orientation(CameraPictureOrientation(quarterTurns: 3), persistent: true),
               "H.264 anticlockwise rotation converted to screen rotation")
        let cw90 = orientationNAL(angle: 49_152, h: true)
        expect(CameraOrientationMetadata.parseSEI(cw90[...]) ==
               .orientation(CameraPictureOrientation(quarterTurns: 1, horizontalFlip: true), persistent: true),
               "source flip and rotation metadata")
        let half = orientationNAL(angle: 32_768, persistent: false)
        expect(CameraOrientationMetadata.parseSEI(half[...]) == .orientation(upsideDown, persistent: false),
               "single-picture orientation")
        let unknown: [UInt8] = [6,5,2,47,0,0x80]
        expect(CameraOrientationMetadata.parseSEI(unknown[...]) == nil, "vendor SEI ignored")
        let truncated: [UInt8] = [6,47,8,0,0]
        expect(CameraOrientationMetadata.parseSEI(truncated[...]) == nil, "truncated orientation ignored")
        let arbitrary = orientationNAL(angle: 1000)
        expect(CameraOrientationMetadata.parseSEI(arbitrary[...]) == nil, "arbitrary rotation is not a mounting signal")
        let cancel: [UInt8] = [6,47,1,0xc0,0x80]
        expect(CameraOrientationMetadata.parseSEI(cancel[...]) == .clear, "orientation cancel recognized")
        var state = CameraOrientationMetadata()
        expect(state.apply(keyframe: true, signal: signal)?.quarterTurns == 3, "auto applies declared angle")
        expect(state.apply(keyframe: false, signal: nil)?.quarterTurns == 3, "persistent SEI survives following frame")
        expect(state.apply(keyframe: true, signal: nil) == nil, "new sequence resets orientation")
        expect(state.apply(keyframe: false, signal: .orientation(upsideDown, persistent: false)) == upsideDown,
               "one-frame metadata applied")
        expect(state.apply(keyframe: false, signal: nil) == nil, "one-frame metadata expires")
        expect(state.apply(keyframe: false, signal: .clear) == nil, "cancel clears metadata")
        var reconnect = CameraReconnectPolicy()
        expect(reconnect.preferWiFi && reconnect.delay == 1, "retry existing Wi-Fi first")
        reconnect.failed()
        expect(!reconnect.preferWiFi && reconnect.delay == 2, "fallback to remembered BLE camera")
        for _ in 0..<20 { reconnect.failed() }
        expect(reconnect.delay == 30, "bounded retry delay while camera is off")
        reconnect.succeeded()
        expect(reconnect.preferWiFi && reconnect.delay == 1, "successful image resets reconnect backoff")
        var capturePolicy = CameraRideCapturePolicy()
        let firstRide = UUID(), secondRide = UUID()
        expect(!capturePolicy.claim(.phone, ready: true), "no recording outside a ride")
        capturePolicy.updateRide(firstRide)
        expect(!capturePolicy.claim(.phone, ready: false), "wait for live image")
        expect(capturePolicy.claim(.phone, ready: true), "automatic phone start once")
        capturePolicy.updateRide(firstRide)
        expect(!capturePolicy.claim(.phone, ready: true), "pause/resume cannot duplicate clip")
        capturePolicy.transportInterrupted()
        expect(capturePolicy.claim(.phone, ready: true), "resume after transport failure")
        capturePolicy.suppress(.phone)
        capturePolicy.transportInterrupted()
        expect(!capturePolicy.claim(.phone, ready: true), "manual stop wins after reconnect")
        capturePolicy.updateRide(secondRide)
        expect(capturePolicy.claim(.phone, ready: true), "new ride can start new clip")
        capturePolicy.updateRide(nil)
        expect(!capturePolicy.claim(.phone, ready: true), "finished ride cannot restart")
        print("Camera transport, AP video, orientation, reconnect and ride recording tests passed")
    }
}
