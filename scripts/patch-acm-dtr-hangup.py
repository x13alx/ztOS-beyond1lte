#!/usr/bin/env python3
"""Hang up the gadget serial tty when the host drops DTR (ztOS, Galaxy S10).

Écrit pour ztOS beyond1lte, 2026-12-12 (branche 052-formeb, défaut de
sécurité relevé par x13alx le 2026-12-12 : la console série rend la session
précédente quand on ferme le terminal du PC et qu'on le rouvre).

The console is the ACM function of our USB gadget (ttyGS0, zboot-usb-gadget).
Upstream f_acm stores the host's SET_CONTROL_LINE_STATE and does nothing else
with it (its own "FIXME" says so); u_serial hangs the tty up only when the
USB link goes away (gserial_disconnect). Closing the terminal on the PC
clears DTR but leaves the cable in, so the login shell on ttyGS0 stayed open
and the next terminal got it back without a login.

This adds gserial_hangup() to u_serial (same locks and same tty_hangup() as
gserial_disconnect, which runs from irq too; the USB link and the endpoints
stay up) and calls it from f_acm when DTR goes from set to clear. tty_hangup
sends SIGHUP to the session on the tty: the shell and login end, and systemd
starts serial-getty@ttyGS0 again (Restart=always), which asks for a login.
A host that never sets DTR is not hung up (only a set-to-clear change counts).

Applied to every profile (like our other kernel patches) so the source tree
stays the same; without USB_F_ACM nothing of it is built.
    python3 -I scripts/patch-acm-dtr-hangup.py KERNEL_SRC
"""
import sys
from pathlib import Path

root = Path(sys.argv[1])
fun = root / "drivers/usb/gadget/function"
paths = {"acm": fun / "f_acm.c", "us": fun / "u_serial.c", "uh": fun / "u_serial.h"}
text = {k: p.read_text() for k, p in paths.items()}
marker = "gserial_hangup"
done = [k for k in text if marker in text[k]]
if len(done) == 3:
    print("patch-acm-dtr-hangup: already applied")
    sys.exit(0)
if done:
    sys.exit(f"patch-acm-dtr-hangup: partially applied patch ({', '.join(done)})")

changes = {
    "uh": [("void gserial_disconnect(struct gserial *);\n",
            "void gserial_disconnect(struct gserial *);\n"
            "void gserial_hangup(struct gserial *gser);\t/* ztOS: the host dropped DTR */\n")],
    "us": [("EXPORT_SYMBOL_GPL(gserial_disconnect);\n", """EXPORT_SYMBOL_GPL(gserial_disconnect);

/**
 * gserial_hangup - the host closed its end of the port (ztOS, Galaxy S10)
 * @gser: the function, on which gserial_connect() was called
 * Context: any (usually from irq), like gserial_disconnect()
 *
 * Hangs up the tty, as a modem line does when the carrier goes: the session
 * on it gets SIGHUP and ends, and the next open finds a new login. The USB
 * link and its endpoints stay as they are.
 */
void gserial_hangup(struct gserial *gser)
{
	struct gs_port	*port;
	unsigned long	flags;

	spin_lock_irqsave(&serial_port_lock, flags);
	port = gser->ioport;
	if (port) {
		spin_lock(&port->port_lock);
		if (port->port.count > 0 && port->port.tty)
			tty_hangup(port->port.tty);
		spin_unlock(&port->port_lock);
	}
	spin_unlock_irqrestore(&serial_port_lock, flags);
}
EXPORT_SYMBOL_GPL(gserial_hangup);
""")],
    "acm": [("""		/* FIXME we should not allow data to flow until the
		 * host sets the USB_CDC_CTRL_DTR bit; and when it clears
		 * that bit, we should return to that no-flow state.
		 */
		acm->port_handshake_bits = w_value;
""", """		/* FIXME we should not allow data to flow until the
		 * host sets the USB_CDC_CTRL_DTR bit; and when it clears
		 * that bit, we should return to that no-flow state.
		 */
		/* ztOS (Galaxy S10): DTR set, then cleared: the host closed
		 * the port. Hang the tty up so the session on it ends. */
		if ((acm->port_handshake_bits & USB_CDC_CTRL_DTR) &&
				!(w_value & USB_CDC_CTRL_DTR))
			gserial_hangup(&acm->port);
		acm->port_handshake_bits = w_value;
""")],
}
for k, lst in changes.items():
    for old, new in lst:
        if text[k].count(old) != 1:
            sys.exit(f"patch-acm-dtr-hangup: anchor changed in {paths[k].name}: {old.splitlines()[0]!r}")
        text[k] = text[k].replace(old, new)
for k, p in paths.items():
    p.write_text(text[k])
print("patch-acm-dtr-hangup: applied")
