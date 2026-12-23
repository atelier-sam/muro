#!/usr/bin/env python3
"""Montée de version d'une unité NATIVE du Dashboard (PLAN §1.9, D-V3, décision du 23/11 : « chaque widget/plugin doit être
versionné de toute manière »).

Le REGISTRE (`Sources/MonitorEngine/Versions/RegistreVersionsNatives.swift`) porte, par unité native (horloge, météo,
musique…), sa version SemVer et l'EMPREINTE de ses sources : le SHA-256 de chaque fichier de sa liste `declare`
(un dossier se termine par `/` et se développe), puis le SHA-256 des lignes `chemin<TAB>sha`, triées. La garde
Swift (`GardeVersionsNativesTests`) recalcule tout cela avec SON code : si l'empreinte d'un fichier change sans que
le registre soit remonté, elle échoue et dit quelle unité et quel fichier.

Chaque unité porte aussi sa PORTÉE (`public` : ce que tout Dashboard publié a ; `atelier` : ce qui dépend de
l'installation privée de la personne qui l'utilise). Le script la lit, la refuse si elle manque ou est inconnue, et la réécrit telle quelle : il ne
la décide jamais, c'est un choix écrit à la main dans le registre.

Ce script est le geste délibéré de qui livre (l'agent qui livre compris, décision du 26/11), JAMAIS un automatisme : aucun test,
aucun hook, aucun build ne l'appelle, et `monter` demande confirmation. Sous-commandes :

  verifier [--depuis REV]     lecture seule. Code 1 s'il y a un écart. `--depuis REV` compare aussi à la révision
                              REV du registre : une empreinte qui change sans que la version MONTE est rouge.
  calculer [ID ...]           lecture seule. Imprime le littéral JSON du registre, empreintes recalculées (sans rien
                              écrire) : de quoi relire ou recopier ce que `monter` écrirait.
  amorcer ID [ID ...]         une unité NEUVE (version écrite à la main dans le registre, aucun fichier noté) : inscrit
                              ses empreintes sans toucher à sa version. Refuse une unité qui en a déjà.
  monter ID (--niveau correctif|mineure|majeure | --version X.Y.Z)
                              recalcule l'empreinte de ID, change sa version, réécrit SON bloc du registre.
                              Montrer d'abord (fichiers modifiés, ajoutés, retirés), demander « o », puis écrire.
                              `--oui` saute la question (les épreuves seulement). `--sans-changement` autorise une
                              montée alors qu'aucun fichier déclaré n'a changé (une primitive partagée qui n'est
                              dans aucune liste a bougé : on le dit, on ne le devine pas).

DEUX SORTES DE REGISTRE (P5.3c, 17/12). Le registre du CŒUR ne porte que les unités publiques. Un produit qui lie ses
propres unités (des modules qui ne sont pas au cœur) les déclare dans le registre de son exécutable,
`Sources/<cible>/RegistreVersionsDuProduit.swift`, au même format, inscrit au cœur par `VersionsDuProduit`. Le script les
trouve par ce NOM, sans nommer aucune cible : `verifier` les couvre tous ; `monter` et `amorcer` réécrivent le fichier qui
porte l'unité, et lui seul ; un identifiant présent dans deux registres est refusé.

Options communes : `--registre FICHIER` (répétable : remplace la découverte, les épreuves jouent sur une copie jetable) et
`--racine DOSSIER`. Code de sortie : 0 tout va bien, 1 un écart ou un refus, 2 un mauvais appel.
"""
import glob
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import unicodedata

RACINE_DEFAUT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REGISTRE_DEFAUT = "Sources/MonitorEngine/Versions/RegistreVersionsNatives.swift"
# Le registre d'un produit : à la racine de la cible de son exécutable. Un nom, jamais un chemin : le script public ne sait
# pas quelles cibles privées existent.
REGISTRE_DU_PRODUIT = "RegistreVersionsDuProduit.swift"
ORDRE_CLES = ["id", "nom", "source", "portee", "origine", "d_office", "version", "declare", "empreinte", "fichiers"]
# À qui sert une unité (décision du 23/11) : `public` = ce que tout le monde a ; `atelier` = l'installation privée seulement.
# Jamais une valeur par défaut : le script REFUSE un registre où une unité n'a pas décidé (sinon un `monter` réécrirait
# le littéral sans elle, et la portée disparaîtrait en silence).
PORTEES = ("public", "atelier")
# `d_office` (présente dès l'installation d'un Dashboard publié) est une chose DISTINCTE de la portée : Maison est publique
# sans être d'office. Même règle de refus que le lecteur Swift : jamais deviné, jamais vrai pour une unité de l'atelier.


class Refus(Exception):
    """Un refus dit en une phrase (jamais une trace)."""


# --- SemVer 2.0 strict : le TROISIÈME lecteur (après Swift et Rust), prouvé par les mêmes vecteurs --------------------

class RaisonVersion(Exception):
    def __init__(self, cle):
        super().__init__(cle)
        self.cle = cle


def _chiffres(s):
    return s != "" and all("0" <= c <= "9" for c in s)


def _identifiant(c):
    return ("0" <= c <= "9") or ("a" <= c <= "z") or ("A" <= c <= "Z") or c == "-"


def _nombre(s):
    if len(s) > 1 and s[0] == "0":
        raise RaisonVersion("zero_de_tete")
    if len(s) > 9:
        raise RaisonVersion("nombre_trop_grand")
    return int(s)


def lire_semver(s):
    """(majeure, mineure, correctif, [identifiants de préversion], [construction]) ou RaisonVersion."""
    if s == "":
        raise RaisonVersion("vide")
    if len(s) > 64:
        raise RaisonVersion("trop_longue")
    if any(c.isspace() or unicodedata.category(c) == "Cc" for c in s):
        raise RaisonVersion("espace")
    if s[0] in "vV" and len(s) > 1 and "0" <= s[1] <= "9":
        raise RaisonVersion("prefixe_v")
    construction = None
    if "+" in s:
        s, construction = s.split("+", 1)
    prerelease = None
    if "-" in s:
        s, prerelease = s.split("-", 1)
    parties = s.split(".")
    if len(parties) != 3:
        raise RaisonVersion("trois_nombres")
    nombres = []
    for p in parties:
        if p == "":
            raise RaisonVersion("trois_nombres")
        if not _chiffres(p):
            raise RaisonVersion("nombre_illisible")
        nombres.append(_nombre(p))
    identifiants = []
    if prerelease is not None:
        for p in prerelease.split("."):
            if p == "":
                raise RaisonVersion("prerelease_vide")
            if not all(_identifiant(c) for c in p):
                raise RaisonVersion("caractere_interdit")
            identifiants.append(_nombre(p) if _chiffres(p) else p)
    ids_construction = []
    if construction is not None:
        for p in construction.split("."):
            if p == "":
                raise RaisonVersion("construction_vide")
            if not all(_identifiant(c) for c in p):
                raise RaisonVersion("caractere_interdit")
            ids_construction.append(p)
    return (nombres[0], nombres[1], nombres[2], identifiants, ids_construction)


def _comparer_identifiants(a, b):
    if isinstance(a, int) and isinstance(b, int):
        return (a > b) - (a < b)
    if isinstance(a, int):
        return -1
    if isinstance(b, int):
        return 1
    ba, bb = a.encode("ascii"), b.encode("ascii")
    return (ba > bb) - (ba < bb)


def comparer(a, b):
    """-1, 0 ou 1 : la précédence du §11 (la construction ne compte pas)."""
    va, vb = lire_semver(a), lire_semver(b)
    for x, y in zip(va[:3], vb[:3]):
        if x != y:
            return -1 if x < y else 1
    pa, pb = va[3], vb[3]
    if not pa and not pb:
        return 0
    if not pa:
        return 1
    if not pb:
        return -1
    for x, y in zip(pa, pb):
        c = _comparer_identifiants(x, y)
        if c:
            return c
    return (len(pa) > len(pb)) - (len(pa) < len(pb))


PHRASES = {
    "vide": "la version est vide",
    "trop_longue": "la version dépasse 64 caractères",
    "espace": "la version ne porte ni espace ni retour à la ligne",
    "prefixe_v": "retire le « v » du début",
    "trois_nombres": "il faut trois nombres séparés par des points, comme 1.2.3",
    "nombre_illisible": "majeure, mineure et correctif sont des nombres entiers",
    "zero_de_tete": "un nombre ne commence pas par un zéro (1, pas 01)",
    "nombre_trop_grand": "un nombre de la version a 9 chiffres au plus",
    "prerelease_vide": "la préversion après « - » est vide (1.0.0-beta.1)",
    "construction_vide": "la construction après « + » est vide (1.0.0+b5)",
    "caractere_interdit": "après « - » et « + », seuls les chiffres, les lettres sans accent et le tiret sont permis",
}


def exiger_semver(texte, ou):
    try:
        lire_semver(texte)
    except RaisonVersion as e:
        raise Refus(f"{ou} : « {texte} » n'est pas du SemVer 2.0 : {PHRASES[e.cle]}.")


# --- Le registre : un littéral JSON dans un fichier Swift --------------------------------------------------------------

def lire_registre(chemin):
    """(texte du fichier, indentation du littéral, objet JSON, début et fin du corps dans le texte)."""
    with open(chemin, encoding="utf-8") as f:
        texte = f.read()
    ouverture = re.search(r'#"""[ \t]*\n', texte)
    if not ouverture:
        raise Refus(f"{chemin} : aucun littéral `#\"\"\"` : ce n'est pas le registre.")
    fin = re.search(r'\n([ \t]*)"""#', texte[ouverture.end():])
    if not fin:
        raise Refus(f"{chemin} : le littéral `#\"\"\"` n'est jamais refermé.")
    debut = ouverture.end()
    corps_fin = ouverture.end() + fin.start()
    indent = fin.group(1)
    lignes = texte[debut:corps_fin].split("\n")
    sans = []
    for l in lignes:
        if l.strip() == "":
            sans.append("")
        elif l.startswith(indent):
            sans.append(l[len(indent):])
        else:
            raise Refus(f"{chemin} : une ligne du littéral est moins indentée que sa fermeture.")
    try:
        objet = json.loads("\n".join(sans))
    except json.JSONDecodeError as e:
        raise Refus(f"{chemin} : le JSON du registre est illisible ({e}).")
    return texte, indent, objet, debut, corps_fin


def ecrire_registre(chemin, texte, indent, objet, debut, corps_fin):
    json_texte = json.dumps(objet, ensure_ascii=False, indent=2)
    corps = "\n".join((indent + l) if l else "" for l in json_texte.split("\n"))
    nouveau = texte[:debut] + corps + texte[corps_fin:]
    with open(chemin, "w", encoding="utf-8") as f:
        f.write(nouveau)


def unite_ordonnee(u):
    return {k: u[k] for k in ORDRE_CLES if k in u}


# --- L'empreinte -------------------------------------------------------------------------------------------------------

def developper(racine, declare, ou):
    """Les fichiers d'une liste `declare` : un fichier tel quel, un dossier (`…/`) développé en profondeur. Les noms
    cachés (`.DS_Store`…) ne comptent pas, comme `skipsHiddenFiles` côté Swift."""
    trouves = set()
    for d in declare:
        p = os.path.join(racine, d)
        if d.endswith("/"):
            if not os.path.isdir(p):
                raise Refus(f"{ou} : le dossier déclaré « {d} » n'existe pas.")
            for dossier, sous, noms in os.walk(p):
                sous[:] = [s for s in sous if not s.startswith(".")]
                for n in noms:
                    if not n.startswith("."):
                        trouves.add(os.path.relpath(os.path.join(dossier, n), racine).replace(os.sep, "/"))
        else:
            if not os.path.isfile(p):
                raise Refus(f"{ou} : le fichier déclaré « {d} » n'existe pas.")
            trouves.add(d)
    return sorted(trouves)


def sha_fichier(racine, chemin):
    with open(os.path.join(racine, chemin), "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def empreinte_de(fichiers):
    lignes = "".join(f"{c}\t{fichiers[c]}\n" for c in sorted(fichiers))
    return hashlib.sha256(lignes.encode("utf-8")).hexdigest()


def calculer_unite(racine, u):
    fichiers = {c: sha_fichier(racine, c) for c in developper(racine, u["declare"], f"{u['id']} ({u['nom']})")}
    return fichiers, empreinte_de(fichiers)


def ecarts_d_unite(racine, u):
    """Les écarts entre ce que le registre dit de `u` et ce que le disque contient : (genre, fichier)."""
    ecarts = []
    actuels = {c: sha_fichier(racine, c) for c in developper(racine, u["declare"], f"{u['id']} ({u['nom']})")}
    notes = u.get("fichiers", {})
    for c in sorted(set(actuels) | set(notes)):
        if c not in notes:
            ecarts.append(("ajouté", c))
        elif c not in actuels:
            ecarts.append(("retiré", c))
        elif actuels[c] != notes[c]:
            ecarts.append(("modifié", c))
    if not ecarts and empreinte_de(notes) != u.get("empreinte"):
        ecarts.append(("empreinte du registre incohérente avec ses propres fichiers", "(registre)"))
    return ecarts


# --- Les sous-commandes ------------------------------------------------------------------------------------------------

def chemins(args):
    """La racine et les registres : ceux de `--registre`, sinon celui du cœur puis ceux des produits trouvés par leur nom."""
    racine = os.path.abspath(args.racine)
    if args.registre:
        rels = args.registre
    else:
        produits = glob.glob(os.path.join(racine, "Sources", "*", REGISTRE_DU_PRODUIT))
        rels = [REGISTRE_DEFAUT] + sorted(os.path.relpath(p, racine).replace(os.sep, "/") for p in produits)
    return racine, [r if os.path.isabs(r) else os.path.join(racine, r) for r in rels]


def charger(args):
    """La racine et chaque registre lu (dict : chemin, rel, texte, indent, objet, debut, fin), dans l'ordre de `chemins`.
    Un identifiant présent dans deux registres est refusé : une unité n'a qu'un fichier qui dit sa version."""
    racine, fichiers = chemins(args)
    registres, vus = [], {}
    for chemin in fichiers:
        texte, indent, objet, debut, fin = lire_registre(chemin)
        rel = os.path.relpath(chemin, racine)
        for u in unites(objet, rel):
            if u["id"] in vus:
                raise Refus(f"unité « {u['id']} » : déclarée dans {vus[u['id']]} ET dans {rel} : une unité n'a qu'un registre.")
            vus[u["id"]] = rel
        registres.append({"chemin": chemin, "rel": rel, "texte": texte, "indent": indent, "objet": objet,
                          "debut": debut, "fin": fin})
    return racine, registres


def porteur(registres, id_):
    """Le registre qui porte l'unité `id_`, ou un refus qui liste les unités connues."""
    for r in registres:
        if any(u["id"] == id_ for u in r["objet"]["unites"]):
            return r
    connues = [u["id"] for r in registres for u in r["objet"]["unites"]]
    raise Refus(f"unité inconnue : « {id_} ». Connues : {', '.join(connues)}.")


def reecrire(racine, r):
    r["objet"]["unites"] = [unite_ordonnee(u) for u in r["objet"]["unites"]]
    ecrire_registre(r["chemin"], r["texte"], r["indent"], r["objet"], r["debut"], r["fin"])
    print(f"registre réécrit : {os.path.relpath(r['chemin'], racine)}")


def unites(objet, ou="le registre"):
    liste = objet.get("unites")
    if not isinstance(liste, list) or not liste:
        raise Refus(f"{ou} n'a aucune unité.")
    ids = [u.get("id") for u in liste]
    if len(set(ids)) != len(ids):
        raise Refus(f"{ou} nomme deux fois la même unité.")
    for u in liste:
        exiger_semver(u.get("version", ""), f"unité « {u.get('id')} »")
        if u.get("portee") not in PORTEES:
            raise Refus(f"unité « {u.get('id')} » : la portée {u.get('portee')!r} n'est pas « public » ou « atelier ».")
        # Une unité de l'atelier dit d'où elle vient ; une unité publique n'a pas d'origine (même règle que le lecteur Swift).
        if u["portee"] == "atelier" and not u.get("origine"):
            raise Refus(f"unité « {u.get('id')} » : une unité « atelier » dit d'où elle vient (« origine »).")
        if u["portee"] == "public" and "origine" in u:
            raise Refus(f"unité « {u.get('id')} » : une unité « public » n'a pas d'origine.")
        if not isinstance(u.get("d_office"), bool):
            raise Refus(f"unité « {u.get('id')} » : il manque « d_office » (true ou false).")
        if u["portee"] == "atelier" and u["d_office"]:
            raise Refus(f"unité « {u.get('id')} » : une unité « atelier » n'est jamais d'office.")
    return liste


def cmd_verifier(args):
    racine, registres = charger(args)
    nb = 0
    for r in registres:
        for u in r["objet"]["unites"]:
            for genre, fichier in ecarts_d_unite(racine, u):
                nb += 1
                print(f"ÉCART  {u['id']} ({u['nom']}, {u['version']}) : {fichier} {genre}", file=sys.stderr)
    if args.depuis:
        nb += verifier_depuis(args, racine, registres)
    if nb:
        print(f"{nb} écart(s). Pour une unité qui a vraiment changé : "
              f"python3 Scripts/monter-version.py monter <id> --niveau correctif|mineure|majeure", file=sys.stderr)
        return 1
    print("registre à jour : chaque empreinte est celle des fichiers" + (f", et chaque changement monte la version depuis {args.depuis}" if args.depuis else "") + ".")
    return 0


def verifier_depuis(args, racine, registres):
    # L'ancien état est la RÉUNION des registres de REV, par identifiant : une unité passée du cœur au registre du produit
    # se compare encore à elle-même. Le premier registre (celui du cœur) doit exister à REV ; ceux des produits peuvent être
    # neufs depuis.
    ancien = {}
    for i, reg in enumerate(registres):
        rel = os.path.relpath(reg["chemin"], racine)
        r = subprocess.run(["git", "-C", racine, "show", f"{args.depuis}:{rel}"], capture_output=True, text=True)
        if r.returncode != 0:
            if i == 0:
                raise Refus(f"`git show {args.depuis}:{rel}` a échoué : {r.stderr.strip()}")
            continue
        ancien.update(comparer_registres_texte(r.stdout))
    nb = 0
    for u in (u for reg in registres for u in reg["objet"]["unites"]):
        avant = ancien.get(u["id"])
        if avant is None:
            continue  # une unité neuve : rien à comparer
        if comparer(u["version"], avant["version"]) < 0:
            nb += 1
            print(f"ÉCART  {u['id']} ({u['nom']}) : la version DESCEND, de {avant['version']} à {u['version']}", file=sys.stderr)
        elif u["empreinte"] != avant["empreinte"] and comparer(u["version"], avant["version"]) == 0:
            nb += 1
            print(f"ÉCART  {u['id']} ({u['nom']}) : l'empreinte a changé depuis {args.depuis} mais la version reste {u['version']}", file=sys.stderr)
    return nb


def comparer_registres_texte(texte_swift):
    ouverture = re.search(r'#"""[ \t]*\n', texte_swift)
    fin = re.search(r'\n([ \t]*)"""#', texte_swift[ouverture.end():]) if ouverture else None
    if not ouverture or not fin:
        raise Refus("le registre de la révision n'a pas de littéral lisible.")
    indent = fin.group(1)
    corps = "\n".join(l[len(indent):] if l.startswith(indent) else l for l in texte_swift[ouverture.end():ouverture.end() + fin.start()].split("\n"))
    return {u["id"]: u for u in json.loads(corps)["unites"]}


def cmd_calculer(args):
    racine, registres = charger(args)
    voulues = set(args.ids)
    inconnues = voulues - {u["id"] for r in registres for u in r["objet"]["unites"]}
    if inconnues:
        raise Refus(f"unité(s) inconnue(s) : {', '.join(sorted(inconnues))}.")
    for r in registres:
        sortie = []
        for u in r["objet"]["unites"]:
            v = dict(u)
            if not voulues or u["id"] in voulues:
                v["fichiers"], v["empreinte"] = calculer_unite(racine, u)
            sortie.append(unite_ordonnee(v))
        if len(registres) > 1:
            print(f"// {r['rel']}")
        print(json.dumps({"schema": r["objet"].get("schema", 1), "unites": sortie}, ensure_ascii=False, indent=2))
    return 0


def nouvelle_version(actuelle, niveau, explicite):
    if explicite:
        exiger_semver(explicite, "--version")
        if comparer(explicite, actuelle) <= 0:
            raise Refus(f"--version {explicite} n'est pas strictement plus grande que {actuelle} : une version ne descend ni ne reste.")
        return explicite
    majeure, mineure, correctif, _, _ = lire_semver(actuelle)
    if niveau == "majeure":
        return f"{majeure + 1}.0.0"
    if niveau == "mineure":
        return f"{majeure}.{mineure + 1}.0"
    return f"{majeure}.{mineure}.{correctif + 1}"


def cmd_monter(args):
    racine, registres = charger(args)
    registre = porteur(registres, args.id)
    cible = next(u for u in registre["objet"]["unites"] if u["id"] == args.id)
    if not args.niveau and not args.version:
        raise Refus("dis QUOI monter : --niveau correctif|mineure|majeure, ou --version X.Y.Z.")
    ecarts = ecarts_d_unite(racine, cible)
    if not ecarts and not args.sans_changement:
        raise Refus(f"{cible['id']} ({cible['nom']}) : aucun fichier déclaré n'a changé depuis {cible['version']}. "
                    f"Rien à monter (--sans-changement si une primitive partagée, dans aucune liste, a bougé).")
    nouvelle = nouvelle_version(cible["version"], args.niveau, args.version)
    print(f"{cible['id']} ({cible['nom']}) : {cible['version']} -> {nouvelle}")
    for genre, fichier in ecarts:
        print(f"   {genre:9} {fichier}")
    if not ecarts:
        print("   (aucun fichier déclaré n'a changé : montée sans changement, à ta demande)")
    if not args.oui:
        if not sys.stdin.isatty():
            raise Refus("pas de terminal pour confirmer : relance dans un terminal, ou avec --oui (les épreuves).")
        if input("Écrire cette montée dans le registre ? [o/N] ").strip().lower() not in ("o", "oui"):
            raise Refus("rien écrit.")
    cible["fichiers"], cible["empreinte"] = calculer_unite(racine, cible)
    cible["version"] = nouvelle
    reecrire(racine, registre)
    return 0


def cmd_amorcer(args):
    """Inscrit les empreintes d'une unité NEUVE (aucun fichier noté) à la version déjà écrite dans son registre."""
    racine, registres = charger(args)
    touches = []
    for id_ in args.ids:
        registre = porteur(registres, id_)
        cible = next(u for u in registre["objet"]["unites"] if u["id"] == id_)
        if cible.get("fichiers") or cible.get("empreinte"):
            raise Refus(f"{id_} ({cible['nom']}) a déjà des empreintes : `amorcer` ne sert qu'à une unité neuve. "
                        f"Pour un changement, `monter`.")
        cible["fichiers"], cible["empreinte"] = calculer_unite(racine, cible)
        print(f"{id_} ({cible['nom']}) amorcée à {cible['version']} : {len(cible['fichiers'])} fichier(s) empreint(s).")
        if registre not in touches:
            touches.append(registre)
    # Rien n'est écrit avant que toutes les unités demandées soient amorcées : un refus au milieu n'écrit rien.
    for registre in touches:
        reecrire(racine, registre)
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description="Montée de version d'une unité native (voir l'en-tête du script).")
    p.add_argument("--registre", action="append", default=None,
                   help="un registre à lire (répétable) ; sans : celui du cœur et ceux des produits")
    p.add_argument("--racine", default=RACINE_DEFAUT)
    sous = p.add_subparsers(dest="cmd", required=True)
    v = sous.add_parser("verifier")
    v.add_argument("--depuis", metavar="REV")
    c = sous.add_parser("calculer")
    c.add_argument("ids", nargs="*")
    a = sous.add_parser("amorcer")
    a.add_argument("ids", nargs="+")
    m = sous.add_parser("monter")
    m.add_argument("id")
    m.add_argument("--niveau", choices=["correctif", "mineure", "majeure"])
    m.add_argument("--version")
    m.add_argument("--oui", action="store_true")
    m.add_argument("--sans-changement", action="store_true")
    args = p.parse_args(argv)
    try:
        return {"verifier": cmd_verifier, "calculer": cmd_calculer, "monter": cmd_monter,
                "amorcer": cmd_amorcer}[args.cmd](args)
    except Refus as e:
        print(f"refus : {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
