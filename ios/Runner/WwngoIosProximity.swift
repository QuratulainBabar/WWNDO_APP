import Flutter
import Foundation
import MultipeerConnectivity
import NearbyInteraction

/// iPhone↔iPhone close-range handoff via Nearby Interaction (UWB) +
/// MultipeerConnectivity for discovery-token exchange.
/// Does not affect Android NFC/HCE.
final class WwngoIosProximity: NSObject {
  static let shared = WwngoIosProximity()

  private let methodChannelName = "com.wwngo.app/ios_proximity"
  private let eventChannelName = "com.wwngo.app/ios_proximity_events"

  private var methodChannel: FlutterMethodChannel?
  private var eventSink: FlutterEventSink?

  private var sessionToken = ""
  private var myPeerID: MCPeerID?
  private var session: MCSession?
  private var advertiser: MCNearbyServiceAdvertiser?
  private var browser: MCNearbyServiceBrowser?

  private var niSession: NISession?
  private var completed = false
  /// Match NFC working range: ~1.5 in / 4 cm max.
  private let maxDistanceMeters: Float = 0.04

  private let serviceType = "wwngo-ho"

  func setup(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: messenger
    )
    methodChannel?.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }

    let events = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: messenger
    )
    events.setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      if #available(iOS 16.0, *) {
        result(NISession.isSupported)
      } else {
        result(false)
      }
    case "start":
      guard let args = call.arguments as? [String: Any],
            let token = args["sessionToken"] as? String,
            !token.isEmpty
      else {
        result(
          FlutterError(
            code: "BAD_ARGS",
            message: "sessionToken required",
            details: nil
          )
        )
        return
      }
      start(sessionToken: token)
      result(true)
    case "stop":
      stop()
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(sessionToken: String) {
    stop()
    completed = false
    self.sessionToken = normalize(sessionToken)

    if #available(iOS 16.0, *), !NISession.isSupported {
      emit("error:Nearby Interaction requires iPhone 11 or newer with UWB")
      return
    }

    let peerID = MCPeerID(displayName: UIDevice.current.name)
    myPeerID = peerID
    let mc = MCSession(
      peer: peerID,
      securityIdentity: nil,
      encryptionPreference: .required
    )
    mc.delegate = self
    session = mc

    let info = ["t": shortToken(self.sessionToken)]
    let adv = MCNearbyServiceAdvertiser(
      peer: peerID,
      discoveryInfo: info,
      serviceType: serviceType
    )
    adv.delegate = self
    advertiser = adv
    adv.startAdvertisingPeer()

    let br = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
    br.delegate = self
    browser = br
    br.startBrowsingForPeers()

    if #available(iOS 16.0, *) {
      let ni = NISession()
      ni.delegate = self
      niSession = ni
    }
  }

  func stop() {
    advertiser?.stopAdvertisingPeer()
    browser?.stopBrowsingForPeers()
    session?.disconnect()
    advertiser = nil
    browser = nil
    session = nil
    myPeerID = nil
    if #available(iOS 16.0, *) {
      niSession?.invalidate()
    }
    niSession = nil
    sessionToken = ""
  }

  private func emit(_ value: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(value)
    }
  }

  private func completeIfNeeded() {
    guard !completed else { return }
    completed = true
    emit("peer:\(sessionToken)")
  }

  private func normalize(_ raw: String) -> String {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("wwngo:") { return t }
    return "wwngo:\(t)"
  }

  /// Short stable key for MPC discoveryInfo (size-limited).
  private func shortToken(_ token: String) -> String {
    let parts = token.split(separator: ":")
    if parts.count >= 3 {
      return "\(parts[1]):\(parts[2])"
    }
    return String(token.prefix(48))
  }

  private func tokensMatch(_ a: String, _ b: String) -> Bool {
    shortToken(normalize(a)) == shortToken(normalize(b))
  }

  private func sendDiscoveryToken(to peer: MCPeerID) {
    guard #available(iOS 16.0, *),
          let ni = niSession,
          let tokenData = try? NSKeyedArchiver.archivedData(
            withRootObject: ni.discoveryToken,
            requiringSecureCoding: true
          ),
          let mc = session
    else { return }
    try? mc.send(tokenData, toPeers: [peer], with: .reliable)
  }

  private func runNi(with peerToken: NIDiscoveryToken) {
    guard #available(iOS 16.0, *), let ni = niSession else { return }
    let config = NINearbyPeerConfiguration(peerToken: peerToken)
    ni.run(config)
  }
}

// MARK: - EventChannel

extension WwngoIosProximity: FlutterStreamHandler {
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

// MARK: - MPC

extension WwngoIosProximity: MCSessionDelegate {
  func session(
    _ session: MCSession,
    peer peerID: MCPeerID,
    didChange state: MCSessionState
  ) {
    if state == .connected {
      sendDiscoveryToken(to: peerID)
    }
  }

  func session(
    _ session: MCSession,
    didReceive data: Data,
    fromPeer peerID: MCPeerID
  ) {
    guard #available(iOS 16.0, *) else { return }
    guard
      let token = try? NSKeyedUnarchiver.unarchivedObject(
        ofClass: NIDiscoveryToken.self,
        from: data
      )
    else { return }
    DispatchQueue.main.async { [weak self] in
      self?.runNi(with: token)
    }
  }

  func session(
    _ session: MCSession,
    didReceive stream: InputStream,
    withName streamName: String,
    fromPeer peerID: MCPeerID
  ) {}

  func session(
    _ session: MCSession,
    didStartReceivingResourceWithName resourceName: String,
    fromPeer peerID: MCPeerID,
    with progress: Progress
  ) {}

  func session(
    _ session: MCSession,
    didFinishReceivingResourceWithName resourceName: String,
    fromPeer peerID: MCPeerID,
    at localURL: URL?,
    withError error: Error?
  ) {}
}

extension WwngoIosProximity: MCNearbyServiceAdvertiserDelegate {
  func advertiser(
    _ advertiser: MCNearbyServiceAdvertiser,
    didReceiveInvitationFromPeer peerID: MCPeerID,
    withContext context: Data?,
    invitationHandler: @escaping (Bool, MCSession?) -> Void
  ) {
    invitationHandler(true, session)
  }
}

extension WwngoIosProximity: MCNearbyServiceBrowserDelegate {
  func browser(
    _ browser: MCNearbyServiceBrowser,
    foundPeer peerID: MCPeerID,
    withDiscoveryInfo info: [String: String]?
  ) {
    let peerTok = info?["t"] ?? ""
    guard tokensMatch("wwngo:\(peerTok)", sessionToken)
            || shortToken(sessionToken) == peerTok
    else { return }
    guard let session else { return }
    browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
  }

  func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

// MARK: - Nearby Interaction

@available(iOS 16.0, *)
extension WwngoIosProximity: NISessionDelegate {
  func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
    for obj in nearbyObjects {
      if let d = obj.distance, d <= maxDistanceMeters {
        completeIfNeeded()
        return
      }
    }
  }

  func session(_ session: NISession, didRemove nearbyObjects: [NINearbyObject], reason: NINearbyObject.RemovalReason) {}

  func sessionWasSuspended(_ session: NISession) {}

  func sessionSuspensionEnded(_ session: NISession) {
    // Peer config must be re-run after suspension; wait for next token.
  }

  func session(_ session: NISession, didInvalidateWith error: Error) {
    emit("error:\(error.localizedDescription)")
  }
}
