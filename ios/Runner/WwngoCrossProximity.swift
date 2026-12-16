import CoreBluetooth
import Flutter
import Foundation
import UIKit

/// Android↔iPhone close-range handoff via BLE.
/// Completes only when the peer advertises as Android (iPhone↔iPhone stays on NI).
final class WwngoCrossProximity: NSObject {
  static let shared = WwngoCrossProximity()

  private let methodChannelName = "com.wwngo.app/cross_proximity"
  private let eventChannelName = "com.wwngo.app/cross_proximity_events"

  /// 16-bit UUID (must match Android WwngoCrossProximity).
  private let serviceUUID = CBUUID(string: "A1B2")
  private let manufacturerId: UInt16 = 0x18FF
  private let platformAndroid: UInt8 = 1
  /// Strong signal only — backs nearly together.
  private let minRssi = -55

  private var methodChannel: FlutterMethodChannel?
  private var eventSink: FlutterEventSink?

  private var sessionToken = ""
  private var active = false
  private var completed = false

  private var peripheralManager: CBPeripheralManager?
  private var centralManager: CBCentralManager?
  private var pendingStart = false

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
      result(true)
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
    active = true
    self.sessionToken = normalize(sessionToken)
    pendingStart = true

    peripheralManager = CBPeripheralManager(delegate: self, queue: .main)
    centralManager = CBCentralManager(delegate: self, queue: .main, options: nil)
  }

  func stop() {
    active = false
    pendingStart = false
    if let central = centralManager, central.state == .poweredOn {
      central.stopScan()
    }
    if let peripheral = peripheralManager, peripheral.state == .poweredOn {
      peripheral.stopAdvertising()
    }
    peripheralManager = nil
    centralManager = nil
    sessionToken = ""
  }

  private func tryBegin() {
    guard active, pendingStart else { return }
    guard let peripheral = peripheralManager, peripheral.state == .poweredOn else { return }
    guard let central = centralManager, central.state == .poweredOn else { return }
    pendingStart = false
    startAdvertising()
    startScanning()
  }

  private func startAdvertising() {
    guard let peripheral = peripheralManager else { return }
    // iOS does not reliably expose custom manufacturer data while advertising.
    // Local name carries platform marker + short session token for Android scanners.
    let name = "w2:\(shortToken(sessionToken))"
    peripheral.startAdvertising([
      CBAdvertisementDataServiceUUIDsKey: [serviceUUID],
      CBAdvertisementDataLocalNameKey: name,
    ])
  }

  private func startScanning() {
    guard let central = centralManager else { return }
    central.scanForPeripherals(
      withServices: [serviceUUID],
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
    )
  }

  private func handleAdvertisement(_ advertisementData: [String: Any], rssi: NSNumber) {
    guard active, !completed else { return }
    if rssi.intValue < minRssi { return }

    guard let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
          mfg.count >= 4
    else { return }

    // CoreBluetooth gives company id (2 LE) + our payload
    let company = UInt16(mfg[0]) | (UInt16(mfg[1]) << 8)
    guard company == manufacturerId else { return }

    let platform = mfg[2]
    guard platform == platformAndroid else { return } // ignore iPhone↔iPhone BLE

    let tokData = mfg.subdata(in: 3..<mfg.count)
    guard let peerTok = String(data: tokData, encoding: .utf8)?.trimmingCharacters(
      in: .whitespacesAndNewlines
    ),
      peerTok == shortToken(sessionToken)
    else { return }

    completed = true
    emit("peer:\(sessionToken)")
  }

  private func emit(_ value: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(value)
    }
  }

  private func normalize(_ raw: String) -> String {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("wwngo:") { return t }
    return "wwngo:\(t)"
  }

  private func shortToken(_ token: String) -> String {
    let parts = token.split(separator: ":")
    if parts.count >= 3 {
      return "\(parts[1]):\(parts[2])"
    }
    return String(token.prefix(20))
  }

}

extension WwngoCrossProximity: FlutterStreamHandler {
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

extension WwngoCrossProximity: CBPeripheralManagerDelegate {
  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    if peripheral.state == .poweredOn {
      tryBegin()
    } else if peripheral.state == .poweredOff {
      emit("error:Turn on Bluetooth for Android–iPhone handoff")
    } else if peripheral.state == .unauthorized {
      emit("error:Bluetooth permission required for Android–iPhone handoff")
    }
  }
}

extension WwngoCrossProximity: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state == .poweredOn {
      tryBegin()
    } else if central.state == .poweredOff {
      emit("error:Turn on Bluetooth for Android–iPhone handoff")
    } else if central.state == .unauthorized {
      emit("error:Bluetooth permission required for Android–iPhone handoff")
    }
  }

  func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    handleAdvertisement(advertisementData, rssi: RSSI)
  }
}
