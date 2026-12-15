# SPDX-License-Identifier: GPL-2.0
# zims : réglages IMS par opérateur. ztOS beyond1lte, 0.6, ligne 5.
#
# Notre table (principe de shannond c17ee97 core/ims/profile.h : les valeurs
# d'un réseau viennent du firmware d'origine de cet opérateur). Valeurs lues
# le 2026-12-12 dans la ROM d'origine du S10, G973FXXSGHWC1 (XEF), image
# system, /system/priv-app/imsservice/imsservice.apk :
#   res/raw/imsprofile.json    sha256 fe10a521ae3e7156…  (profil « default »
#                              puis les écarts de « Free Mobile France IMS »
#                              et « Free Mobile France Emergency »)
#   res/raw/globalsettings.json sha256 f5111986e61d8b14… (bloc « Free_FR »)
#   res/raw/mnomap.json        sha256 eb02f5beb1fb1b52…  (20815 -> Free_FR)
# Détail et relevé : docs/versions/06-telephonie.md, section 2.
#
# La VoLTE ne démarre que pour un réseau de la carte qui a un profil ici
# (comme shannond) : pas d'essai à l'aveugle chez un autre opérateur.


class Profil:
    def __init__(self, **kw):
        # --- valeurs du profil « default » de Samsung (imsprofile.json)
        self.nom = ''
        self.plmns = ()
        self.apn = 'ims'                    # « pdn »
        self.ipv6 = True                    # ipver vide : la liaison IMS en IPv4v6
        self.port_pcscf = 5060              # port
        self.port_local = 5060              # self_port
        self.ipsec = False                  # support_ipsec
        self.integrite = ('hmac-sha-1-96', 'hmac-md5-96')   # auth_algo = both
        self.chiffrement = ('null', 'aes-cbc')              # enc_algo = all
        self.port_client_protege = 5000     # secure_client_port
        self.port_serveur_protege = 6000    # secure_server_port
        self.duree_enregistrement = 600000  # reg_expires (s)
        # User-Agent : le nôtre, décision de x13alx du 2026-12-12 (pas celui de
        # Samsung, « [PRODUCT_MODEL]-[BUILD_VERSION] Samsung IMS 6.0 » dans la
        # ROM) ; forme de RFC 3261 §20.41 : produit/version (commentaire).
        # Si Free le refuse à l'essai, on le voit en séance : aucune bascule
        # automatique vers celui de Samsung.
        self.agent = 'ztOS/[VERSION] ([MODELE])'
        self.abonnement_etat = True         # subscribe_for_reg
        self.reprise_base = 30              # reg_retry_base_time (s)
        # reg_retry_max_time vaut 1 800 s dans la ROM ; décision de x13alx du
        # 2026-12-12 : plafond de 300 s
        self.reprise_max = 300
        self.t1, self.t2, self.t4 = 2.0, 16.0, 17.0          # timer 1, 2, 4 (ms -> s)
        self.timer_b, self.timer_f = 128.0, 128.0
        self.transport = 'udp-preferred'
        self.mss = 1500                     # mss_size
        self.preconditions = False          # use_precondition
        self.session_expires = 1800
        self.min_se = 90
        self.sonnerie = 30                  # ringing_timer
        self.attente_reponse = 32           # ringback_timer
        self.codecs = ('AMRBE-WB', 'AMR-WB', 'AMRBE', 'AMR', 'DTMFWB', 'DTMF')
        self.charges = {'AMR-WB': 116, 'AMR-WB/oa': 107, 'AMR': 118, 'AMR/oa': 96,
                        'DTMFWB': 111, 'DTMF': 110, 'EVS': 112}
        # EVS (profil default, puis Free) : evs_payload 112, evs_bit_rate_*,
        # evs_bandwidth_*, evs_default_bitrate 24.4, evs_dtx_recv 1,
        # evs_channel_aware_receive -1, evs_codec_mode_request 0,
        # evs_mode_switch 0 ; Free : enable_evs_codec true, débits 5.9-24.4
        self.evs = False                    # enable_evs_codec
        self.evs_debits = '9.6-24.4'        # evs_bit_rate_send / _receive
        self.evs_bandes = 'nb-swb'          # evs_bandwidth_send / _receive
        self.evs_debit_defaut = 24.4        # evs_default_bitrate
        self.evs_dtx = True                 # evs_dtx_recv
        self.port_voix = 1234               # audio_port_start
        self.ptime, self.maxptime = 20, 240
        self.debit_as, self.debit_rs, self.debit_rr = 38, 375, 1125   # audio_as, audio_rs, audio_rr
        self.sans_voix, self.sans_controle = 20, 20                   # rtp_timeout, rtcp_timeout
        self.controle_en_appel = False      # enable_rtcp_on_active_call
        self.urgence = False                # emergency_support
        self.sos_urn = False                # sos_urn_required
        self.itinerance = False             # support_roaming
        self.bascule_cs = ()                # globalsettings all_csfb_error_code_list
        self.urgence_domaine = 'PS'         # globalsettings emergency_domain_setting
        self.conference = ''
        for k, v in kw.items():
            if not hasattr(self, k):
                raise AttributeError(k)
            setattr(self, k, v)

    def agent_pour(self, modele, version):
        """En-tête User-Agent : version de ztOS et modèle (pas d'identité)."""
        return self.agent.replace('[VERSION]', version).replace('[MODELE]', modele)


# Free Mobile (20815) : écarts de « Free Mobile France IMS » au profil default
FREE = Profil(
    nom='Free_FR', plmns=('20815',), apn='ims',
    ipsec=True,                              # support_ipsec
    preconditions=True,                      # use_precondition
    sonnerie=120, attente_reponse=120,       # ringing_timer, ringback_timer
    codecs=('EVS', 'AMRBE-WB', 'AMR-WB', 'AMRBE', 'AMR', 'DTMFWB', 'DTMF'),   # audio_codec
    evs=True, evs_debits='5.9-24.4',         # enable_evs_codec, evs_bit_rate_*
    sos_urn=True,                            # sos_urn_required
    itinerance=True,                         # support_roaming
    conference='sip:mmtel@conf-factory.ims.mnc015.mcc208.3gppnetwork.org',
    bascule_cs=(380, 403, 500, 503, 1117),   # globalsettings Free_FR
    urgence_domaine='PS',
)

# « Free Mobile France Emergency » : liaison « emergency », IPsec, urgences
FREE_URGENCE = Profil(
    nom='Free_FR urgence', plmns=('20815',), apn='emergency', ipsec=True, urgence=True,
    preconditions=True, sonnerie=120, attente_reponse=120,
    codecs=('EVS', 'AMRBE-WB', 'AMR-WB', 'AMRBE', 'AMR', 'DTMFWB', 'DTMF'), itinerance=True,
    evs=True, evs_debits='5.9-24.4',
)

PROFILS = (FREE,)


def profil_pour(plmn_carte):
    """Le profil de l'opérateur DE LA CARTE (pas du réseau capté), ou None."""
    for p in PROFILS:
        if plmn_carte in p.plmns:
            return p
    return None
