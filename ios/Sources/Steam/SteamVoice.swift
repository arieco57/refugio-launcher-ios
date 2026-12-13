// ISteamUser's voice, for The Forest's walkie talkie: the microphone as Steam's own packets and back, so it works
// with players on PC. A packet, little endian:
//   u64 SteamID, then blocks {u8 type, ...}: 11 = u16 sample rate; 6 = u16 length, frames {u16 length, u16 number,
//   Opus}; 0 = u16 samples of silence. It ends with the CRC32 of what comes before.
import AVFoundation

final class SteamVoice: @unchecked Sendable {
    static let shared = SteamVoice()

    private static let rate = 24000.0
    private static let frame = 480          // 20 ms
    private static var opus: AVAudioFormat {
        var d = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                            mBytesPerPacket: 0, mFramesPerPacket: UInt32(frame), mBytesPerFrame: 0,
                                            mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &d)!
    }
    private static let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!

    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private var recording = false
    private var encoder: AVAudioConverter?
    private var samples: [Int16] = []       // captured, not yet a whole frame
    private var frames: [Data] = []         // encoded, not yet taken by the game
    private var number: UInt16 = 0
    private var decoders: [UInt64: AVAudioConverter] = [:]      // one per speaker

    // MARK: recording

    func start() {
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            guard granted else { return NSLog("voice: no microphone permission") }
            DispatchQueue.main.async { self?.record() }
        }
        lock.lock(); recording = true; lock.unlock()
    }

    private func record() {
        lock.lock(); let wanted = recording; lock.unlock()
        guard wanted, !engine.isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
                try session.setActive(true)
            }
            let input = engine.inputNode
            let heard = input.outputFormat(forBus: 0)
            guard heard.sampleRate > 0, let resample = AVAudioConverter(from: heard, to: Self.pcm) else { return }
            encoder = AVAudioConverter(from: Self.pcm, to: Self.opus)
            input.installTap(onBus: 0, bufferSize: 1024, format: heard) { [weak self] buffer, _ in
                self?.hear(buffer, resample)
            }
            try engine.start()
        } catch { NSLog("voice: %@", String(describing: error)) }
    }

    func stop() {
        lock.lock()
        recording = false
        samples = []
        lock.unlock()
        if engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
    }

    private func hear(_ buffer: AVAudioPCMBuffer, _ resample: AVAudioConverter) {
        let room = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.pcm, frameCapacity: room) else { return }
        var given = false
        resample.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        guard out.frameLength > 0, let data = out.int16ChannelData else { return }
        lock.lock(); defer { lock.unlock() }
        guard recording else { return }
        samples += UnsafeBufferPointer(start: data[0], count: Int(out.frameLength))
        while samples.count >= Self.frame {
            if let packet = encode(Array(samples.prefix(Self.frame))) { frames.append(packet) }
            samples.removeFirst(Self.frame)
        }
        if frames.count > 100 { frames.removeFirst(frames.count - 100) }      // two seconds nobody took
    }

    private func encode(_ frame: [Int16]) -> Data? {
        guard let encoder, let source = AVAudioPCMBuffer(pcmFormat: Self.pcm, frameCapacity: AVAudioFrameCount(frame.count)) else { return nil }
        source.frameLength = source.frameCapacity
        frame.withUnsafeBufferPointer { source.int16ChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        let out = AVAudioCompressedBuffer(format: Self.opus, packetCapacity: 4, maximumPacketSize: 1500)
        var given = false
        encoder.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : source
        }
        guard out.byteLength > 0 else { return nil }
        return Data(bytes: out.data, count: Int(out.byteLength))
    }

    // what has been said since the last call, as one packet of at most `room` bytes
    func take(user: UInt64, room: Int) -> Data? {
        lock.lock(); defer { lock.unlock() }
        var body = Data(), used = 0
        while used < frames.count, 19 + body.count + 4 + frames[used].count <= min(room, 8000) {
            Self.append(&body, UInt16(frames[used].count))
            Self.append(&body, number)
            body += frames[used]
            number &+= 1
            used += 1
        }
        guard used > 0 else { return nil }
        frames.removeFirst(used)
        var packet = Data()
        Self.append(&packet, user)
        packet.append(11); Self.append(&packet, UInt16(Self.rate))
        packet.append(6); Self.append(&packet, UInt16(body.count))
        packet += body
        Self.append(&packet, Self.crc(packet))
        return packet
    }

    // MARK: playing

    // another player's packet as 16 bit mono at `wanted` samples a second; nil if it is not one of Steam's
    func decode(_ packet: Data, wanted: Int) -> Data? {
        let d = [UInt8](packet)
        guard d.count > 12, wanted > 0 else { return nil }
        let end = d.count - 4
        func u16(_ at: Int) -> Int { Int(d[at]) | Int(d[at + 1]) << 8 }
        let crc = (0..<4).reduce(UInt32(0)) { $0 | UInt32(d[end + $1]) << (8 * UInt32($1)) }
        guard Self.crc(Data(d[0..<end])) == crc else { return nil }
        let speaker = (0..<8).reduce(UInt64(0)) { $0 | UInt64(d[$1]) << (8 * UInt64($1)) }
        lock.lock(); defer { lock.unlock() }

        var heard: [Int16] = []             // at 24000
        var at = 8
        while at + 3 <= end {
            let type = d[at], value = u16(at + 1)
            at += 3
            switch type {
            case 11: continue
            case 0: heard += [Int16](repeating: 0, count: min(value * Int(Self.rate) / wanted, Int(Self.rate)))
            case 6:
                let stop = min(at + value, end)
                while at + 2 <= stop {
                    let length = u16(at)
                    at += 2
                    if length == 0xFFFF { decoders[speaker] = nil; continue }
                    guard at + 2 + length <= stop, length > 0 else { return nil }
                    at += 2
                    heard += play(speaker, Data(d[at..<at + length]))
                    at += length
                }
            default: return nil
            }
        }
        // to the rate the game plays at
        let count = heard.count * wanted / Int(Self.rate)
        var out = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            let x = Double(i) * Self.rate / Double(wanted)
            let j = Int(x), part = x - Double(j)
            let next = heard[min(j + 1, heard.count - 1)]
            out[i] = Int16(Double(heard[j]) * (1 - part) + Double(next) * part)
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func play(_ speaker: UInt64, _ packet: Data) -> [Int16] {
        guard let decoder = decoders[speaker] ?? AVAudioConverter(from: Self.opus, to: Self.pcm) else { return [] }
        decoders[speaker] = decoder
        let source = AVAudioCompressedBuffer(format: Self.opus, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.copyBytes(to: source.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
        source.byteLength = UInt32(packet.count)
        source.packetCount = 1
        source.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0,
                                                                          mDataByteSize: UInt32(packet.count))
        // a frame is 20 ms, but other encoders may put up to 120 in one
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.pcm, frameCapacity: AVAudioFrameCount(Self.frame * 6)) else { return [] }
        var given = false
        decoder.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : source
        }
        guard out.frameLength > 0, let data = out.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }

    // MARK: bytes

    private static func append<T: FixedWidthInteger>(_ d: inout Data, _ v: T) {
        withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) }
    }

    private static let table: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
    }
    private static func crc(_ d: Data) -> UInt32 {
        ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
}
