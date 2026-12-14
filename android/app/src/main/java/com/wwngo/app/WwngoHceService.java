package com.wwngo.app;

import android.nfc.cardemulation.HostApduService;
import android.os.Bundle;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * Host Card Emulation so a peer phone in reader mode can discover this device
 * over NFC (reader↔reader alone never fires onDiscovered).
 */
public class WwngoHceService extends HostApduService {
  /** Proprietary AID: F0 01 WNGO 01 */
  public static final byte[] AID =
      new byte[] {(byte) 0xF0, 0x01, 0x57, 0x4E, 0x47, 0x4F, 0x01};

  private static final byte[] SELECT_OK = hex("9000");
  private static final byte[] UNKNOWN = hex("6A82");
  private static final byte[] SELECT_PREFIX = hex("00A40400");

  public static volatile String payload = "";
  public static volatile boolean active = false;
  public static volatile Runnable onSelected;
  private static volatile boolean notified = false;

  @Override
  public byte[] processCommandApdu(byte[] command, Bundle extras) {
    if (!active || command == null || command.length < 4) {
      return UNKNOWN;
    }

    // SELECT by name (AID)
    if (isSelectAid(command)) {
      notifySelectedOnce();
      return SELECT_OK;
    }

    // Custom GET DATA: 80 01 00 00
    if (command[0] == (byte) 0x80
        && command[1] == 0x01
        && command[2] == 0x00
        && command[3] == 0x00) {
      notifySelectedOnce();
      byte[] body = payload.getBytes(StandardCharsets.UTF_8);
      byte[] out = new byte[body.length + 2];
      System.arraycopy(body, 0, out, 0, body.length);
      out[body.length] = (byte) 0x90;
      out[body.length + 1] = 0x00;
      return out;
    }

    return UNKNOWN;
  }

  @Override
  public void onDeactivated(int reason) {
    // no-op — Flutter owns session lifecycle
  }

  private static boolean isSelectAid(byte[] command) {
    if (command.length < 5 + AID.length) return false;
    if (command[0] != 0x00 || command[1] != (byte) 0xA4 || command[2] != 0x04) {
      return false;
    }
    int lc = command[4] & 0xFF;
    if (lc != AID.length || command.length < 5 + lc) return false;
    byte[] aid = Arrays.copyOfRange(command, 5, 5 + lc);
    return Arrays.equals(aid, AID);
  }

  private static void notifySelectedOnce() {
    if (notified) return;
    notified = true;
    Runnable cb = onSelected;
    if (cb != null) {
      try {
        cb.run();
      } catch (Exception ignored) {
      }
    }
  }

  /** Reset one-shot notify when a new emulation session starts. */
  public static void resetSession() {
    notified = false;
  }

  private static byte[] hex(String s) {
    int len = s.length();
    byte[] data = new byte[len / 2];
    for (int i = 0; i < len; i += 2) {
      data[i / 2] =
          (byte)
              ((Character.digit(s.charAt(i), 16) << 4)
                  + Character.digit(s.charAt(i + 1), 16));
    }
    return data;
  }
}
