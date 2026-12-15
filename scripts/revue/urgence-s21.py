#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Revue de l'appel d'urgence, côté zmodemd (shell 21, suite 3). Un faux
démon (horloge réglable, minuteries, envois au modem notés) autour de la
VRAIE classe Appels et du VRAI Etat de zmodemd.py : un essai par chemin.
Aucun modem, aucun appel, rien n'est jamais composé pour de vrai.

    python3 -I scripts/revue/urgence-s21.py DOSSIER_ZMODEMD

« OK » : vérifié ; « KO » : un essai de ce banc qui casse ; « DEFAUT » : un
défaut trouvé chez le shell 15 (dans « Revue de l'appel d'urgence » du
fichier « prêt » du shell 21), qui ne fait pas échouer ce banc.

Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
"""
import os
import struct
import sys
import tempfile

ICI = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else
                      os.path.join(os.path.dirname(__file__), '..', '..', 'kernel', 'beyond1lte', 'modem', 'zmodemd'))
sys.path.insert(0, ICI)
import zmodemd as z          # noqa: E402
import zmodem_ipc as ipc     # noqa: E402
import zims_urgence as zurg  # noqa: E402

compte = {'OK': 0, 'KO': 0, 'DEFAUT': 0}


def dit(mot, quoi):
    compte[mot] += 1
    print('%s %s' % (mot, quoi))


def verifie(vrai, quoi):
    dit('OK' if vrai else 'KO', quoi)


def defaut(sain, quoi):
    """Un point de zmodemd : OK s'il est sain, DEFAUT sinon (au shell 15)."""
    dit('OK' if sain else 'DEFAUT', quoi)


class Rien:
    def suit(self, *a):
        pass


class FauxIms:
    """La VoLTE : enregistrée ou non ; compose rend un identifiant."""
    def __init__(self, pret=True, compose_ok=True):
        self._pret, self.compose_ok, self.composes, self.raccroches = pret, compose_ok, [], []
        self.appels = self

    def pret(self):
        return self._pret

    def compose(self, numero):
        self.composes.append(numero)
        return 7 if self.compose_ok else None

    def raccroche(self, ident):
        self.raccroches.append(ident)
        return True


class FauxDemon:
    def __init__(self, tmp):
        self.commandes, self.minuteries, self.envois, self.journaux = {}, {}, [], []
        self.t = 1000.0
        self.etat = z.Etat(os.path.join(tmp, 'status'), lambda *a: None, None, lambda *a: None)
        self.etat.modem, self.etat.sim = 'en ligne', 'ready'
        self.fd_ipc = 3
        self.ims = None
        self.urgences_carte = {}
        self.mm = None
        self.son = self.oreille = Rien()
        self.journal_appels = os.path.join(tmp, 'calls')
        self.journal_sms = os.path.join(tmp, 'sms', 'log')
        self.demarrages = 0

    def horloge(self):
        return self.t

    def journal(self, texte):
        self.journaux.append(texte)

    def arme(self, nom, delai, fonction):
        self.minuteries[nom] = (self.t + delai, fonction)

    def desarme(self, nom):
        self.minuteries.pop(nom, None)

    def envoie(self, commande, sous, typ, donnees, sur_reponse=None):
        self.envois.append((commande, sous, typ, bytes(donnees), sur_reponse))
        return len(self.envois)

    def avance(self, dt):
        """Le temps passe ; les minuteries échues tournent, dans l'ordre."""
        fin = self.t + dt
        while True:
            dues = sorted((t, n) for n, (t, _) in self.minuteries.items() if t <= fin)
            if not dues:
                break
            t, nom = dues[0]
            self.t = max(self.t, t)
            _, f = self.minuteries.pop(nom)
            f()
        self.t = fin

    def demarre_modem(self):
        """Ce que fait demarre_modem avant d'attendre le modem (l.1027-1043)."""
        self.demarrages += 1
        self.etat.raz()
        self.etat.modem = 'demarrage'


def appels_02_01(d, depuis=0):
    """Les 02:01 envoyés : 'urgence' (TYPE_APPEL_URGENCE) ou 'ordinaire'."""
    out = []
    for c, s, typ, donnees, rep in d.envois[depuis:]:
        if (c, s) == (0x02, 0x01):
            t = struct.unpack('<H', donnees[:2])[0]
            out.append(('urgence' if t == ipc.TYPE_APPEL_URGENCE else 'ordinaire', rep))
    return out


def raccroches(d, depuis=0):
    return sum(1 for c, s, *_ in d.envois[depuis:] if (c, s) == tuple(ipc.raccroche()[:2]))


def nouveau(**kw):
    tmp = tempfile.mkdtemp(prefix='urgence-s21-')
    d = FauxDemon(tmp)
    for k, v in kw.items():
        setattr(d, k, v)
    a = z.Appels(d)
    return d, a


# ---- 1. le chemin ordinaire : commande d'urgence du modem --------------------------
for sim in ('ready', 'absent', 'pin', 'puk'):
    d, a = nouveau()
    d.etat.sim = sim
    d.commandes['call'](['112'])
    env = appels_02_01(d)
    verifie(env and env[0][0] == 'urgence' and d.etat.chemin_appel == 'modem-urgence' and d.etat.appel == 'dialing',
            'carte %s : « call 112 » -> commande d urgence du modem (02:01 type urgence), call_path=modem-urgence' % sim)

# le numéro tapé avec des espaces (Téléphone les garde) ; un numéro de la carte
d, a = nouveau()
d.commandes['call'](['1', '1', '2'])
verifie(appels_02_01(d) and appels_02_01(d)[0][0] == 'urgence', '« call 1 1 2 » (mots séparés) : urgence')
d, a = nouveau()
d.urgences_carte = {'999': 0}
d.commandes['call'](['999'])
verifie(appels_02_01(d) and appels_02_01(d)[0][0] == 'urgence', 'numéro de la carte (EF_ECC) 999 : urgence')
d, a = nouveau()
d.commandes['call'](['0612345678'])
verifie(appels_02_01(d) and appels_02_01(d)[0][0] == 'ordinaire', 'un numéro ordinaire reste ordinaire')

# ---- 2. replis : refus du modem -> VoLTE -> modem ordinaire ------------------------------
d, a = nouveau()
d.commandes['call'](['112'])
appels_02_01(d)[0][1](0x8001)          # le modem refuse la commande d'urgence
env = appels_02_01(d)
verifie(len(env) == 2 and env[1][0] == 'ordinaire' and d.etat.chemin_appel == 'modem',
        'sans VoLTE : refus de la commande d urgence -> appel ordinaire par le modem, tout de suite')
env[1][1](0x8001)                       # le dernier chemin refuse aussi
verifie(d.etat.appel == 'idle' and d.etat.resultat == 'drop', 'aucun chemin : fini, call_result=drop (l écran le dit)')
verifie(os.path.exists(d.journal_appels), 'la tentative est au journal des appels')

ims = FauxIms()
d, a = nouveau(ims=ims)
d.commandes['call'](['112'])
appels_02_01(d)[0][1](0x8001)
verifie(ims.composes == ['112'] and d.etat.chemin_appel == 'volte',
        'avec VoLTE : refus de la commande d urgence -> appel VoLTE ordinaire')
n = len(d.envois)
a.appel_volte(7, 'fini', False, '112', 'drop', False, 500)
env = appels_02_01(d, n)
verifie(env and env[0][0] == 'ordinaire' and d.etat.chemin_appel == 'modem',
        'la VoLTE n aboutit pas -> appel ordinaire par le modem')

ims = FauxIms(compose_ok=False)
d, a = nouveau(ims=ims)
d.commandes['call'](['112'])
appels_02_01(d)[0][1](0x8001)
env = appels_02_01(d)
verifie(len(env) == 2 and env[1][0] == 'ordinaire', 'VoLTE enregistrée mais compose impossible -> modem ordinaire')

# ---- 3. replis au délai : 30 s sans signe de vie ------------------------------------------
d, a = nouveau()
d.commandes['call'](['112'])
appels_02_01(d)[0][1](ipc.GEN_OK)       # le modem prend la commande, puis rien
n = len(d.envois)
d.avance(zurg.DELAI_CHEMIN_MODEM - 1)
verifie(not appels_02_01(d, n), 'avant 30 s : pas de bascule')
d.avance(1.5)
env = appels_02_01(d, n)
verifie(raccroches(d, n) == 1 and env and env[0][0] == 'ordinaire',
        '30 s sans signe de vie : la commande d urgence est lâchée (02:03), l appel ordinaire part')
defaut(any('lache' in j or 'libere' in j for j in d.journaux[-3:]) or False,
       'entre le 02:03 et le 02:01 ordinaire, zmodemd n attend pas que le modem ait lâché la commande '
       'd urgence (le 02:01 peut être refusé « occupé », et c est le dernier chemin)')

ims = FauxIms()
d, a = nouveau(ims=ims)
d.commandes['call'](['112'])
appels_02_01(d)[0][1](ipc.GEN_OK)
d.avance(zurg.DELAI_CHEMIN_MODEM + 0.5)
verifie(ims.composes == ['112'] and d.etat.chemin_appel == 'volte', '30 s -> VoLTE')
n = len(d.envois)
d.avance(zurg.DELAI_CHEMIN_MODEM + 0.5)
env = appels_02_01(d, n)
verifie(ims.raccroches == [7] and env and env[0][0] == 'ordinaire',
        'VoLTE muette 30 s : lâchée, appel ordinaire (60 s au pire avant lui)')

# ---- 4. signe de vie : plus de bascule ---------------------------------------------------
d, a = nouveau()
d.commandes['call'](['112'])
appels_02_01(d)[0][1](ipc.GEN_OK)
a.change('ringing', 'banc')
n = len(d.envois)
d.avance(120)
verifie(not appels_02_01(d, n) and raccroches(d, n) == 0, 'ça sonne chez les secours : aucune bascule, rien lâché')

# ---- 5. un appel en cours : il est lâché, l'urgence part --------------------------------
d, a = nouveau()
d.commandes['call'](['0612345678'])
appels_02_01(d)[0][1](ipc.GEN_OK)
a.change('active', 'banc')
n = len(d.envois)
d.commandes['call'](['112'])
env = appels_02_01(d, n)
verifie(raccroches(d, n) >= 1 and env and env[0][0] == 'urgence', 'appel en cours : lâché, puis l urgence part')

# ---- 6. modem pas en ligne : l'urgence attend le modem -----------------------------------
d, a = nouveau()
d.fd_ipc = None
d.etat.modem = 'panne'
d.commandes['call'](['112'])
verifie('reprise' in d.minuteries and 'urgence-attente' in d.minuteries,
        'modem en panne : redémarrage armé tout de suite, abandon à %g s' % z.Reglages.urgence_attente_modem)
verifie(d.etat.appel == 'dialing' and d.etat.chemin_appel == 'modem-urgence',
        'pendant l attente : l état montre l appel d urgence (call=dialing, call_path=modem-urgence)')
d.avance(0.1)                           # la reprise tourne : demarre_modem remet l'état à zéro
verifie(d.demarrages == 1, 'demarre_modem appelé')
defaut(d.etat.appel == 'dialing',
       'PENDANT le redémarrage (demarre_modem, bloquant jusqu à attente_en_ligne) : etat.raz() publie '
       'call=idle alors que l urgence attend ; Téléphone montre « appel terminé » (vu : %s)' % d.etat.appel)
d.fd_ipc = 3
d.etat.modem = 'en ligne'
a.en_ligne()
verifie(d.etat.appel == 'dialing', 'modem en ligne : l attente se remontre')
n = len(d.envois)
d.avance(z.Reglages.urgence_apres_en_ligne + 0.1)
env = appels_02_01(d, n)
verifie(env and env[0][0] == 'urgence', 'au plus %g s après « en ligne » : la commande d urgence part'
        % z.Reglages.urgence_apres_en_ligne)

d, a = nouveau()
d.fd_ipc = None
d.commandes['call'](['112'])
d.minuteries.pop('reprise', None)
d.avance(z.Reglages.urgence_attente_modem + 1)
verifie(d.etat.appel == 'idle' and d.etat.resultat == 'drop', 'modem jamais revenu : abandon dit (call_result=drop)')

# annulée par la personne pendant l'attente
d, a = nouveau()
d.fd_ipc = None
d.commandes['call'](['112'])
d.commandes['hangup']([])
verifie(d.etat.appel == 'idle' and 'urgence-attente' not in d.minuteries, '« hangup » pendant l attente : annulée')

# ---- 7. mode avion ----------------------------------------------------------------------
d, a = nouveau()
defaut('airplane' in d.commandes,
       'mode avion : le shell envoie « airplane on|off » (ztmetro.c, Q_AIRPLANE) mais zmodemd ne sert pas '
       'cette commande et publie toujours airplane=0 : la radio n est jamais coupée. Aujourd hui sans '
       'danger pour l urgence ; le jour où elle sera servie, un numéro d urgence devra rallumer la radio')

print('== %d OK, %d KO, %d DEFAUT (au shell 15)' % (compte['OK'], compte['KO'], compte['DEFAUT']))
sys.exit(1 if compte['KO'] else 0)
