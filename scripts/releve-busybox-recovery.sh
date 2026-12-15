#!/bin/bash
# releve-busybox-recovery.sh : les applets et les options utiles de la busybox
# arm64 de l'initramfs de la recovery (celle que build-boot-b1lte.sh met dans
# /bin/busybox), lue dans WSL par qemu-aarch64. Lecture seule. Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   bash scripts/releve-busybox-recovery.sh [BUSYBOX]
set -u
B=${1:-$HOME/src/b1-build-recovery/busybox-arm64}
[ -x "$B" ] || { echo "busybox absente : $B" >&2; exit 2; }
echo "busybox : $B ($(sha256sum < "$B" | cut -c1-16)…)"
echo "applets : $("$B" --list | tr '\n' ' ')"
for a in telnetd pidof killall setsid start-stop-daemon; do
	echo "--- $a"
	"$B" "$a" --help 2>&1 | head -n 14
done
