// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/pin : main() seul. Les tests se lient à tout le dossier sauf
 * à ce fichier.
 *	ztpin				l'écran du code PIN de la carte (lancé par le shell)
 *	ztpin --render FICHIER		la page dans un PNG, sans écran
 * ZT_CELL_STATUS et ZT_CELL_PIN : un état et un tube d'essai (bancs).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <string.h>
#include "pin.h"

int main(int argc, char **argv)
{
	pin_init();
	if (argc == 3 && !strcmp(argv[1], "--render"))
		return zmc_render_png(&pin_appli, PAGE_PIN, 760, argv[2]);
	pin_suivre();
	return zmc_run(&pin_appli, PAGE_PIN);
}
