import Foundation
import IOBluetooth
import MicBridgeSupport
import MicLinkCore

/// Only called with control frames that passed FrameParser framing and CRC checks.
/// The passive path never infers a Record or Power press from a change of state.
struct RemoteKeys {
    private let link = LinkButtonDetector()
    private var lastSequence: UInt16?
    private var lastPress: [MicButton:Double] = [:]

    mutating func receive(_ frame: [UInt8], linkOnly: Bool, time: TimeInterval) -> MicButton? {
        let button: MicButton
        if linkOnly {
            guard link.observe(frame, time: time) else { return nil }
            button = .link
        } else {
            guard let event = MicKeyTestEvent(frame: frame) else { return nil }
            if let previous = lastSequence {
                let delta = event.sequence &- previous
                guard delta > 0, delta < 0x8000 else { return nil }
            }
            lastSequence = event.sequence
            button = event.button
        }
        guard time - (lastPress[button] ?? -.infinity) >= 0.25 else { return nil }
        lastPress[button] = time
        return button
    }
}

/// Single-use, main-run-loop transport for one already connected DJI Mic 2.
/// Does not change audio defaults, reconnect records or transmitter settings.
/// Only the short-press mode is temporarily changed, after a verified handshake.
final class MicTransport: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var onStatus: ((String) -> Void)?
    var onReady: ((Bool) -> Void)?
    var onButton: ((MicButton) -> Void)?
    var onSamples: (([Float]) -> Void)?
    var onBattery: ((Int?) -> Void)?
    var onClosed: (() -> Void)?
    var decodeAudio = false {
        didSet { if !decodeAudio { decoder = nil } }
    }
    private(set) var linkOnly = false
    private enum State { case idle, discovery, opening, handshake, ready, restoring, closing, closed }
    private var state: State = .idle
    private var timer: Timer?
    private var device: IOBluetoothDevice?
    private var handle: BluetoothConnectionHandle?
    private var channel: IOBluetoothRFCOMMChannel?
    private var parser = FrameParser(requireContinuousAudio: false)
    private var decoder: LC3Decoder?
    private var keys = RemoteKeys()
    private var pending: MicControlQuery?
    private var write: NSMutableData?
    private var sequence = UInt16.random(in: 1...60000)
    private var next: MicControlCommand?
    private var firmware = ""
    private var modePossible = false
    private var batteryDue = 0.0
    private var batteryDeadline = 0.0
    private var lastBatteryRequest = -Double.infinity
    private var seenStatus = false
    private var lastAudio: TimeInterval?
    private var deadline: TimeInterval = 0
    private var finalMessage = "Disconnected."
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var sameLink: Bool {
        guard let device else { return false }
        return device.isConnected() && device.connectionHandle == handle
    }

    func start() {
        guard state == .idle else { return }
        let candidates = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter {
            MicModel.identify($0.name ?? "") == .mic2 && $0.isConnected()
        }
        guard candidates.count == 1, let mic = candidates.first else {
            finish(candidates.isEmpty ? "Connect DJI Mic 2 in Bluetooth Settings and allow Bluetooth access."
                   : "Keep only one DJI Mic 2 transmitter connected.")
            return
        }
        device = mic
        handle = mic.connectionHandle
        state = .discovery
        deadline = now + 10
        let tick = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
        onStatus?("Checking the Mic 2 Bluetooth service…")
        guard state == .discovery else { return }
        if mic.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1101)) != nil {
            openService(mic)
        } else if mic.performSDPQuery(self) != 0 {
            finish("Cannot read the Mic 2 Bluetooth services. Reconnect and try again.")
        }
    }

    @objc func sdpQueryComplete(_ mic: IOBluetoothDevice!, status: IOReturn) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.sdpQueryComplete(mic, status: status) }
            return
        }
        guard state == .discovery, let mic, mic === device else { return }
        guard status == 0 else { finish("Mic 2 Bluetooth service discovery failed."); return }
        openService(mic)
    }

    private func openService(_ mic: IOBluetoothDevice) {
        var port: BluetoothRFCOMMChannelID = 0
        guard sameLink, let service = mic.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1101)),
              service.getRFCOMMChannelID(&port) == 0, port == 10 else {
            finish("No compatible Mic 2 serial service. Check Bluetooth pairing and reconnect.")
            return
        }
        state = .opening
        deadline = now + 10
        var opened: IOBluetoothRFCOMMChannel?
        let status = mic.openRFCOMMChannelAsync(&opened, withChannelID: port, delegate: self)
        guard state == .opening else { return }
        channel = opened
        if status != 0 { finish("Cannot open Mic 2. Close other mic utilities and reconnect.") }
    }

    func rfcommChannelOpenComplete(_ opened: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rfcommChannelOpenComplete(opened, status: error) }
            return
        }
        guard state == .opening else {
            if state == .closing, error == 0, sameLink { _ = opened?.close() }
            return
        }
        guard error == 0, let opened, opened.isOpen(), sameLink else {
            finish("Mic 2 serial connection failed. Reconnect in Bluetooth Settings.")
            return
        }
        channel = opened
        state = .handshake
        deadline = now + 10
        guard opened.getMTU() != 666 else {
            end("Unreliable Mic 2 connection (MTU 666). Power-cycle the transmitter and reconnect.")
            return
        }
        onStatus?("Waiting for verified Mic 2 audio and button status…")
    }

    private func poll() {
        guard state != .closed else { return }
        guard sameLink else { finish("Bluetooth disconnected. Reconnect the Mic 2."); return }
        if state == .closing {
            if now >= deadline { finish(finalMessage + " Channel close unconfirmed. Restart the mic.") }
            return
        }
        if state == .restoring {
            if now >= deadline { close() } else { sendNext() }
            return
        }
        if state != .ready && now >= deadline {
            end("Mic 2 did not confirm the connection. Stop using native DJI Bluetooth audio and reconnect.")
            return
        }
        if let lastAudio, now - lastAudio > 3 {
            end("Mic 2 stream stopped. Check audio routing and reconnect.")
            return
        }
        if state == .ready {
            guard !linkOnly else { return }
            if pending?.command == .battery && now >= batteryDeadline {
                batteryFailed()
            }
            if now >= batteryDue, pending == nil, next == nil, write == nil,
               let lastAudio, now - lastAudio < 0.5 {
                next = .battery
                lastBatteryRequest = now
                batteryDeadline = now + 5
                batteryDue = now + 120
                sendNext()
            }
            return
        }
        guard state == .handshake else { return }
        if seenStatus, lastAudio != nil, firmware.isEmpty, pending == nil, next == nil {
            next = .version
        }
        sendNext()
    }

    func refreshBattery() {
        guard state == .ready, now - lastBatteryRequest >= 5 else { return }
        batteryDue = 0
    }

    private func batteryFailed() {
        pending = nil
        next = nil
        batteryDue = now + 30
        onBattery?(nil)
    }

    /// Keep a single write alive until its callback. A reply can arrive before that callback.
    private func sendNext() {
        guard let command = next, pending == nil, write == nil, let channel, channel.isOpen() else { return }
        guard (state == .ready && command == .battery) ||
              (state == .restoring && command == .keyTestOff) ||
              (state == .handshake && [.version, .audioConfiguration, .keyTestOn].contains(command)) else { return }
        sequence &+= 1
        guard let request = try? MicControlQuery(command: command, sequence: sequence),
              request.packet.count <= Int(channel.getMTU()) else {
            commandFailed()
            return
        }
        let bytes = NSMutableData(data: Data(request.packet))
        next = nil
        pending = request
        write = bytes
        if command == .keyTestOn { modePossible = true }
        if state == .handshake { deadline = now + 8 }
        let error = channel.writeAsync(bytes.mutableBytes, length: UInt16(bytes.length), refcon: bytes.mutableBytes)
        if error != 0 {
            write = nil
            commandFailed()
        }
    }

    func rfcommChannelWriteComplete(_ source: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rfcommChannelWriteComplete(source, refcon: refcon, status: error) }
            return
        }
        guard source === channel, let refcon, refcon == write?.mutableBytes else { return }
        write = nil
        if error != 0, pending != nil { commandFailed() }
    }

    private func commandFailed() {
        if state == .ready { batteryFailed() }
        else if state == .restoring { close() }
        else { end("Mic 2 did not accept the button setup. Restart the transmitter and retry.") }
    }

    func rfcommChannelData(_ source: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length count: Int) {
        guard let pointer, (1...65536).contains(count) else { return }
        let data = Data(bytes: pointer, count: count)
        let arrival = ProcessInfo.processInfo.systemUptime
        if Thread.isMainThread { receive(source, data, arrival) }
        else { DispatchQueue.main.async { [weak self] in self?.receive(source, data, arrival) } }
    }

    private func receive(_ source: IOBluetoothRFCOMMChannel?, _ data: Data, _ arrival: TimeInterval) {
        guard source === channel, state == .handshake || state == .ready || state == .restoring else { return }
        do {
            let gaps = parser.audioDiscontinuities
            let packets = try parser.feed(data)
            let fresh = now - arrival < 0.35 && gaps == parser.audioDiscontinuities
            for packet in packets {
                if !packet.audio.isEmpty {
                    lastAudio = arrival
                    if state == .ready && decodeAudio {
                        if decoder == nil { decoder = try LC3Decoder() }
                        var pcm: [Float] = []
                        for part in packet.audio { pcm += try decoder!.decode(part) }
                        if now - arrival < 0.35 { onSamples?(pcm) }
                    }
                }
                guard let frame = packet.control else { continue }
                if frame.count == 58, frame[4] == 0x3a, frame[5] == 2, frame[8] == 0,
                   frame[9] == 2, frame[10] == 0xff { seenStatus = true }
                if state == .ready, let pending, pending.command == .battery,
                   frame[8] == 0x80, frame[9] == 5, frame[10] == 6 {
                    // Ignore another transaction's reply. A missing or malformed
                    // percentage must not take down a working button connection.
                    do {
                        if let payload = try pending.reply(frame) {
                            self.pending = nil
                            onBattery?(Int(payload[0]))
                        }
                    } catch { batteryFailed() }
                    continue
                }
                if let pending, let result = try pending.reply(frame) {
                    self.pending = nil
                    acceptReply(pending.command, result)
                } else if state == .ready, let key = keys.receive(frame, linkOnly: linkOnly, time: arrival),
                          fresh, now - arrival < 0.35, let lastAudio, now - lastAudio < 0.5,
                          source?.isOpen() == true, sameLink {
                    onButton?(key)
                }
            }
        } catch {
            // A malformed frame must never produce a button. Start clean for the exit ACK.
            parser = FrameParser(requireContinuousAudio: false)
            if state != .restoring { end("Invalid Mic 2 stream. Reconnect the transmitter.") }
        }
    }

    private func acceptReply(_ command: MicControlCommand, _ payload: [UInt8]) {
        if command == .keyTestOff, state == .restoring {
            modePossible = false
            finalMessage = finalMessage == "Disconnected." ? "Disconnected. Mic buttons restored." : finalMessage
            close()
            return
        }
        guard state == .handshake else { return }
        switch command {
        case .version:
            let version = Array(payload[22..<26])
            firmware = version.reversed().map { String(format: "%02d", Int($0)) }.joined(separator: ".")
            if version == [31, 2, 5, 4] {
                next = .audioConfiguration
            } else {
                // A verified status route exists. Observe only its Link rising edge.
                linkOnly = true
                ready()
            }
        case .audioConfiguration:
            guard (try? Mic2AudioConfiguration(reply: payload)) != nil else {
                end("Unexpected Mic 2 configuration. No button settings changed.")
                return
            }
            guard payload[18] & 1 == 0 else {
                end("Stop onboard recording on the Mic 2 before connecting.")
                return
            }
            next = .keyTestOn
        case .keyTestOn: ready()
        default: commandFailed()
        }
    }

    private func ready() {
        state = .ready
        onStatus?("Mic 2 · \(firmware) · " + (linkOnly ? "Link only (experimental)" : "Record, Link & Power ready"))
        if state == .ready { onReady?(true) }
    }

    func stop() { end("Disconnected.") }

    private func end(_ message: String) {
        guard state != .restoring, state != .closing, state != .closed else { return }
        finalMessage = message
        let wasReady = state == .ready
        state = .restoring
        decodeAudio = false
        if wasReady { onReady?(false) }
        pending = nil
        next = nil
        guard modePossible, sameLink, channel?.isOpen() == true else { close(); return }
        onStatus?("Restoring normal Mic 2 buttons…")
        next = .keyTestOff
        deadline = now + 3
        // poll() waits for any in-flight write before sending the exit command.
    }

    private func close() {
        guard state != .closed && state != .closing else { return }
        state = .closing
        pending = nil
        next = nil
        deadline = now + 2
        guard let channel, sameLink else { finish(finalMessage); return }
        _ = channel.close()
    }

    func rfcommChannelClosed(_ source: IOBluetoothRFCOMMChannel!) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rfcommChannelClosed(source) }
            return
        }
        guard let source, source === channel, !source.isOpen() else { return }
        finish(state == .closing || state == .restoring ? finalMessage : "Mic 2 connection closed unexpectedly.")
    }

    private func finish(_ message: String) {
        guard state != .closed else { return }
        let wasReady = state == .ready
        state = .closed
        timer?.invalidate()
        timer = nil
        decodeAudio = false
        _ = channel?.setDelegate(nil)
        channel = nil
        device = nil
        if wasReady { onReady?(false) }
        onStatus?(message + (modePossible ? " Restart the Mic 2 to restore its buttons." : ""))
        let callback = onClosed
        onClosed = nil
        callback?()
    }
}
