# Contrôles du correctif 0200 (shell 2, 0.6) : exemples des rendus en français.
# Lu par scripts/test-ztmetro-patches.sh après la série : $Z est l'arbre corrigé.
for f in phone/ztphone.c messages/ztmessages.c contacts/ztcontacts.c; do
	absent "0200 : plus d'exemple sri-lankais dans $f (noms, opérateur, numéros 077, +94, cingalais)" \
		'Amara\|Perera\|Dilan\|Dialog\|Dilani\|Kasun\|Nimal\|Bank1\|Shop1\|0771234567\|+947\|xe0\\xb6' "$Z/$f"
done
check "0200 : Téléphone, contacts et appel d'exemple français (06 39 98, tranche de fiction)" bash -c \
	'grep -qF "\"Léa Moreau\"" "$1" && grep -qF "\"Antoine Girard\"" "$1" && grep -qF "snprintf(number, sizeof(number), \"0639981201\");" "$1"' _ "$Z/phone/ztphone.c"
check "0200 : Messages, expéditeurs inventés et texte français non traduit" bash -c \
	'grep -qF "\"Forfait\", \"Votre forfait est renouvelé" "$1" && grep -qF "\"Banque1\"" "$1" && grep -qF "\"Boutique1\"" "$1" && grep -qF "snprintf(with, sizeof(with), \"0639981201\");" "$1"' _ "$Z/messages/ztmessages.c"
check "0200 : Contacts, deux noms avec « an » pour la page de recherche" bash -c \
	'grep -qF "{ \"Antoine\", \"0639985566\" }, { \"Jeanne Rolland\", \"+33639981234\" }" "$1" && grep -qF "jeanne.rolland@example.com" "$1"' _ "$Z/contacts/ztcontacts.c"
check "0200 : seuls les blocs --render et un commentaire changent (aucune ligne hors de ces blocs)" bash -c \
	'! sed -n "/^--- a\//,\$p" "$1" | grep -E "^[-+][^-+]" | grep -vE "0639|0199|Léa|Antoine|Jeanne|Inès|Hugo|Moreau|Girard|Rolland|Fabre|example|made-up|ARCEP|fiction|French|invented|translated|senders|0200|Amara|Dilan|Dilani|Anil|Kasun|Nimal|Perera|Silva|0771|0712|0112|0765|0114|\+94|M_(IN|SENT|PENDING|FAILED|DRAFT)|draft|deux ici|two of them|Celui-ci|This one|Banque1|Boutique1|Bank1|Shop1|a few invented|keeps for|\"an\"|they stay" | grep -q .' _ "$PATCHES/0200-exemples-francais.patch"
