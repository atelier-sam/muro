#!/usr/bin/env python3
"""villes.py : la liste de villes que Muro embarque, tirée de GeoNames (CC BY 4.0).

    python3 villes.py <dossier de travail> <dossier de sortie>

Télécharge ce qui manque dans le dossier de travail, puis écrit `villes.bin` et `villes.sha256`. Rejouable : les mêmes
fichiers de GeoNames donnent le même octet près. Aucune dépendance hors de Python 3.

Pourquoi une liste dans l'app : chercher une ville ne doit rien envoyer. Pourquoi ce format : tout tient sous 3 Mo parce que
chaque colonne est rangée à part (les noms ensemble, les latitudes ensemble) avant la compression. Lu par
`Sources/AtelierDashboard/Model/Meteo/VillesEmbarquees.swift`.

Le contenu, une fois décompressé (xz) :
    une ligne JSON : le nombre de villes, les tables (pays, régions, fuseaux, lettres pliées), la longueur de chaque colonne ;
    puis les colonnes, bout à bout, dans l'ordre de `colonnes`.
"""

import hashlib
import io
import json
import lzma
import math
import pathlib
import struct
import sys
import unicodedata
import urllib.request
import zipfile

SOURCE = "https://download.geonames.org/export/dump/"
PLAFOND = 3_000_000
# De la plus complète à la plus courte : la première qui tient sous le plafond est gardée.
LISTES = ["cities500", "cities1000", "cities5000"]
# Un quartier, un lieu détruit, abandonné ou d'autrefois n'est pas une ville qu'on cherche.
ECARTES = {"PPLX", "PPLH", "PPLQ", "PPLW", "PPLCH"}
# Les lettres que la décomposition d'Unicode ne ramène pas à l'alphabet.
LETTRES = {"ß": "ss", "æ": "ae", "œ": "oe", "ø": "o", "đ": "d", "ð": "d", "þ": "th", "ł": "l", "ı": "i", "ħ": "h", "ŋ": "n",
           "ə": "e", "ŧ": "t", "ĸ": "k"}


def telecharger(dossier, nom):
    cible = dossier / nom
    if not cible.exists():
        partiel = cible.with_suffix(".partiel")
        with urllib.request.urlopen(SOURCE + nom, timeout=120) as r, open(partiel, "wb") as f:
            while bloc := r.read(1 << 20):
                f.write(bloc)
        partiel.rename(cible)
    return cible


def lignes(chemin, membre=None):
    if membre is None:
        with open(chemin, encoding="utf-8") as f:
            for l in f:
                yield l.rstrip("\n").split("\t")
    else:
        with zipfile.ZipFile(chemin) as z, z.open(membre) as f:
            for l in io.TextIOWrapper(f, encoding="utf-8"):
                yield l.rstrip("\n").split("\t")


def plier(lettre):
    """Ce que vaut une lettre pour la recherche : sans accent, en minuscule ; tout ce qui n'est pas une lettre est une espace."""
    sortie = ""
    for c in unicodedata.normalize("NFKD", lettre.lower()):
        if unicodedata.combining(c):
            continue
        sortie += LETTRES.get(c, c if c.isalnum() else " ")
    # Une apostrophe tournée ou un signe de prononciation ne coupe pas un mot en deux.
    return "" if sortie.strip() == "" and unicodedata.category(lettre) in ("Lm", "Sk", "Mn") else sortie


def lire_villes(dossier, liste):
    for c in lignes(telecharger(dossier, liste + ".zip"), liste + ".txt"):
        if c[7] in ECARTES or not c[17]:
            continue
        yield {"id": int(c[0]), "nom": c[1].strip(), "lat": round(float(c[4]) * 100), "lon": round(float(c[5]) * 100), "pays": c[8],
               "a1": c[10], "a2": c[11], "commune": c[13], "pop": int(c[14] or 0), "zone": c[17], "code": c[7]}


def autres_noms(dossier, ids, regions):
    """Le nom français et le nom anglais de chaque identifiant : le préféré, sinon le premier donné. Un nom « court » passe après
    le nom entier pour une ville (« Londres » est marqué court : il compte, faute de mieux), et avant lui pour une région
    (« Cantal » plutôt que « Département du Cantal »)."""
    trouves = {"fr": {}, "en": {}}
    for c in lignes(telecharger(dossier, "alternateNamesV2.zip"), "alternateNamesV2.txt"):
        langue = c[2]
        if langue not in trouves or int(c[1]) not in ids:
            continue
        prefere, court, familier, ancien = (c[i] == "1" for i in (4, 5, 6, 7))
        if familier or ancien:
            continue
        cle = (not prefere, court != (int(c[1]) in regions), int(c[0]))
        actuel = trouves[langue].get(int(c[1]))
        if actuel is None or cle < actuel[0]:
            trouves[langue][int(c[1])] = (cle, c[3].strip())
    return {l: {i: n for i, (_, n) in t.items()} for l, t in trouves.items()}


def construire(villes, regions, noms):
    # Rangées par pays, région puis nom : les colonnes de région et de fuseau ne coûtent presque plus rien.
    def region(v):
        # En France, le département distingue mieux deux homonymes que la région.
        if v["pays"] == "FR" and (cle := f"FR.{v['a1']}.{v['a2']}") in regions:
            return cle
        cle = f"{v['pays']}.{v['a1']}"
        return cle if cle in regions else v["pays"]

    for v in villes:
        v["region"] = region(v)
    villes.sort(key=lambda v: (v["pays"], v["region"], v["nom"], v["id"]))
    cles = sorted({v["region"] for v in villes})
    zones = sorted({v["zone"] for v in villes})
    rang_region = {c: i for i, c in enumerate(cles)}
    rang_zone = {z: i for i, z in enumerate(zones)}

    def table(langue):
        return [noms[langue].get(regions[c][1], regions[c][0]) if c in regions else "" for c in cles]

    colonnes = {"noms": "\n".join(v["nom"] for v in villes).encode()}
    for langue in ("fr", "en"):
        # Seulement les noms qui diffèrent du nom d'usage : le rang de la ville, puis son nom.
        autres = [(i, noms[langue][v["id"]]) for i, v in enumerate(villes) if noms[langue].get(v["id"], v["nom"]) != v["nom"]]
        colonnes["rangs_" + langue] = struct.pack(f"<{len(autres)}I", *(i for i, _ in autres))
        colonnes["noms_" + langue] = "\n".join(n for _, n in autres).encode()

    def octets(valeurs):
        # Les octets faibles puis les octets forts : la compression y gagne un cinquième.
        brut = [v & 0xFFFF for v in valeurs]
        return bytes(v & 0xFF for v in brut) + bytes(v >> 8 for v in brut)

    colonnes["regions"] = octets(rang_region[v["region"]] for v in villes)
    colonnes["zones"] = octets(rang_zone[v["zone"]] for v in villes)
    colonnes["lat"] = octets(v["lat"] for v in villes)
    colonnes["lon"] = octets(v["lon"] for v in villes)
    # La population ne sert qu'à ranger les réponses : un palier de 7 % suffit.
    colonnes["pop"] = bytes(min(255, round(math.log(v["pop"] + 1) / math.log(1.07))) for v in villes)

    lettres = sorted({c for nom in ("noms", "noms_fr", "noms_en") for c in colonnes[nom].decode() if ord(c) > 127})
    entete = {
        "version": 1, "villes": len(villes), "fuseaux": zones, "pays": [c.split(".")[0] for c in cles],
        "regions_fr": table("fr"), "regions_en": table("en"), "plis": {c: plier(c) for c in lettres},
        "colonnes": [[nom, len(c)] for nom, c in colonnes.items()],
    }
    brut = json.dumps(entete, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode() + b"\n" + b"".join(colonnes.values())
    filtres = [{"id": lzma.FILTER_LZMA2, "preset": 9 | lzma.PRESET_EXTREME, "dict_size": 1 << 24, "lc": 3, "lp": 0, "pb": 0}]
    return brut, lzma.compress(brut, format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC32, filters=filtres)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    travail, sortie = map(pathlib.Path, sys.argv[1:])
    travail.mkdir(parents=True, exist_ok=True)
    sortie.mkdir(parents=True, exist_ok=True)

    regions = {}
    for fichier in ("admin1CodesASCII.txt", "admin2Codes.txt"):
        for c in lignes(telecharger(travail, fichier)):
            if fichier.startswith("admin1") or c[0].startswith("FR."):
                regions[c[0]] = (c[1], int(c[3]))

    toutes = {liste: list(lire_villes(travail, liste)) for liste in LISTES}
    des_regions = {i for _, i in regions.values()}
    noms = autres_noms(travail, {v["id"] for v in toutes[LISTES[0]]} | des_regions, des_regions)

    for liste in LISTES:
        villes = toutes[liste]
        brut, compresse = construire(villes, regions, noms)
        en_france = [v["commune"] for v in villes if v["pays"] == "FR"]
        # Un hameau et son bourg ont le même code de commune : les compter deux fois flatterait la liste.
        communes = len(set(en_france) - {""})
        print(f"{liste} : {len(villes)} villes dont {len(en_france)} en France ({communes} communes), "
              f"{len(brut)} octets, {len(compresse)} compressés")
        if len(compresse) <= PLAFOND:
            (sortie / "villes.bin").write_bytes(compresse)
            (sortie / "villes.sha256").write_text(hashlib.sha256(compresse).hexdigest() + "  villes.bin\n")
            print(f"gardée : {liste}")
            return
    sys.exit(f"aucune liste ne tient sous {PLAFOND} octets")


if __name__ == "__main__":
    main()
