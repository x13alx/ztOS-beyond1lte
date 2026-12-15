#!/usr/bin/env python3
# revue-s15-zmodemd.py : cas de banc de la revue croisée du shell 14 sur le
# zmodemd du shell 15 (vague 2, lot 3 ; docs/versions/06-s14-pret.md, « Revue
# du shell 15 »). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14, branche 06-s14-son.
#
# Ne modifie aucun fichier du shell 15 : charge son banc
# (scripts/test-zmodemd.py, sans lancer son main) depuis le dossier donné, et
# rejoue trois scénarios. Chaque cas dit « DEFAUT » quand le défaut est
# présent, « corrige » quand il ne l'est plus ; le code de sortie est le
# nombre de défauts présents (0 : tout corrigé).
#   python3 -I scripts/revue-s15-zmodemd.py DOSSIER_DU_DEPOT_DU_SHELL_15
# (dans WSL ; DOSSIER contient scripts/test-zmodemd.py et
# kernel/beyond1lte/modem/zmodemd/)
import importlib.util
import os
import sys

racine = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), '..'))
spec = importlib.util.spec_from_file_location('banc15', os.path.join(racine, 'scripts', 'test-zmodemd.py'))
t = importlib.util.module_from_spec(spec)
sys.argv = [spec.origin]
spec.loader.exec_module(t)          # main() n'est lancé que sous __main__
zd = t.zd
NL = chr(10)
defauts = 0


def dit(present, quoi):
    global defauts
    if present:
        defauts += 1
    print('%s  %s' % ('DEFAUT ' if present else 'corrige', quoi), flush=True)


# --- R1 : un appel d'urgence juste après avoir raccroché n'est pas envoyé
def cas_urgence_apres_raccroche():
    b = t.banc_d_appel()
    t.sonne(b)
    b.modem.sc['appels'] = [(1, t.NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.5, lambda: b.status_lu().get('call') == 'active')
    # le modem garde l'appel quelques secondes dans sa liste après 02:03
    # (cas que zmodemd prévoit : Reglages.abandon_liberation, 10 s)
    b.commande('hangup' + NL)
    b.tourne(0.1)
    avant = len(b.envoyes(0x0201))
    b.commande('call 112' + NL)
    b.tourne(0.3)
    parti = len(b.envoyes(0x0201)) > avant
    dit(not parti, "R1 : 112 composé dans les 10 s qui suivent un raccroché (le modem liste encore l'appel) : "
        "02:01 envoyé : %s, call_result=%r" % ('oui' if parti else 'NON', b.status_lu().get('call_result')))


# --- R2 : modem perdu pendant un appel : la ligne d'historique perdue, l'appel jamais fini
def cas_historique_modem_perdu():
    b = t.banc_d_appel()
    t.sonne(b)
    b.modem.sc['appels'] = [(1, t.NUMERO)]
    b.commande('answer' + NL)
    b.tourne(0.5, lambda: b.status_lu().get('call') == 'active')
    b.tourne(1.1)
    b.d.modem_perdu('essai de la revue')
    b.tourne(0.1)
    lignes = t.lignes_appels(b)
    s = b.status_lu()
    dit(not lignes, 'R2 : modem perdu pendant un appel répondu : %d ligne d historique (attendu 1, « in ») ; '
        'call_result=%r' % (len(lignes), s.get('call_result')))


# --- R3 : une erreur à chaque mise en ligne relance le modem toutes les 5 s, sans fin
def cas_boucle_en_ligne():
    zd.Reglages.reprise = (0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05)
    zd.Reglages.reprise_panne = 30.0
    b = t.Banc()

    class Casse(zd.Service):
        def en_ligne(self):
            raise ValueError('erreur de la revue a chaque mise en ligne')
    b.d.services.append(Casse(b.d))
    b.d.arme('reprise', 0.0, b.d.demarre_modem)      # premier démarrage par la boucle, comme une reprise
    import time
    fin = time.monotonic() + 1.5
    while time.monotonic() < fin:      # la boucle du vrai démon : tour_garde (Demon.tourne)
        b.d.tour_garde(0.005)
        b.modem.pompe()
    n = b.d.mesures.c['demarrages_modem']
    panne = b.status_lu().get('modem') == 'panne'
    dit(n > zd.Reglages.reprises_max + 2 and not panne,
        'R3 : une erreur interne à chaque mise en ligne : %d démarrages du modem en 1,5 s (reprises_max %d), '
        'modem=%s (attendu : la panne atteinte, peu de démarrages)'
        % (n, zd.Reglages.reprises_max, b.status_lu().get('modem')))


for cas in (cas_urgence_apres_raccroche, cas_historique_modem_perdu, cas_boucle_en_ligne):
    try:
        cas()
    except Exception as e:      # noqa: BLE001
        defauts += 1
        print('ERREUR %s : %s: %s' % (cas.__name__, type(e).__name__, e), flush=True)
print('== %d defaut(s) present(s)' % defauts)
sys.exit(defauts)
