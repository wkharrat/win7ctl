import org.virtualbox_7_0.*;
import java.util.List;

/**
 * Minimal HID helper for win7ctl (VirtualBox 7.0 Java/XPCOM bindings).
 *   VBoxHid VM res
 *   VBoxHid VM leds
 *   VBoxHid VM move X Y
 *   VBoxHid VM click X Y [left|right|middle] [count]
 *   VBoxHid VM drag X1 Y1 X2 Y2
 *   VBoxHid VM wheel X Y DZ
 * Coordinates are 0-based guest screen pixels (same as screenshotpng).
 */
public class VBoxHid {
  static void sleep(long ms) { try { Thread.sleep(ms); } catch (InterruptedException e) { } }

  public static void main(String[] a) {
    if (a.length < 2) { System.err.println("usage: VBoxHid VM res|leds|move|click|drag|wheel ..."); System.exit(2); }
    VirtualBoxManager mgr = VirtualBoxManager.createInstance(null);
    int rc = 0;
    ISession s = null;
    try {
      IMachine m = mgr.getVBox().findMachine(a[0]);
      if (m.getState() != MachineState.Running) {
        System.err.println("ERROR: VM not running (state=" + m.getState() + ")"); System.exit(3);
      }
      s = mgr.getSessionObject();
      m.lockMachine(s, LockType.Shared);
      IConsole c = s.getConsole();
      IMouse mo = c.getMouse();
      String cmd = a[1];
      switch (cmd) {
        case "res": {
          Holder<Long> w = new Holder<>(), h = new Holder<>(), b = new Holder<>();
          Holder<Integer> x = new Holder<>(), y = new Holder<>(); Holder<GuestMonitorStatus> st = new Holder<>();
          c.getDisplay().getScreenResolution(0L, w, h, b, x, y, st);
          System.out.println(w.value + "x" + h.value + " abs=" + mo.getAbsoluteSupported());
          break;
        }
        case "leds": {
          List<KeyboardLED> l = c.getKeyboard().getKeyboardLEDs();
          System.out.println("numlock=" + l.contains(KeyboardLED.NumLock) + " capslock=" + l.contains(KeyboardLED.CapsLock)
              + " scrolllock=" + l.contains(KeyboardLED.ScrollLock));
          break;
        }
        case "move": {
          int x = Integer.parseInt(a[2]) + 1, y = Integer.parseInt(a[3]) + 1;
          mo.putMouseEventAbsolute(x, y, 0, 0, 0);
          break;
        }
        case "click": {
          int x = Integer.parseInt(a[2]) + 1, y = Integer.parseInt(a[3]) + 1;
          String btn = a.length > 4 ? a[4] : "left";
          int n = a.length > 5 ? Integer.parseInt(a[5]) : 1;
          int mask = btn.equals("right") ? 2 : btn.equals("middle") ? 4 : 1;
          mo.putMouseEventAbsolute(x, y, 0, 0, 0); sleep(60);
          for (int i = 0; i < n; i++) {
            mo.putMouseEventAbsolute(x, y, 0, 0, mask); sleep(40);
            mo.putMouseEventAbsolute(x, y, 0, 0, 0); sleep(70);
          }
          break;
        }
        case "drag": {
          int x1 = Integer.parseInt(a[2]) + 1, y1 = Integer.parseInt(a[3]) + 1;
          int x2 = Integer.parseInt(a[4]) + 1, y2 = Integer.parseInt(a[5]) + 1;
          mo.putMouseEventAbsolute(x1, y1, 0, 0, 0); sleep(60);
          mo.putMouseEventAbsolute(x1, y1, 0, 0, 1); sleep(80);
          for (int i = 1; i <= 10; i++) {
            mo.putMouseEventAbsolute(x1 + (x2 - x1) * i / 10, y1 + (y2 - y1) * i / 10, 0, 0, 1); sleep(30);
          }
          mo.putMouseEventAbsolute(x2, y2, 0, 0, 0);
          break;
        }
        case "wheel": {
          int x = Integer.parseInt(a[2]) + 1, y = Integer.parseInt(a[3]) + 1, dz = Integer.parseInt(a[4]);
          mo.putMouseEventAbsolute(x, y, 0, 0, 0); sleep(40);
          mo.putMouseEventAbsolute(x, y, dz, 0, 0);
          break;
        }
        default:
          System.err.println("ERROR: unknown command " + cmd); rc = 2;
      }
    } catch (VBoxException e) {
      System.err.println("ERROR: " + e.getMessage()); rc = 1;
    } finally {
      try { if (s != null && s.getState() == SessionState.Locked) s.unlockMachine(); } catch (Exception e) { }
      mgr.cleanup();
    }
    System.exit(rc);
  }
}
