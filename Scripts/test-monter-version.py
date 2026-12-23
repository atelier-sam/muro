#!/usr/bin/env python3
"""Épreuve de `monter-version.py` : python3 Scripts/test-monter-version.py

Le script est le geste que la garde Swift (`GardeVersionsNativesTests`) exige quand une empreinte change : s'il
calculait mal, la garde et lui ne diraient plus la même chose. Chaque épreuve joue sur une racine JETABLE (jamais le
dépôt) et regarde ce que le script DIT et ce qu'il ÉCRIT :

  - ses vecteurs SemVer sont ceux de `plugin-sdk/vecteurs/semver.json`, les mêmes que Swift et Rust (troisième lecteur) ;
  - `verifier` dit quelle unité et quel fichier (modifié, ajouté, retiré), ne dit rien d'un fichier non déclaré, ignore
    les noms cachés ;
  - `monter` ne passe pas sans changement (sauf `--sans-changement`), refuse une version qui ne monte pas ou qui n'est
    pas du SemVer, refuse sans confirmation, et n'écrit RIEN quand il refuse ;
  - `verifier --depuis REV` rougit quand l'empreinte change sans que la version monte, ou quand elle descend.

Aucune épreuve ne touche au registre du dépôt, au réseau ni à un processus.
"""
import contextlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True   # l'épreuve ne laisse pas de `__pycache__` dans le dépôt
ICI = os.path.dirname(os.path.abspath(__file__))
DEPOT = os.path.dirname(ICI)
spec = importlib.util.spec_from_file_location("monter_version", os.path.join(ICI, "monter-version.py"))
mv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mv)

REGISTRE = "reg/Registre.swift"


def ecrire(chemin, texte):
    os.makedirs(os.path.dirname(chemin), exist_ok=True)
    with open(chemin, "w", encoding="utf-8") as f:
        f.write(texte)


def lire(chemin):
    with open(chemin, encoding="utf-8") as f:
        return f.read()


def lancer(racine, *args):
    """(code, sortie, erreur) d'un appel du script, sans terminal."""
    sortie, erreur = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(sortie), contextlib.redirect_stderr(erreur):
        code = mv.main(["--racine", racine, "--registre", REGISTRE, *args])
    return code, sortie.getvalue(), erreur.getvalue()


class Racine(unittest.TestCase):
    """Une racine jetable : deux unités, l'une sur un fichier et un dossier, l'autre sur un fichier."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.r = self.tmp.name
        ecrire(f"{self.r}/a.txt", "alpha\n")
        ecrire(f"{self.r}/dir/b.txt", "bravo\n")
        ecrire(f"{self.r}/dir/sous/c.txt", "charlie\n")
        ecrire(f"{self.r}/seul.txt", "seul\n")
        ecrire(f"{self.r}/hors.txt", "pas déclaré\n")
        unites = [
            {"id": "u1", "nom": "Première", "source": "natif", "portee": "public", "d_office": True,
             "version": "1.2.3", "declare": ["a.txt", "dir/"]},
            {"id": "u2", "nom": "Seconde", "source": "natif", "portee": "atelier", "origine": "Square",
             "d_office": False, "version": "0.1.0", "declare": ["seul.txt"]},
        ]
        for u in unites:
            u["fichiers"], u["empreinte"] = mv.calculer_unite(self.r, u)
        corps = json.dumps({"schema": 1, "unites": [mv.unite_ordonnee(u) for u in unites]}, ensure_ascii=False, indent=2)
        corps = "\n".join(("    " + l) if l else "" for l in corps.split("\n"))
        ecrire(f"{self.r}/{REGISTRE}",
               'enum Registre {\n    static let json = #"""\n' + corps + '\n    """#\n}\n')

    def tearDown(self):
        self.tmp.cleanup()

    def registre(self):
        _, _, objet, _, _ = mv.lire_registre(f"{self.r}/{REGISTRE}")
        return {u["id"]: u for u in objet["unites"]}

    def octets_registre(self):
        return lire(f"{self.r}/{REGISTRE}")


class Vecteurs(unittest.TestCase):
    """Le troisième lecteur SemVer joue les vecteurs communs : la même vérité que Swift et Rust."""

    @classmethod
    def setUpClass(cls):
        with open(os.path.join(DEPOT, "plugin-sdk/vecteurs/semver.json"), encoding="utf-8") as f:
            cls.v = json.load(f)

    def test_les_valides(self):
        for c in self.v["valides"]:
            lu = mv.lire_semver(c["entree"])
            self.assertEqual(list(lu[:3]), c["noyau"], c["nom"])
            self.assertEqual([str(x) for x in lu[3]], [str(x) for x in c["prerelease"]], c["nom"])
            self.assertEqual(lu[4], c["construction"], c["nom"])

    def test_les_invalides_dans_l_ordre_des_raisons(self):
        for c in self.v["invalides"]:
            with self.assertRaises(mv.RaisonVersion, msg=c["nom"]) as ctx:
                mv.lire_semver(c["entree"])
            self.assertEqual(ctx.exception.cle, c["raison"], c["nom"])

    def test_la_precedence_est_strictement_croissante(self):
        chaine = self.v["precedence"]
        for a, b in zip(chaine, chaine[1:]):
            self.assertEqual(mv.comparer(a, b), -1, f"{a} < {b}")
            self.assertEqual(mv.comparer(b, a), 1, f"{b} > {a}")

    def test_la_construction_ne_compte_pas(self):
        for a, b in self.v["egales"]:
            self.assertEqual(mv.comparer(a, b), 0, f"{a} = {b}")

    def test_chaque_raison_a_sa_phrase(self):
        for c in self.v["invalides"]:
            self.assertIn(c["raison"], mv.PHRASES)


class Verifier(Racine):
    def test_un_registre_a_jour_est_vert(self):
        code, sortie, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 0, erreur)
        self.assertIn("à jour", sortie)

    def test_un_fichier_modifie_nomme_l_unite_et_le_fichier(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u1", erreur)
        self.assertIn("a.txt modifié", erreur)
        self.assertNotIn("u2", erreur)

    def test_un_fichier_dans_un_dossier_declare_modifie(self):
        ecrire(f"{self.r}/dir/sous/c.txt", "charlie changé\n")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("dir/sous/c.txt modifié", erreur)

    def test_un_fichier_ajoute_dans_un_dossier_declare(self):
        ecrire(f"{self.r}/dir/neuf.txt", "neuf\n")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("dir/neuf.txt ajouté", erreur)

    def test_un_fichier_retire(self):
        os.remove(f"{self.r}/dir/b.txt")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("dir/b.txt retiré", erreur)

    def test_un_fichier_declare_qui_n_existe_plus_est_une_phrase_pas_une_trace(self):
        os.remove(f"{self.r}/seul.txt")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("seul.txt", erreur)
        self.assertIn("n'existe pas", erreur)
        self.assertNotIn("Traceback", erreur)

    def test_un_fichier_hors_liste_ne_change_rien(self):
        ecrire(f"{self.r}/hors.txt", "changé mais non déclaré\n")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 0, erreur)

    def test_un_nom_cache_ne_compte_pas(self):
        ecrire(f"{self.r}/dir/.DS_Store", "bruit\n")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 0, erreur)

    def test_une_empreinte_retouchee_a_la_main_est_incoherente(self):
        reg = self.octets_registre()
        ancienne = self.registre()["u1"]["empreinte"]
        ecrire(f"{self.r}/{REGISTRE}", reg.replace(ancienne, "0" * 64))
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("incohérente", erreur)

    def test_une_version_qui_n_est_pas_du_semver_est_refusee(self):
        reg = self.octets_registre().replace('"version": "1.2.3"', '"version": "v1"')
        ecrire(f"{self.r}/{REGISTRE}", reg)
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("« v1 » n'est pas du SemVer 2.0", erreur)
        self.assertIn("u1", erreur)


class Portee(Racine):
    """La portée (public / atelier) et l'origine : lues, refusées si elles manquent, réécrites telles quelles."""

    def retoucher(self, ancien, nouveau):
        reg = self.octets_registre()
        self.assertIn(ancien, reg, "l'essai doit vraiment retoucher le registre")
        ecrire(f"{self.r}/{REGISTRE}", reg.replace(ancien, nouveau))

    def test_une_portee_absente_est_refusee_et_nomme_l_unite(self):
        self.retoucher('"portee": "public",\n', "")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u1", erreur)
        self.assertIn("portée", erreur)

    def test_une_portee_inconnue_est_refusee(self):
        self.retoucher('"portee": "public"', '"portee": "tous"')
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("'tous'", erreur)

    def test_une_unite_de_l_atelier_sans_origine_est_refusee(self):
        self.retoucher('"origine": "Square",\n', "")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u2", erreur)
        self.assertIn("d'où elle vient", erreur)

    def test_une_unite_publique_avec_une_origine_est_refusee(self):
        self.retoucher('"portee": "public",\n', '"portee": "public",\n      "origine": "Square",\n')
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("n'a pas d'origine", erreur)

    def test_monter_reecrit_la_portee_et_l_origine_telles_quelles(self):
        ecrire(f"{self.r}/seul.txt", "seul changé\n")
        avant = self.registre()
        code, _, erreur = lancer(self.r, "monter", "u2", "--niveau", "mineure", "--oui")
        self.assertEqual(code, 0, erreur)
        apres = self.registre()
        self.assertEqual(apres["u2"]["portee"], "atelier")
        self.assertEqual(apres["u2"]["origine"], "Square")
        self.assertEqual(apres["u2"]["version"], "0.2.0")
        self.assertEqual(apres["u1"], avant["u1"], "l'autre unité garde sa portée et n'est pas touchée")

    def test_amorcer_garde_la_portee_et_l_origine(self):
        texte, indent, objet, debut, fin = mv.lire_registre(f"{self.r}/{REGISTRE}")
        ecrire(f"{self.r}/neuf.txt", "neuf\n")
        objet["unites"].append({"id": "u3", "nom": "Neuve", "source": "natif", "portee": "atelier",
                                "origine": "Home Assistant", "d_office": False, "version": "1.0.0",
                                "declare": ["neuf.txt"]})
        mv.ecrire_registre(f"{self.r}/{REGISTRE}", texte, indent, objet, debut, fin)
        code, _, erreur = lancer(self.r, "amorcer", "u3")
        self.assertEqual(code, 0, erreur)
        u3 = self.registre()["u3"]
        self.assertEqual((u3["portee"], u3["origine"], u3["d_office"]), ("atelier", "Home Assistant", False))
        self.assertEqual(lancer(self.r, "verifier")[0], 0)

    def test_d_office_absent_est_refuse_et_nomme_l_unite(self):
        self.retoucher('"d_office": true,\n', "")
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u1", erreur)
        self.assertIn("d_office", erreur)

    def test_d_office_qui_n_est_pas_un_booleen_est_refuse(self):
        self.retoucher('"d_office": true', '"d_office": "oui"')
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("d_office", erreur)

    def test_une_unite_de_l_atelier_n_est_jamais_d_office(self):
        self.retoucher('"d_office": false', '"d_office": true')
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u2", erreur)
        self.assertIn("jamais d'office", erreur)

    def test_une_unite_publique_peut_ne_pas_etre_d_office_et_monter_la_garde(self):
        # Maison : publique, pas d'office. Le script la lit, la monte et la réécrit sans toucher à ce champ.
        self.retoucher('"d_office": true', '"d_office": false')
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        code, _, erreur = lancer(self.r, "monter", "u1", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 0, erreur)
        apres = self.registre()["u1"]
        self.assertEqual((apres["portee"], apres["d_office"], apres["version"]), ("public", False, "1.2.4"))


class Monter(Racine):
    def test_monter_sans_changement_est_refuse_et_n_ecrit_rien(self):
        avant = self.octets_registre()
        code, _, erreur = lancer(self.r, "monter", "u1", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 1)
        self.assertIn("aucun fichier déclaré n'a changé", erreur)
        self.assertEqual(self.octets_registre(), avant)

    def test_monter_apres_un_changement_ecrit_version_et_empreinte(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        voisine = self.registre()["u2"]
        code, sortie, erreur = lancer(self.r, "monter", "u1", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 0, erreur)
        self.assertIn("1.2.3 -> 1.2.4", sortie)
        self.assertIn("a.txt", sortie)
        u1 = self.registre()["u1"]
        self.assertEqual(u1["version"], "1.2.4")
        self.assertEqual(u1["fichiers"]["a.txt"], mv.sha_fichier(self.r, "a.txt"))
        self.assertEqual(self.registre()["u2"], voisine, "l'autre unité n'est pas touchée")
        self.assertEqual(lancer(self.r, "verifier")[0], 0)

    def test_les_trois_niveaux(self):
        initial = self.octets_registre()
        for niveau, attendu in (("correctif", "1.2.4"), ("mineure", "1.3.0"), ("majeure", "2.0.0")):
            with self.subTest(niveau=niveau):
                ecrire(f"{self.r}/{REGISTRE}", initial)               # chaque niveau repart du registre d'origine
                ecrire(f"{self.r}/a.txt", f"alpha {niveau}\n")        # et d'un fichier changé
                code, _, erreur = lancer(self.r, "monter", "u1", "--niveau", niveau, "--oui")
                self.assertEqual(code, 0, erreur)
                self.assertEqual(self.registre()["u1"]["version"], attendu)

    def test_sans_changement_mais_a_la_demande(self):
        code, sortie, erreur = lancer(self.r, "monter", "u2", "--niveau", "mineure", "--oui", "--sans-changement")
        self.assertEqual(code, 0, erreur)
        self.assertIn("0.1.0 -> 0.2.0", sortie)
        self.assertEqual(self.registre()["u2"]["version"], "0.2.0")

    def test_une_version_qui_ne_monte_pas_est_refusee(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        avant = self.octets_registre()
        for v in ("1.2.3", "1.2.2", "0.9.9", "1.2.3+autre"):
            with self.subTest(version=v):
                code, _, erreur = lancer(self.r, "monter", "u1", "--version", v, "--oui")
                self.assertEqual(code, 1)
                self.assertIn("strictement plus grande", erreur)
                self.assertEqual(self.octets_registre(), avant)

    def test_une_version_explicite_qui_monte(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        code, _, erreur = lancer(self.r, "monter", "u1", "--version", "2.0.0-rc.1", "--oui")
        self.assertEqual(code, 0, erreur)
        self.assertEqual(self.registre()["u1"]["version"], "2.0.0-rc.1")

    def test_une_version_qui_n_est_pas_du_semver_est_refusee_avec_sa_raison(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        avant = self.octets_registre()
        for v, raison in (("v2.0.0", "retire le « v »"), ("2.0", "trois nombres"), ("beta", "trois nombres"),
                          ("02.0.0", "zéro")):
            with self.subTest(version=v):
                code, _, erreur = lancer(self.r, "monter", "u1", "--version", v, "--oui")
                self.assertEqual(code, 1)
                self.assertIn(f"« {v} » n'est pas du SemVer 2.0", erreur)
                self.assertIn(raison, erreur)
                self.assertEqual(self.octets_registre(), avant)

    def test_sans_confirmation_rien_n_est_ecrit(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        avant = self.octets_registre()
        code, _, erreur = lancer(self.r, "monter", "u1", "--niveau", "correctif")   # ni --oui, ni terminal
        self.assertEqual(code, 1)
        self.assertIn("terminal", erreur)
        self.assertEqual(self.octets_registre(), avant)

    def test_une_unite_inconnue_et_un_appel_sans_niveau(self):
        code, _, erreur = lancer(self.r, "monter", "zzz", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 1)
        self.assertIn("unité inconnue", erreur)
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        code, _, erreur = lancer(self.r, "monter", "u1", "--oui")
        self.assertEqual(code, 1)
        self.assertIn("--niveau", erreur)


class Amorcer(Racine):
    def neuve(self):
        texte, indent, objet, debut, fin = mv.lire_registre(f"{self.r}/{REGISTRE}")
        ecrire(f"{self.r}/neuf.txt", "neuf\n")
        objet["unites"].append({"id": "u3", "nom": "Neuve", "source": "natif", "portee": "public", "d_office": True,
                                "version": "1.0.0", "declare": ["neuf.txt"], "fichiers": {}, "empreinte": ""})
        mv.ecrire_registre(f"{self.r}/{REGISTRE}", texte, indent, objet, debut, fin)

    def test_une_unite_neuve_rougit_puis_s_amorce_sans_toucher_a_sa_version(self):
        self.neuve()
        code, _, erreur = lancer(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u3", erreur)
        self.assertIn("neuf.txt ajouté", erreur)
        code, sortie, erreur = lancer(self.r, "amorcer", "u3")
        self.assertEqual(code, 0, erreur)
        self.assertIn("amorcée à 1.0.0", sortie)
        self.assertEqual(self.registre()["u3"]["version"], "1.0.0")
        self.assertEqual(lancer(self.r, "verifier")[0], 0)

    def test_amorcer_refuse_une_unite_qui_a_deja_des_empreintes(self):
        avant = self.octets_registre()
        code, _, erreur = lancer(self.r, "amorcer", "u1")
        self.assertEqual(code, 1)
        self.assertIn("déjà des empreintes", erreur)
        self.assertEqual(self.octets_registre(), avant)


class Calculer(Racine):
    def test_calculer_n_ecrit_rien_et_redit_l_empreinte_du_disque(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        avant = self.octets_registre()
        code, sortie, erreur = lancer(self.r, "calculer", "u1")
        self.assertEqual(code, 0, erreur)
        u1 = next(u for u in json.loads(sortie)["unites"] if u["id"] == "u1")
        self.assertEqual(u1["fichiers"]["a.txt"], mv.sha_fichier(self.r, "a.txt"))
        self.assertEqual(self.octets_registre(), avant)


class Depuis(Racine):
    """`verifier --depuis REV` : la version doit MONTER quand l'empreinte change, et ne jamais descendre."""

    def git(self, *a):
        subprocess.run(["git", "-C", self.r, *a], check=True, capture_output=True,
                       env={**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null",
                            "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t",
                            "GIT_COMMITTER_EMAIL": "t@t"})

    def setUp(self):
        super().setUp()
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "base")

    def test_empreinte_changee_version_inchangee_est_rouge(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        # le geste est fait à moitié : l'empreinte est recalculée, la version reste (édition à la main du registre)
        u1 = self.registre()["u1"]
        u1["fichiers"], u1["empreinte"] = mv.calculer_unite(self.r, u1)
        texte, indent, objet, debut, fin = mv.lire_registre(f"{self.r}/{REGISTRE}")
        objet["unites"][0] = mv.unite_ordonnee(u1)
        mv.ecrire_registre(f"{self.r}/{REGISTRE}", texte, indent, objet, debut, fin)
        self.assertEqual(lancer(self.r, "verifier")[0], 0)   # à jour sur disque...
        code, _, erreur = lancer(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 1)                              # ... mais la version n'a pas monté
        self.assertIn("u1", erreur)
        self.assertIn("la version reste 1.2.3", erreur)

    def test_empreinte_changee_version_montee_est_verte(self):
        ecrire(f"{self.r}/a.txt", "alpha changé\n")
        self.assertEqual(lancer(self.r, "monter", "u1", "--niveau", "correctif", "--oui")[0], 0)
        code, sortie, erreur = lancer(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 0, erreur)
        self.assertIn("depuis HEAD", sortie)

    def test_une_version_qui_descend_est_rouge(self):
        texte, indent, objet, debut, fin = mv.lire_registre(f"{self.r}/{REGISTRE}")
        objet["unites"][0]["version"] = "1.0.0"
        mv.ecrire_registre(f"{self.r}/{REGISTRE}", texte, indent, objet, debut, fin)
        code, _, erreur = lancer(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 1)
        self.assertIn("DESCEND, de 1.2.3 à 1.0.0", erreur)

    def test_une_unite_neuve_n_a_rien_a_comparer(self):
        texte, indent, objet, debut, fin = mv.lire_registre(f"{self.r}/{REGISTRE}")
        ecrire(f"{self.r}/neuf.txt", "neuf\n")
        neuve = {"id": "u3", "nom": "Neuve", "source": "natif", "portee": "public", "d_office": True,
                 "version": "0.1.0", "declare": ["neuf.txt"]}
        neuve["fichiers"], neuve["empreinte"] = mv.calculer_unite(self.r, neuve)
        objet["unites"].append(mv.unite_ordonnee(neuve))
        mv.ecrire_registre(f"{self.r}/{REGISTRE}", texte, indent, objet, debut, fin)
        code, _, erreur = lancer(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 0, erreur)

    def test_une_revision_inconnue_est_une_phrase(self):
        code, _, erreur = lancer(self.r, "verifier", "--depuis", "nexistepas")
        self.assertEqual(code, 1)
        self.assertIn("git show", erreur)
        self.assertNotIn("Traceback", erreur)


PRODUIT = "Sources/App/" + mv.REGISTRE_DU_PRODUIT


def lancer_sans_registre(racine, *args):
    """Comme `lancer`, mais sans `--registre` : le script trouve lui-même le registre du cœur et ceux des produits."""
    sortie, erreur = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(sortie), contextlib.redirect_stderr(erreur):
        code = mv.main(["--racine", racine, *args])
    return code, sortie.getvalue(), erreur.getvalue()


class DeuxRegistres(Depuis):
    """P5.3c : le registre du cœur (unités publiques) et celui d'un produit (`Sources/*/RegistreVersionsDuProduit.swift`).
    La base git a les DEUX unités au cœur (l'état d'avant la coupe) ; chaque épreuve coupe d'abord."""

    def ecrire_swift(self, chemin, unites):
        corps = json.dumps({"schema": 1, "unites": [mv.unite_ordonnee(u) for u in unites]}, ensure_ascii=False, indent=2)
        corps = "\n".join(("    " + l) if l else "" for l in corps.split("\n"))
        ecrire(f"{self.r}/{chemin}", 'enum R {\n    static let litteral = #"""\n' + corps + '\n    """#\n}\n')

    def setUp(self):
        super().setUp()
        unites = list(self.registre().values())
        self.u1, self.u2 = unites[0], unites[1]
        # La base : le registre unique d'avant la coupe, au chemin du cœur.
        self.ecrire_swift(mv.REGISTRE_DEFAUT, [self.u1, self.u2])
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "registre unique")

    def couper(self):
        self.ecrire_swift(mv.REGISTRE_DEFAUT, [self.u1])
        self.ecrire_swift(PRODUIT, [self.u2])

    def octets(self, chemin):
        return lire(f"{self.r}/{chemin}")

    def test_la_coupe_sans_changement_est_verte_depuis_le_registre_unique(self):
        self.couper()
        code, sortie, erreur = lancer_sans_registre(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 0, erreur)
        self.assertIn("depuis HEAD", sortie)

    def test_chaque_montee_reecrit_le_fichier_qui_porte_l_unite_et_lui_seul(self):
        self.couper()
        ecrire(f"{self.r}/seul.txt", "seul changé\n")          # u2, l'unité du produit
        coeur = self.octets(mv.REGISTRE_DEFAUT)
        code, sortie, erreur = lancer_sans_registre(self.r, "monter", "u2", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 0, erreur)
        self.assertIn(f"registre réécrit : {PRODUIT}", sortie)
        self.assertEqual(self.octets(mv.REGISTRE_DEFAUT), coeur, "le registre du cœur n'est pas touché")
        ecrire(f"{self.r}/a.txt", "alpha changé\n")           # u1, l'unité du cœur
        produit = self.octets(PRODUIT)
        code, sortie, erreur = lancer_sans_registre(self.r, "monter", "u1", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 0, erreur)
        self.assertIn(f"registre réécrit : {mv.REGISTRE_DEFAUT}", sortie)
        self.assertEqual(self.octets(PRODUIT), produit, "le registre du produit n'est pas touché")
        code, _, erreur = lancer_sans_registre(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 0, erreur)

    def test_verifier_couvre_le_registre_du_produit(self):
        self.couper()
        ecrire(f"{self.r}/seul.txt", "seul changé\n")
        code, _, erreur = lancer_sans_registre(self.r, "verifier")
        self.assertEqual(code, 1)
        self.assertIn("u2", erreur)
        self.assertIn("seul.txt modifié", erreur)

    def test_une_unite_deplacee_qui_change_sans_monter_est_rouge(self):
        self.couper()
        ecrire(f"{self.r}/seul.txt", "seul changé\n")
        self.u2["fichiers"], self.u2["empreinte"] = mv.calculer_unite(self.r, self.u2)
        self.ecrire_swift(PRODUIT, [self.u2])                  # empreinte à jour, version restée : à moitié fait
        code, _, erreur = lancer_sans_registre(self.r, "verifier", "--depuis", "HEAD")
        self.assertEqual(code, 1)
        self.assertIn("la version reste 0.1.0", erreur)

    def test_une_unite_dans_les_deux_registres_est_refusee_et_rien_n_est_ecrit(self):
        self.ecrire_swift(PRODUIT, [self.u2])                  # u2 encore au cœur ET déjà au produit
        avant = (self.octets(mv.REGISTRE_DEFAUT), self.octets(PRODUIT))
        ecrire(f"{self.r}/seul.txt", "seul changé\n")
        code, _, erreur = lancer_sans_registre(self.r, "monter", "u2", "--niveau", "correctif", "--oui")
        self.assertEqual(code, 1)
        self.assertIn("n'a qu'un registre", erreur)
        self.assertEqual((self.octets(mv.REGISTRE_DEFAUT), self.octets(PRODUIT)), avant)


if __name__ == "__main__":
    unittest.main(verbosity=2)
