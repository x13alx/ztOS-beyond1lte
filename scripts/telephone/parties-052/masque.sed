# masque.sed : ce qui ne sort jamais d'une partie de séance (règle 3).
# Lignes nommant une identité : supprimées en entier.
/[Ii][Mm][Ee][Ii]|[Ii][Mm][Ss][Ii]|[Ii][Cc][Cc][Ii][Dd]|[Mm][Ss][Ii][Ss][Dd][Nn]|[Ss][Ee][Rr][Ii][Aa][Ll]|androidboot\.serialno/d
# suites de 9 chiffres ou plus (IMEI, IMSI, ICCID, numéros)
s/[0-9]{9,}/[masque]/g
# adresses MAC
s/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g
