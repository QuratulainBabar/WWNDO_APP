package com.wwngo.app;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;
import android.util.SparseArray;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

/**
 * Android↔iPhone close-range handoff via BLE.
 * Completes only when the peer advertises as iOS (same-OS Android stays on NFC).
 */
public final class WwngoCrossProximity {
  public static final String METHOD_CHANNEL = "com.wwngo.app/cross_proximity";
  public static final String EVENT_CHANNEL = "com.wwngo.app/cross_proximity_events";

  /** 16-bit BLE UUID — full 128-bit UUID + mfg data exceeds the 31-byte adv limit. */
  private static final UUID SERVICE_UUID =
      UUID.fromString("0000a1b2-0000-1000-8000-00805f9b34fb");
  private static final ParcelUuid SERVICE_PARCEL = new ParcelUuid(SERVICE_UUID);
  private static final int MANUFACTURER_ID = 0x18FF;
  private static final byte PLATFORM_ANDROID = 1;
  private static final byte PLATFORM_IOS = 2;
  /** Strong signal only — backs nearly together, not room-scale. */
  private static final int MIN_RSSI = -55;
  private static final int PERMISSION_REQ = 7719;
  /** AdvertiseCallback.ADVERTISE_FAILED_DATA_TOO_LARGE */
  private static final int ADV_FAIL_DATA_TOO_LARGE = 1;

  private final Activity activity;
  private final Handler mainHandler = new Handler(Looper.getMainLooper());

  private EventChannel.EventSink events;
  private String sessionToken = "";
  private boolean active = false;
  private boolean completed = false;
  private Runnable pendingStart;

  private BluetoothAdapter adapter;
  private BluetoothLeAdvertiser advertiser;
  private BluetoothLeScanner scanner;

  private boolean advertiseCompactFallbackTried = false;

  private final AdvertiseCallback advertiseCallback =
      new AdvertiseCallback() {
        @Override
        public void onStartFailure(int errorCode) {
          // (1) DATA_TOO_LARGE — retry with manufacturer-only packet once.
          if (errorCode == ADV_FAIL_DATA_TOO_LARGE && !advertiseCompactFallbackTried) {
            advertiseCompactFallbackTried = true;
            startAdvertisingCompact();
            return;
          }
          // Keep scanning; don't surface raw BLE codes on the NFC screen.
          android.util.Log.w("WwngoCrossProximity", "BLE advertise failed: " + errorCode);
        }
      };

  private final ScanCallback scanCallback =
      new ScanCallback() {
        @Override
        public void onScanResult(int callbackType, ScanResult result) {
          handleScan(result);
        }

        @Override
        public void onScanFailed(int errorCode) {
          emit("error:BLE scan failed (" + errorCode + ")");
        }
      };

  public WwngoCrossProximity(Activity activity) {
    this.activity = activity;
    BluetoothManager mgr =
        (BluetoothManager) activity.getSystemService(Activity.BLUETOOTH_SERVICE);
    if (mgr != null) {
      adapter = mgr.getAdapter();
    }
  }

  public void setEventSink(EventChannel.EventSink sink) {
    events = sink;
  }

  public void handleMethod(String method, Object args, MethodChannel.Result result) {
    switch (method) {
      case "isSupported":
        result.success(isBleReady());
        break;
      case "start":
        {
          String token = null;
          if (args instanceof java.util.Map) {
            Object raw = ((java.util.Map<?, ?>) args).get("sessionToken");
            if (raw != null) token = raw.toString();
          }
          if (token == null || token.trim().isEmpty()) {
            result.error("BAD_ARGS", "sessionToken required", null);
            return;
          }
          start(token.trim());
          result.success(true);
          break;
        }
      case "stop":
        stop();
        result.success(true);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  public void onRequestPermissionsResult(int requestCode, int[] grantResults) {
    if (requestCode != PERMISSION_REQ) return;
    Runnable pending = pendingStart;
    pendingStart = null;
    if (pending == null) return;
    if (grantResults.length > 0 && allGranted(grantResults)) {
      pending.run();
    } else {
      emit("error:Bluetooth permission required for Android–iPhone handoff");
    }
  }

  private boolean isBleReady() {
    return activity.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)
        && adapter != null;
  }

  private void start(String token) {
    stop();
    completed = false;
    active = true;
    sessionToken = normalize(token);

    if (!isBleReady()) {
      emit("error:Bluetooth LE not available");
      return;
    }
    if (adapter != null && !adapter.isEnabled()) {
      emit("error:Turn on Bluetooth for Android–iPhone handoff");
      return;
    }

    if (!hasPermissions()) {
      pendingStart = this::startAdvertisingAndScanning;
      requestPermissions();
      return;
    }
    startAdvertisingAndScanning();
  }

  @SuppressLint("MissingPermission")
  private void startAdvertisingAndScanning() {
    if (!active || adapter == null) return;
    try {
      advertiser = adapter.getBluetoothLeAdvertiser();
      scanner = adapter.getBluetoothLeScanner();
      if (advertiser == null || scanner == null) {
        emit("error:Bluetooth LE unavailable on this phone");
        return;
      }

      advertiseCompactFallbackTried = false;
      // Stop any previous session so we don't hit ALREADY_STARTED.
      try {
        advertiser.stopAdvertising(advertiseCallback);
      } catch (Exception ignored) {
      }

      // Primary packet: 16-bit service UUID + compact mfg payload (fits 31-byte limit).
      // Scan response carries the same mfg data for stacks that merge it.
      byte[] payload = buildPayload(PLATFORM_ANDROID, shortToken(sessionToken));
      AdvertiseSettings settings = advertiseSettings();
      AdvertiseData data =
          new AdvertiseData.Builder()
              .setIncludeDeviceName(false)
              .addServiceUuid(SERVICE_PARCEL)
              .addManufacturerData(MANUFACTURER_ID, payload)
              .build();
      AdvertiseData scanResponse =
          new AdvertiseData.Builder()
              .setIncludeDeviceName(false)
              .addManufacturerData(MANUFACTURER_ID, payload)
              .build();
      advertiser.startAdvertising(settings, data, scanResponse, advertiseCallback);

      try {
        scanner.stopScan(scanCallback);
      } catch (Exception ignored) {
      }
      ScanSettings scanSettings =
          new ScanSettings.Builder()
              .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
              .build();
      // No service filter: iPhone ads use local name, not always our UUID.
      scanner.startScan(null, scanSettings, scanCallback);
    } catch (SecurityException se) {
      emit("error:Bluetooth permission required for Android–iPhone handoff");
    } catch (Exception e) {
      emit("error:" + (e.getMessage() == null ? "BLE start failed" : e.getMessage()));
    }
  }

  @SuppressLint("MissingPermission")
  private void startAdvertisingCompact() {
    if (!active || advertiser == null) return;
    try {
      try {
        advertiser.stopAdvertising(advertiseCallback);
      } catch (Exception ignored) {
      }
      byte[] payload = buildPayload(PLATFORM_ANDROID, shortToken(sessionToken));
      AdvertiseData data =
          new AdvertiseData.Builder()
              .setIncludeDeviceName(false)
              .addManufacturerData(MANUFACTURER_ID, payload)
              .build();
      AdvertiseData scanResponse =
          new AdvertiseData.Builder()
              .setIncludeDeviceName(false)
              .addServiceUuid(SERVICE_PARCEL)
              .build();
      advertiser.startAdvertising(advertiseSettings(), data, scanResponse, advertiseCallback);
    } catch (Exception e) {
      android.util.Log.w("WwngoCrossProximity", "compact advertise failed", e);
    }
  }

  private static AdvertiseSettings advertiseSettings() {
    return new AdvertiseSettings.Builder()
        .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
        .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
        .setConnectable(false)
        .setTimeout(0)
        .build();
  }

  @SuppressLint("MissingPermission")
  private void handleScan(ScanResult result) {
    if (!active || completed || result == null) return;
    if (result.getRssi() < MIN_RSSI) return;
    if (result.getScanRecord() == null) return;

    // iPhone advertises local name "w2:<shortToken>" (mfg data is unreliable on iOS).
    String name = result.getScanRecord().getDeviceName();
    if (name != null && name.startsWith("w2:")) {
      String peerTok = name.substring(3).trim();
      if (shortToken(sessionToken).equals(peerTok)) {
        completed = true;
        emit("peer:" + sessionToken);
        return;
      }
    }

    // Ignore other Android advertisers (same-OS uses NFC).
    SparseArray<byte[]> arr = result.getScanRecord().getManufacturerSpecificData();
    if (arr == null) return;
    byte[] mfg = arr.get(MANUFACTURER_ID);
    if (mfg == null || mfg.length < 2) return;
    if (mfg[0] == PLATFORM_ANDROID) return;
    if (mfg[0] != PLATFORM_IOS) return;
    String peerTok = new String(mfg, 1, mfg.length - 1, StandardCharsets.UTF_8).trim();
    if (!shortToken(sessionToken).equals(peerTok)) return;
    completed = true;
    emit("peer:" + sessionToken);
  }

  @SuppressLint("MissingPermission")
  public void stop() {
    active = false;
    pendingStart = null;
    advertiseCompactFallbackTried = false;
    try {
      if (advertiser != null) {
        advertiser.stopAdvertising(advertiseCallback);
      }
    } catch (Exception ignored) {
    }
    try {
      if (scanner != null) {
        scanner.stopScan(scanCallback);
      }
    } catch (Exception ignored) {
    }
    advertiser = null;
    scanner = null;
    sessionToken = "";
  }

  private boolean hasPermissions() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
      return true;
    }
    return ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_SCAN)
            == PackageManager.PERMISSION_GRANTED
        && ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_ADVERTISE)
            == PackageManager.PERMISSION_GRANTED
        && ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_CONNECT)
            == PackageManager.PERMISSION_GRANTED;
  }

  private void requestPermissions() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
      startAdvertisingAndScanning();
      return;
    }
    ActivityCompat.requestPermissions(
        activity,
        new String[] {
          Manifest.permission.BLUETOOTH_SCAN,
          Manifest.permission.BLUETOOTH_ADVERTISE,
          Manifest.permission.BLUETOOTH_CONNECT
        },
        PERMISSION_REQ);
  }

  private static boolean allGranted(int[] grantResults) {
    for (int r : grantResults) {
      if (r != PackageManager.PERMISSION_GRANTED) return false;
    }
    return grantResults.length > 0;
  }

  private void emit(String value) {
    mainHandler.post(
        () -> {
          if (events != null) events.success(value);
        });
  }

  private static byte[] buildPayload(byte platform, String shortTok) {
    // Keep manufacturer payload tiny so adv + UUID stays under 31 bytes.
    byte[] tok = shortTok.getBytes(StandardCharsets.UTF_8);
    if (tok.length > 12) {
      byte[] clipped = new byte[12];
      System.arraycopy(tok, 0, clipped, 0, 12);
      tok = clipped;
    }
    byte[] out = new byte[1 + tok.length];
    out[0] = platform;
    System.arraycopy(tok, 0, out, 1, tok.length);
    return out;
  }

  private static String normalize(String raw) {
    String t = raw.trim();
    if (t.startsWith("wwngo:")) return t;
    return "wwngo:" + t;
  }

  private static String shortToken(String token) {
    String[] parts = token.split(":");
    if (parts.length >= 3) return parts[1] + ":" + parts[2];
    return token.length() > 20 ? token.substring(0, 20) : token;
  }
}
