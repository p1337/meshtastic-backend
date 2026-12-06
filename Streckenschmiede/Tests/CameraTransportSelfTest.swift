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
        print("Camera RTMP, DJI R SDK, DUML and connection capability tests passed")
    }
}
