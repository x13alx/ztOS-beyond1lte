#!/usr/bin/env python3
"""Veille légère (s2idle) : geler le tick en WFI, sans pilote cpuidle de plus.

Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic) ; première
forme le 2026-12-12 (branche 06-veille), réécrit le 2026-12-14 (0.6, shell 12,
lot 3 : docs/versions/06-journal-s12.md).

Pourquoi. En s2idle, le noyau n'arrête le tick et ne suspend le temps que
dans un état de repos d'indice > 0 qui porte ->enter_s2idle
(drivers/cpuidle/cpuidle.c, find_deepest_state avec s2idle, puis
enter_s2idle_proper : tick_freeze). Chez nous aucun état ne le porte : sans
zrepos-b1lte il n'y a aucun pilote cpuidle (arbre sans état de repos), avec
lui les cœurs 1 à 7 ont « WFI » et « C2 » et le cœur 0 n'a rien. En veille,
chaque minuterie réveille donc la puce, le temps continue (les chiens de
garde de systemd comptent), et les cœurs iraient en C2 pendant le gel.

Pourquoi pas la voie de B0 (pulpoff/linux-beyond0lte, psci_idle_init_wfi_only
dans cpuidle-psci.c : un pilote WFI à deux états sur chaque cœur), suivie par
la première forme : un cœur n'a qu'un pilote cpuidle. Celui-là, enregistré au
démarrage sur les huit cœurs, ferait refuser zrepos-b1lte (cpuidle_register :
-EBUSY ; son lanceur s'arrête d'ailleurs dès qu'un pilote est là) : le repos
C2, en service depuis la 0.5.1, serait perdu. B0 n'a pas ce cas, il n'a pas
de C2.

Ce que fait ce correctif, dans kernel/sched/idle.c seulement : un interrupteur
du noyau, zt_veille (/sys/module/kernel/parameters/zt_veille, 0 au démarrage :
NÉ COUPÉ), et une fonction zt_veille_s2idle(). Quand la veille s2idle est en
cours ET que l'interrupteur vaut 1, un cœur qui n'a pas d'état ->enter_s2idle
(aucun pilote, ou aucun état qui le porte) fait ce que enter_s2idle_proper
ferait : tick_freeze, WFI (arch_cpu_idle), tick_unfreeze. Quand tous les
cœurs y sont, le temps du noyau est suspendu et plus aucune minuterie ne
réveille la puce. Pas de C2 pendant le gel. Aucun registre, aucun appel au
micrologiciel.

Sans l'interrupteur (0) : pas une instruction de plus n'est exécutée hors
d'une veille s2idle, et pendant une veille le noyau fait exactement ce qu'il
faisait. zveille le met à 1 au départ (témoin /var/lib/ztos/veille.on) et le
remet à 0 en partant.
"""
import sys
from pathlib import Path

p = Path(sys.argv[1]) / 'kernel/sched/idle.c'
s = p.read_text()
MARQUE = 'zt_veille_s2idle'

ANCRE_FONC = '''/**
 * cpuidle_idle_call - the main idle function
'''
FONC = '''#ifdef CONFIG_SUSPEND
/*
 * ztOS beyond1lte (0.6, veille légère) : pendant une veille s2idle, un cœur
 * sans état ->enter_s2idle gèle son tick et attend en WFI, comme
 * enter_s2idle_proper le ferait ; seulement si zt_veille vaut 1
 * (/sys/module/kernel/parameters/zt_veille, 0 au démarrage, posé par
 * zveille). Rend vrai si le tour de repos est fait, interruptions rendues.
 * Voir scripts/patch-cpuidle-s2idle.py.
 */
static bool zt_veille __read_mostly;
core_param(zt_veille, zt_veille, bool, 0644);

static noinline bool __cpuidle zt_veille_s2idle(void)
{
	if (!idle_should_enter_s2idle() || !READ_ONCE(zt_veille))
		return false;

	instrumentation_begin();
	if (!current_clr_polling_and_test()) {
		tick_freeze();
		stop_critical_timings();

		ct_cpuidle_enter();
		arch_cpu_idle();
		ct_cpuidle_exit();

		tick_unfreeze();
		start_critical_timings();
	}
	local_irq_enable();
	instrumentation_end();
	return true;
}
#else /* !CONFIG_SUSPEND */
static inline bool zt_veille_s2idle(void) { return false; }
#endif /* !CONFIG_SUSPEND */

'''

# cœur sans pilote cpuidle (le cœur 0 avec zrepos-b1lte, tous sans lui)
ANCIEN_1 = '''	if (cpuidle_not_available(drv, dev)) {
		idle_call_stop_or_retain_tick(stop_tick);
'''
NOUVEAU_1 = '''	if (cpuidle_not_available(drv, dev)) {
		if (zt_veille_s2idle())	/* ztOS : veille s2idle, tick gelé */
			goto exit_idle;

		idle_call_stop_or_retain_tick(stop_tick);
'''
# cœur avec un pilote dont aucun état ne porte ->enter_s2idle (zrepos-b1lte)
ANCIEN_2 = '''			if (entered_state > 0)
				goto exit_idle;
'''
NOUVEAU_2 = '''			if (entered_state > 0)
				goto exit_idle;
			if (zt_veille_s2idle())	/* ztOS : pas d'état s2idle */
				goto exit_idle;
'''

if MARQUE in s:
    if (NOUVEAU_1 not in s or NOUVEAU_2 not in s
            or s.count('static noinline bool __cpuidle zt_veille_s2idle(void)') != 1):
        sys.exit('patch-cpuidle-s2idle : appliqué à moitié, arbre à refaire')
    sys.exit(0)
if s.count(ANCRE_FONC) != 1 or s.count(ANCIEN_1) != 1 or s.count(ANCIEN_2) != 1:
    sys.exit('patch-cpuidle-s2idle : kernel/sched/idle.c pas comme attendu (7.3.7)')
s = (s.replace(ANCRE_FONC, FONC + ANCRE_FONC)
      .replace(ANCIEN_1, NOUVEAU_1).replace(ANCIEN_2, NOUVEAU_2))
p.write_text(s)
