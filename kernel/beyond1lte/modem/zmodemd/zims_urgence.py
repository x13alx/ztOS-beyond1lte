# SPDX-License-Identifier: GPL-2.0
# zims : appels d'urgence, règle de x13alx du 2026-12-11 (docs/etat-du-projet.md,
# « Règle des appels d'urgence » ; docs/reference/38 §4). ztOS beyond1lte, 0.6,
# ligne 2.5.
#
#   1. Par défaut : la commande d'appel d'urgence du modem (02:01, sous-type
#      6, catégorie) ; le modem choisit lui-même comment joindre les secours.
#   2. Si ce chemin échoue : appel VoLTE ordinaire vers le numéro composé,
#      sans attendre l'utilisateur.
#   3. Pas d'envoi de position par défaut (option, éteinte).
#   4. Ni réseau d'essai privé, ni démarche auprès de Free ou de l'ARCEP.
#
# 0.6, shell 15 (lot 5 ; étude 2.5 §4.3, Q-U2, recommandation prise) : un
# dernier repli, l'appel ordinaire par le modem (02:01, sous-type 0), ce que
# fait la 0.5.3.3. Sans lui, un téléphone non enregistré en IMS ferait moins
# bien que la 0.5.3.3. Il sert aussi quand la VoLTE elle-même n'aboutit pas.
# Chaîne : commande d'urgence du modem -> VoLTE (si enregistré) -> modem.
#
# Relevé dans la ROM d'origine (zims_profil) : Free demande l'adresse de
# service urn:service:sos (sos_urn_required) et met ses urgences en PS
# (emergency_domain_setting). La règle de x13alx ne s'en sert pas pour la
# bascule (appel ordinaire) : c'est noté pour x13alx, pas changé ici.
#
# Rien de ce fichier ne peut être essayé avec un vrai appel (règle de x13alx) :
# seulement au banc, contre un faux modem.

# Numéros reconnus en France (112 et 911 partout : TS 22.101 §10.1.1)
NUMEROS = {'112': 0, '911': 0, '15': 0x02, '17': 0x01, '18': 0x04, '114': 0, '115': 0,
           '119': 0, '191': 0, '196': 0x08, '197': 0}
# Catégories (TS 24.008 §10.5.4.33) : 1 police, 2 SAMU, 4 pompiers, 8 marine


def est_urgence(numero, liste_carte=()):
    """La liste fixe, plus les numéros de la carte (EF_ECC)."""
    n = numero.strip().replace(' ', '')
    return n in NUMEROS or n in liste_carte


def categorie(numero, liste_carte=None):
    """La catégorie donnée par la carte d'abord (EF_ECC), sinon la nôtre."""
    n = numero.strip()
    if liste_carte and liste_carte.get(n):
        return liste_carte[n]
    return NUMEROS.get(n, 0)


# Délai sans signe de vie du chemin du modem avant la bascule. Décision de
# x13alx du 2026-12-12 : la valeur de la norme, pas une valeur à nous.
# 3GPP TS 24.008, table 11.3 (minuteries de l'appel, côté mobile) : T303 =
# 30 s, lancée à l'envoi de la demande de service, arrêtée par CALL
# PROCEEDING (ou RELEASE COMPLETE) ; à l'échéance, l'appel est abandonné.
# C'est exactement « le modem n'a pas pris l'appel ». La ROM n'a pas de
# minuterie pour ce chemin (globalsettings : t_e911_invite_to_18x = 0 par
# défaut, rien pour Free ; c'est une minuterie du chemin IMS).
DELAI_CHEMIN_MODEM = 30.0

# Les chemins, dans l'ordre ; ce sont aussi les valeurs de call_path
MODEM_URGENCE, VOLTE, MODEM = 'modem-urgence', 'volte', 'modem'


class Decision:
    """Suit un appel d'urgence et dit quand passer au chemin suivant.
    Événements : refus du modem, signe de vie (ça sonne en face, ou
    connecté), fin avant tout signe de vie, délai écoulé (sur le premier
    chemin seulement). `chemin` : le chemin en cours (MODEM_URGENCE, VOLTE,
    MODEM), ou None quand il n'en reste plus."""

    def __init__(self, volte_possible):
        self.chemin = MODEM_URGENCE
        self.reste = ([VOLTE] if volte_possible else []) + [MODEM]
        self.vivant = False

    def vit(self):
        """Ça sonne chez les secours, ou c'est connecté : on ne bascule plus."""
        self.vivant = True

    def refus_modem(self):
        return self.echec('refus du modem')

    def fin_sans_connexion(self):
        return self.echec('fin avant toute connexion')

    def delai(self):
        """Le délai vaut pour la commande d'urgence du modem (T303) et,
        décision de x13alx du 2026-12-14 (13 h 30), pour le repli VoLTE : 30 s
        sans « ça sonne » et l'appel ordinaire part (60 s au pire avant lui,
        au lieu de 158 s quand la VoLTE attendait son temporisateur B). Le
        dernier chemin, l'appel ordinaire, n'a pas de délai à nous : c'est
        celui de la 0.5.3.3."""
        if self.chemin == MODEM_URGENCE:
            return self.echec('pas de signe de vie en %g s (T303)' % DELAI_CHEMIN_MODEM)
        if self.chemin == VOLTE:
            return self.echec('la VoLTE ne sonne pas en %g s' % DELAI_CHEMIN_MODEM)
        return None

    def echec(self, pourquoi):
        """-> pourquoi, et `chemin` est le suivant (None s'il n'en reste
        plus) ; None si l'appel vit déjà (aucune bascule)."""
        if self.vivant or self.chemin is None:
            return None
        self.chemin = self.reste.pop(0) if self.reste else None
        return pourquoi

    def volte_impossible(self):
        """La VoLTE n'est plus là au moment de basculer : chemin suivant."""
        if self.chemin == VOLTE:
            self.chemin = self.reste.pop(0) if self.reste else None
