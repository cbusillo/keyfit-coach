import CryptoKit
import Foundation
@preconcurrency import Network

/// The secret a device and the Mac share. The Mac makes it when it approves a device and puts it on the device
/// through the device's existing pairing with the Mac, so the network never carries it.
public struct LinkKey: Codable, Equatable, Sendable {
    public var deviceID: String
    public var name: String
    /// 32 random bytes.
    public var secret: Data

    public init(deviceID: String, name: String, secret: Data) {
        self.deviceID = deviceID
        self.name = name
        self.secret = secret
    }

    public static func make(deviceID: String, name: String) -> LinkKey {
        LinkKey(deviceID: deviceID, name: name, secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    /// The file the camera app reads its key from, in its Documents folder.
    public static let fileName = "link-key.json"
}

public enum Link {
    /// The Bonjour service type every device advertises; each device's service name is its device ID.
    public static let serviceType = "_keyfit._tcp"

    /// TCP with TLS on a pre-shared key: only a peer holding this device's key can connect, and the stream is
    /// encrypted. Each device has its own key, named by its device ID.
    /// `direct` also allows Apple's device-to-device wireless.
    public static func parameters(for key: LinkKey, direct: Bool = true) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let psk = HMAC<SHA256>.authenticationCode(for: Data(key.deviceID.utf8), using: SymmetricKey(data: key.secret))
        let pskData = Data(psk).withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(key.deviceID.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, pskData as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(
            tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        )
        // Every connection proves its key afresh: a resumed session was let in on an earlier one's, whatever key it brought.
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_tls_tickets_enabled(tls.securityProtocolOptions, false)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 3
        tcp.connectionDropTime = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = direct
        return parameters
    }

    static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
}

/// One framed JSON stream over a connection. Everything runs on the queue it is started on.
final class LinkStream<Incoming: Decodable & Sendable, Outgoing: Encodable & Sendable>: @unchecked Sendable {
    let connection: NWConnection
    private var reader = LinkFraming.Reader()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    var onMessage: ((Incoming) -> Void)?
    var onReady: (() -> Void)?
    var onEnd: ((String) -> Void)?
    /// A message that arrived whole but did not decode, which means the two apps were built from different types.
    /// Called once per distinct reason, so a stream of them does not flood.
    var onUnreadable: ((String) -> Void)?
    private var lastUnreadable: String?
    private var ended = false
    /// Reads no faster than this many bytes a second, to try out a slow link; nil reads as it comes.
    var readsAtMost: Double?

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start(on queue: DispatchQueue) {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                onReady?()
                receive()
            case let .failed(error), let .waiting(error):
                end("\(error)")
            case .cancelled:
                end("cancelled")
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ message: Outgoing) {
        guard !ended, let body = try? encoder.encode(message) else { return }
        connection.send(content: LinkFraming.frame(body), completion: .contentProcessed { _ in })
    }

    func cancel() {
        end("closed here")
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [self] data, _, complete, error in
            if let data, !data.isEmpty {
                do {
                    for body in try reader.add(data) {
                        do {
                            onMessage?(try decoder.decode(Incoming.self, from: body))
                        } catch {
                            let reason = "\(error)"
                            if reason != lastUnreadable {
                                lastUnreadable = reason
                                onUnreadable?(reason)
                            }
                        }
                    }
                } catch {
                    end("broken stream: \(error)")
                    return
                }
            }
            if let error {
                end("\(error)")
            } else if complete {
                end("closed by the other side")
            } else if let limit = readsAtMost, let count = data?.count, let queue = connection.queue {
                queue.asyncAfter(deadline: .now() + Double(count) / limit) { [self] in if !ended { receive() } }
            } else {
                receive()
            }
        }
    }

    private func end(_ reason: String) {
        guard !ended else { return }
        ended = true
        connection.cancel()
        onEnd?(reason)
    }
}

/// The device's side: advertises itself, accepts the Mac, streams messages to it and passes its commands on.
/// The newest connection wins. Messages sent while no Mac is connected are dropped, except the latest of each
/// standing kind (who the device is, its cameras, its state, its camera settings), which go to every new connection.
public final class DeviceLink: @unchecked Sendable {
    private let key: LinkKey
    private let advertise: Bool
    private let queue = DispatchQueue(label: "keyfit.link.device")
    private var listener: NWListener?
    private var stream: LinkStream<MacMessage, DeviceMessage>?
    /// Connections that have not proved their key yet.
    private var callers: [LinkStream<MacMessage, DeviceMessage>] = []
    private static let callersKept = 4
    private var standing: [String: DeviceMessage] = [:]
    private let onCommand: @Sendable (MacMessage) -> Void
    /// Called on the link's queue with the listening port once it is ready, and with a note on each change.
    public var onEvent: (@Sendable (String) -> Void)?
    public var onPort: (@Sendable (UInt16) -> Void)?

    /// `advertise` is false only in tests, which connect by address instead of by name.
    public init(key: LinkKey, advertise: Bool = true, onCommand: @escaping @Sendable (MacMessage) -> Void) {
        self.key = key
        self.advertise = advertise
        self.onCommand = onCommand
    }

    public func start() {
        queue.async { [self] in listen() }
    }

    public func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            callers.forEach { $0.cancel() }
            stream?.cancel()
            stream = nil
        }
    }

    public func send(_ message: DeviceMessage) {
        queue.async { [self] in
            if message.isStanding { standing[message.kind] = message }
            stream?.send(message)
        }
    }

    private func listen() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: Link.parameters(for: key))
            if advertise { listener.service = NWListener.Service(name: key.deviceID, type: Link.serviceType) }
            listener.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue { onPort?(port) }
                    onEvent?("listening")
                case let .failed(error):
                    onEvent?("listener failed: \(error); listening again")
                    self.listener = nil
                    listener.cancel()
                    queue.asyncAfter(deadline: .now() + 2) { [self] in listen() }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [self] connection in accept(connection) }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onEvent?("could not listen: \(error)")
            queue.asyncAfter(deadline: .now() + 2) { [self] in listen() }
        }
    }

    private func accept(_ connection: NWConnection) {
        // The Mac that is connected stays until the new one has proved its key.
        if callers.count >= Self.callersKept { callers.removeFirst().cancel() }
        let next = LinkStream<MacMessage, DeviceMessage>(connection)
        next.onReady = { [self, weak next] in
            guard let next else { return }
            callers.removeAll { $0 === next }
            let last = stream
            stream = next
            last?.cancel()
            onEvent?("Mac connected")
            let order = ["hello", "inventory", "deviceState", "camera"]
            for kind in order { if let message = standing[kind] { next.send(message) } }
        }
        next.onMessage = { [self, weak next] message in
            if case let .clock(macSentMs) = message {
                let received = Link.nowMs()
                next?.send(.clock(ClockReply(macSentMs: macSentMs, deviceReceivedMs: received, deviceSentMs: Link.nowMs())))
            } else {
                onCommand(message)
            }
        }
        next.onUnreadable = { [self] reason in onEvent?("a command from the Mac could not be read (apps built from different versions): \(reason)") }
        next.onEnd = { [self, weak next] reason in
            if stream === next {
                stream = nil
                // Nobody is watching any more.
                onCommand(.pictures(false))
                onCommand(.watch(nil))
            }
            callers.removeAll { $0 === next }
            onEvent?("Mac disconnected: \(reason)")
        }
        callers.append(next)
        next.start(on: queue)
        queue.asyncAfter(deadline: .now() + MacLink.giveUpAfter) { [self, weak next] in
            if let next, callers.contains(where: { $0 === next }) { next.cancel() }
        }
    }
}

/// The Mac's side of one device: connects to it by name (or by address in tests), reconnects by itself, keeps the
/// clock offset current, and hands every message on with the Mac time it arrived.
public final class MacLink: @unchecked Sendable {
    public let key: LinkKey
    private let endpoint: NWEndpoint
    private let queue: DispatchQueue
    private var stream: LinkStream<DeviceMessage, MacMessage>?
    private var clock = ClockEstimator()
    private var lag = LinkLag()
    /// The last question that was answered, by when it was asked.
    private var answeredMs = 0.0
    private let latestEstimate = NSLock()
    private var published: ClockEstimator.Estimate?
    private var running = false
    private var pinging: DispatchSourceTimer?
    public private(set) var connected = false

    /// Called on the link's queue with each message, the Mac time it arrived, and the clock estimate at that moment.
    public var onMessage: (@Sendable (DeviceMessage, _ macReceivedMs: Double, ClockEstimator.Estimate?) -> Void)?
    public var onConnection: (@Sendable (_ connected: Bool, _ note: String) -> Void)?
    public var onClock: (@Sendable (ClockEstimator.Estimate) -> Void)?
    /// A message from the device that this Mac could not decode: the two apps were built from different versions.
    public var onUnreadable: (@Sendable (String) -> Void)?

    public static let pingEvery: TimeInterval = 0.5
    public static let retryAfter: TimeInterval = 2
    /// A try that has not connected by then is given up for the next.
    static let giveUpAfter: TimeInterval = 6
    /// The network first: over the device-to-device link an iPhone's pictures fell six seconds behind. That link is for when there is no
    /// network between them, so only every third try in a row may take it.
    static func mayGoDirect(failures: Int) -> Bool { failures % 3 == 2 }
    private var failures = 0
    /// Its app was just opened: tries follow close on each other until then, and none is waited for long.
    private var hurriedUntil = Date.distantPast
    private var hurried: Bool { Date() < hurriedUntil }

    /// The app on the other side has just been opened. Without this a try begun while it was away held up the next by as much as eight seconds.
    public func hurry(for seconds: TimeInterval = 15) {
        queue.async { [self] in
            guard running, !connected else { return }
            hurriedUntil = Date() + seconds
            if let stream { stream.cancel() } else { connect() }
        }
    }

    public init(key: LinkKey, endpoint: NWEndpoint? = nil) {
        self.key = key
        self.endpoint = endpoint ?? .service(name: key.deviceID, type: Link.serviceType, domain: "local.", interface: nil)
        queue = DispatchQueue(label: "keyfit.link.mac.\(key.deviceID)")
    }

    public func start() {
        queue.async { [self] in
            running = true
            connect()
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            stream?.cancel()
            stream = nil
        }
    }

    public func send(_ message: MacMessage) {
        queue.async { [self] in stream?.send(message) }
    }

    /// Makes the link slow on purpose, in bytes a second; nil ends it. Kept over a connection started afresh.
    public func slow(to limit: Double?) {
        queue.async { [self] in
            readsAtMost = limit
            stream?.readsAtMost = limit
        }
    }

    private var readsAtMost: Double?

    /// The current clock estimate, safe to read from any thread, the link's own queue included.
    public var estimate: ClockEstimator.Estimate? {
        latestEstimate.withLock { published }
    }

    private func connect() {
        guard running, stream == nil else { return }
        let next = LinkStream<DeviceMessage, MacMessage>(NWConnection(to: endpoint, using: Link.parameters(for: key, direct: Self.mayGoDirect(failures: failures))))
        next.onReady = { [self] in
            connected = true
            failures = 0
            clock = ClockEstimator()
            answeredMs = Link.nowMs()
            latestEstimate.withLock { published = nil }
            onConnection?(true, "connected")
            startPinging()
        }
        next.onMessage = { [self] message in
            let received = Link.nowMs()
            if case let .clock(reply) = message {
                clock.add(reply, macReceivedMs: received)
                let estimate = clock.estimate
                latestEstimate.withLock { published = estimate }
                if let estimate { onClock?(estimate) }
                answeredMs = reply.macSentMs
                if lag.add(roundTripMs: received - reply.macSentMs, ms: received) { return startAfresh() }
            }
            if case let .picture(picture) = message { stream?.send(.pictureArrived(captureS: picture.captureS)) }
            onMessage?(message, received, latestEstimate.withLock { published })
        }
        next.onUnreadable = { [self] reason in onUnreadable?(reason) }
        next.onEnd = { [self, weak next] reason in
            guard stream === next else { return }
            stream = nil
            pinging?.cancel()
            pinging = nil
            if connected { onConnection?(false, reason) } else { failures += 1 }
            connected = false
            queue.asyncAfter(deadline: .now() + (hurried ? 0.3 : Self.retryAfter)) { [self] in connect() }
        }
        stream = next
        next.readsAtMost = readsAtMost
        next.start(on: queue)
        queue.asyncAfter(deadline: .now() + (hurried ? 2 : Self.giveUpAfter)) { [self, weak next] in
            if let next, stream === next, !connected { next.cancel() }
        }
    }

    /// What waits on the device goes with the old connection.
    private func startAfresh() {
        hurriedUntil = Date() + 5
        stream?.cancel()
    }

    private func startPinging() {
        pinging?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.pingEvery)
        timer.setEventHandler { [self] in
            let now = Link.nowMs()
            // Answers that do not come at all say so as well.
            if now - answeredMs > 5 * Self.pingEvery * 1000, lag.add(roundTripMs: now - answeredMs, ms: now) { return startAfresh() }
            stream?.send(.clock(macSentMs: now))
        }
        timer.resume()
        pinging = timer
    }
}
