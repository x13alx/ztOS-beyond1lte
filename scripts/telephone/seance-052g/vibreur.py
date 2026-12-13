#!/usr/bin/env python3
# vibreur.py : une vibration par l'interface « force feedback » du noyau
# (Documentation/input/ff.rst ; include/uapi/linux/input.h). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   python3 -I -B vibreur.py /dev/input/eventN DUREE_MS
#
# Écriture V1 de la séance groupée de la 0.5.2 : un effet FF_RUMBLE (le seul
# que max77693-haptic déclare, par ff-memless) est chargé (EVIOCSFF), joué
# (EV_FF, 1), arrêté (EV_FF, 0) puis retiré (EVIOCRMFF). Rien d'autre.
# Code 0 si tout a été accepté par le noyau ; 1 sinon (message sur une ligne).
import fcntl
import os
import struct
import sys
import time

EV_FF = 0x15
FF_RUMBLE = 0x50
# struct ff_effect sur arm64 (et x86_64) : type u16, id s16, direction u16,
# trigger {u16 button, u16 interval}, replay {u16 length, u16 delay}, puis
# l'union, alignée sur 8 (ff_periodic_effect porte un pointeur) : 48 octets.
# ff_rumble_effect = {u16 strong_magnitude, u16 weak_magnitude} au début de
# l'union (décalage 16).
FF_EFFECT = struct.Struct('=HhHHHHH2xHH28x')
assert FF_EFFECT.size == 48
EVIOCSFF = (1 << 30) | (FF_EFFECT.size << 16) | (ord('E') << 8) | 0x80
EVIOCRMFF = (1 << 30) | (4 << 16) | (ord('E') << 8) | 0x81
# struct input_event sur 64 bits : timeval (2 × s64), u16 type, u16 code, s32 value
INPUT_EVENT = struct.Struct('=qqHHi')
assert INPUT_EVENT.size == 24


def effet(duree_ms, force=0xC000):
	return FF_EFFECT.pack(FF_RUMBLE, -1, 0, 0, 0, duree_ms, 0, force, force)


def main(argv):
	if len(argv) != 3 or not argv[1].startswith('/dev/input/event'):
		print('vibreur : usage : vibreur.py /dev/input/eventN DUREE_MS')
		return 1
	try:
		duree = int(argv[2])
	except ValueError:
		duree = -1
	if not 50 <= duree <= 1000:
		print('vibreur : durée hors de 50..1000 ms')
		return 1
	try:
		fd = os.open(argv[1], os.O_RDWR)
	except OSError as e:
		print('vibreur : %s : %s' % (argv[1], e.strerror))
		return 1
	try:
		buf = bytearray(effet(duree))
		fcntl.ioctl(fd, EVIOCSFF, buf, True)
		ident = FF_EFFECT.unpack(bytes(buf))[1]
		os.write(fd, INPUT_EVENT.pack(0, 0, EV_FF, ident, 1))
		time.sleep(duree / 1000.0 + 0.1)
		os.write(fd, INPUT_EVENT.pack(0, 0, EV_FF, ident, 0))
		fcntl.ioctl(fd, EVIOCRMFF, ident)
		print('vibreur : effet %d joué %d ms, arrêté, retiré' % (ident, duree))
		return 0
	except OSError as e:
		print('vibreur : refus du noyau : %s' % e.strerror)
		return 1
	finally:
		os.close(fd)


if __name__ == '__main__':
	sys.exit(main(sys.argv))
