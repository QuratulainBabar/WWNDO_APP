package com.wwngo.app;

import android.content.ComponentName;
import android.nfc.NfcAdapter;
import android.nfc.Tag;
import android.nfc.cardemulation.CardEmulation;
import android.nfc.tech.IsoDep;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.WindowManager;
import androidx.annotation.NonNull;
import io.flutter.embedding.android.FlutterFragmentActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

public class MainActivity extends FlutterFragmentActivity {
  private static final String METHOD_CHANNEL = "com.wwngo.app/nfc_hce";
  private static final String EVENT_CHANNEL = "com.wwngo.app/nfc_hce_events";

  private final Handler mainHandler = new Handler(Looper.getMainLooper());
  private EventChannel.EventSink nfcEvents;
  private NfcAdapter nfcAdapter;
  private boolean readerActive = false;
  private WwngoCrossProximity crossProximity;

  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
    nfcAdapter = NfcAdapter.getDefaultAdapter(this);
  }

  @Override
  public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
    super.configureFlutterEngine(flutterEngine);

    crossProximity = new WwngoCrossProximity(this);

    new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), METHOD_CHANNEL)
        .setMethodCallHandler(
            (call, result) -> {
              switch (call.method) {
                case "startEmulation":
                  {
                    stopReaderInternal();
                    String payload = call.argument("payload");
                    WwngoHceService.resetSession();
                    WwngoHceService.payload = payload != null ? payload : "";
                    WwngoHceService.active = true;
                    WwngoHceService.onSelected = () -> emitEvent("tapped");
                    setHcePreferred(true);
                    result.success(true);
                    break;
                  }
                case "stopEmulation":
                  WwngoHceService.active = false;
                  WwngoHceService.onSelected = null;
                  WwngoHceService.payload = "";
                  setHcePreferred(false);
                  result.success(true);
                  break;
                case "startReader":
                  {
                    stopEmulationInternal();
                    boolean ok = startReaderInternal();
                    result.success(ok);
                    break;
                  }
                case "stopReader":
                  stopReaderInternal();
                  result.success(true);
                  break;
                case "isHceSupported":
                  result.success(nfcAdapter != null);
                  break;
                default:
                  result.notImplemented();
                  break;
              }
            });

    new EventChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), EVENT_CHANNEL)
        .setStreamHandler(
            new EventChannel.StreamHandler() {
              @Override
              public void onListen(Object arguments, EventChannel.EventSink events) {
                nfcEvents = events;
              }

              @Override
              public void onCancel(Object arguments) {
                nfcEvents = null;
              }
            });

    new MethodChannel(
            flutterEngine.getDartExecutor().getBinaryMessenger(),
            WwngoCrossProximity.METHOD_CHANNEL)
        .setMethodCallHandler(
            (call, result) -> crossProximity.handleMethod(call.method, call.arguments, result));

    new EventChannel(
            flutterEngine.getDartExecutor().getBinaryMessenger(),
            WwngoCrossProximity.EVENT_CHANNEL)
        .setStreamHandler(
            new EventChannel.StreamHandler() {
              @Override
              public void onListen(Object arguments, EventChannel.EventSink events) {
                crossProximity.setEventSink(events);
              }

              @Override
              public void onCancel(Object arguments) {
                crossProximity.setEventSink(null);
              }
            });
  }

  @Override
  public void onRequestPermissionsResult(
      int requestCode, @NonNull String[] permissions, @NonNull int[] grantResults) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults);
    if (crossProximity != null) {
      crossProximity.onRequestPermissionsResult(requestCode, grantResults);
    }
  }

  @Override
  protected void onPause() {
    // Keep NFC sessions while screen is on this activity; release preferred
    // service only when Flutter stops emulation explicitly.
    super.onPause();
  }

  @Override
  protected void onDestroy() {
    stopReaderInternal();
    stopEmulationInternal();
    if (crossProximity != null) {
      crossProximity.stop();
    }
    super.onDestroy();
  }

  private void stopEmulationInternal() {
    WwngoHceService.active = false;
    WwngoHceService.onSelected = null;
    WwngoHceService.payload = "";
    setHcePreferred(false);
  }

  private void setHcePreferred(boolean preferred) {
    try {
      if (nfcAdapter == null) return;
      CardEmulation ce = CardEmulation.getInstance(nfcAdapter);
      ComponentName component = new ComponentName(this, WwngoHceService.class);
      if (preferred) {
        ce.setPreferredService(this, component);
      } else {
        ce.unsetPreferredService(this);
      }
    } catch (Exception ignored) {
    }
  }

  private boolean startReaderInternal() {
    if (nfcAdapter == null || !nfcAdapter.isEnabled()) return false;
    if (readerActive) return true;
    try {
      Bundle extras = new Bundle();
      // Longer presence-check delay keeps fragile phone↔phone HCE links alive
      // at ~1–2 cm (default checks can drop IsoDep too aggressively).
      extras.putInt(NfcAdapter.EXTRA_READER_PRESENCE_CHECK_DELAY, 3000);
      int flags =
          NfcAdapter.FLAG_READER_NFC_A
              | NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK
              | NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS;
      nfcAdapter.enableReaderMode(this, this::onPeerTag, flags, extras);
      readerActive = true;
      return true;
    } catch (Exception e) {
      readerActive = false;
      return false;
    }
  }

  private void stopReaderInternal() {
    if (!readerActive || nfcAdapter == null) {
      readerActive = false;
      return;
    }
    try {
      nfcAdapter.disableReaderMode(this);
    } catch (Exception ignored) {
    }
    readerActive = false;
  }

  private void onPeerTag(Tag tag) {
    if (tag == null) return;
    IsoDep iso = IsoDep.get(tag);
    if (iso == null) return;
    try {
      iso.connect();
      iso.setTimeout(8000);
      byte[] select =
          concat(
              new byte[] {0x00, (byte) 0xA4, 0x04, 0x00, (byte) WwngoHceService.AID.length},
              WwngoHceService.AID,
              new byte[] {0x00});
      byte[] selectResp = iso.transceive(select);
      if (!apduOk(selectResp)) {
        iso.close();
        return;
      }

      byte[] getData = new byte[] {(byte) 0x80, 0x01, 0x00, 0x00, 0x00};
      String payload = "";
      try {
        byte[] dataResp = iso.transceive(getData);
        if (apduOk(dataResp) && dataResp.length > 2) {
          payload =
              new String(
                  Arrays.copyOf(dataResp, dataResp.length - 2), StandardCharsets.UTF_8);
        }
      } catch (Exception ignored) {
        // SELECT success alone is enough for WWNGO peer proximity.
      }
      iso.close();
      emitEvent("peer:" + (payload == null ? "" : payload));
    } catch (Exception e) {
      try {
        iso.close();
      } catch (Exception ignored) {
      }
    }
  }

  private void emitEvent(String value) {
    mainHandler.post(
        () -> {
          if (nfcEvents != null) {
            nfcEvents.success(value);
          }
        });
  }

  private static boolean apduOk(byte[] resp) {
    return resp != null
        && resp.length >= 2
        && (resp[resp.length - 2] & 0xFF) == 0x90
        && (resp[resp.length - 1] & 0xFF) == 0x00;
  }

  private static byte[] concat(byte[]... parts) {
    int len = 0;
    for (byte[] p : parts) len += p.length;
    byte[] out = new byte[len];
    int o = 0;
    for (byte[] p : parts) {
      System.arraycopy(p, 0, out, o, p.length);
      o += p.length;
    }
    return out;
  }
}
