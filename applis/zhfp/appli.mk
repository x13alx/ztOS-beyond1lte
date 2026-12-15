# SPDX-License-Identifier: GPL-2.0-or-later
# applis/zhfp : la passerelle mains libres (HFP) de ztOS, démon du système
# sans fenêtre ni cœur (shell 16, suite 1 ; docs/versions/06-s16-zhfp.md).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
# Banc : scripts/test-s16-zhfp.sh (faux bluetoothd et faux casque,
# tests/zhfp-banc.c, qui n'est pas un essai de « make check »).
NOM := zhfp
COEUR := non
SOURCES := zhfp/zhfp.c
PAQUETS := libsystemd

# L'unité est installée, jamais liée : né coupé (rien sans /var/lib/ztos/hfp.on).
installer-zhfp::
	install -Dm644 zhfp/zhfp.service $(DESTDIR)/usr/lib/systemd/system/zhfp.service
