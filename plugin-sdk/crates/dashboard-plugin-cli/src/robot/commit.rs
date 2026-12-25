//! Les fichiers récupérés sont ceux du commit, octet pour octet.
//!
//! git peut écrire autre chose que ce qu'un commit contient : un `.gitattributes` avec `working-tree-encoding`, `filter`, `ident`
//! ou `eol` suffit. GitHub montre alors un code et la machine en construit un autre (prouvé le 24/12 : un guillemet courbe devenait
//! un vrai guillemet, donc une fin de chaîne). Le robot l'empêche avant (`.git/info/attributes`, qui l'emporte) et le vérifie ici.
//!
//! C'est git qui calcule les empreintes, cette commande les compare :
//! - `arbre` : `git ls-tree -r -z <commit>`, ce que le commit contient ;
//! - `empreintes` : `git hash-object --no-filters --stdin-paths`, une par fichier de l'arbre, dans son ordre, liens exclus.

use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt as _;
use std::path::{Path, PathBuf};

use super::{CodeRefus, Refus, Verdict, commit_valide, entree};
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};

/// L'arbre d'un dépôt permis : 5 000 fichiers et leurs chemins.
const ARBRE_MAX: usize = 8 * 1024 * 1024;
/// 5 000 empreintes SHA-256, au plus.
const EMPREINTES_MAX: usize = 1024 * 1024;

/// Les attributs qui changent les octets d'un fichier à sa sortie du dépôt.
const INTERDITS: [&str; 4] = ["working-tree-encoding", "filter", "ident", "eol"];

/// Ce que git dit du commit et de ce qu'il a écrit.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Sortie {
    /// La sortie de `git ls-tree -r -z`.
    pub arbre: Vec<u8>,
    /// La sortie de `git hash-object --no-filters --stdin-paths`.
    pub empreintes: Vec<u8>,
}

/// Un fichier trouvé sur le disque.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub(super) struct Fichier {
    pub chemin: PathBuf,
    pub lien: bool,
}

impl Sortie {
    /// Lit les deux fichiers.
    ///
    /// # Errors
    /// Un fichier ne se lit pas.
    pub fn des_fichiers(arbre: &Path, empreintes: &Path) -> Resultat<Self> {
        Ok(Self { arbre: entree(arbre, ARBRE_MAX)?, empreintes: entree(empreintes, EMPREINTES_MAX)? })
    }

    /// `sur_le_disque` est exactement ce que le commit contient : les mêmes chemins, les mêmes octets.
    pub(super) fn juger(&self, mut sur_le_disque: Vec<Fichier>) -> Resultat<Verdict<()>> {
        let casse = || {
            ErreurCli::appel(dit!(
                "L'arbre du commit ou ses empreintes ne sont pas des sorties de git.",
                "The commit's tree or its fingerprints aren't the output of git."
            ))
        };
        if self.arbre.len() > ARBRE_MAX || self.empreintes.len() > EMPREINTES_MAX {
            return Ok(Err(Refus::sans(CodeRefus::TropGros)));
        }
        let mut empreintes = std::str::from_utf8(&self.empreintes).map_err(|_| casse())?.lines();
        let ecart = |p: &Path| Ok(Err(Refus::avec(CodeRefus::SortieDifferente, &p.to_string_lossy())));
        let mut attendus = Vec::new();
        for ligne in self.arbre.split(|o| *o == 0).filter(|l| !l.is_empty()) {
            let place = ligne.iter().position(|o| *o == b'\t').ok_or_else(casse)?;
            let (tete, nom) = ligne.split_at(place);
            let chemin = PathBuf::from(OsStr::from_bytes(nom.get(1..).unwrap_or_default()));
            let tete: Vec<&str> = std::str::from_utf8(tete).map_err(|_| casse())?.split(' ').collect();
            let [mode, genre, objet] = tete.as_slice() else { return Err(casse()) };
            let lien = match (*mode, *genre) {
                // Un sous-module sans `.gitmodules` : git écrit un dossier vide, et l'auteur croit son code pris.
                ("160000", _) => {
                    return Ok(Err(Refus::avec(CodeRefus::FichierInterdit, &chemin.to_string_lossy())));
                }
                // La cible d'un lien n'est jamais convertie par git, et le parcours du dépôt juge où elle mène.
                ("120000", "blob") => true,
                (m, "blob") if m.starts_with("100") => false,
                _ => return Err(casse()),
            };
            if !lien {
                let vue = empreintes.next().ok_or_else(casse)?;
                if !commit_valide(vue) || !commit_valide(objet) {
                    return Err(casse());
                }
                if vue != *objet {
                    return ecart(&chemin);
                }
            }
            attendus.push(Fichier { chemin, lien });
        }
        if empreintes.next().is_some() {
            return Err(casse());
        }
        // Un fichier de plus, un de moins, ou un lien à la place d'un fichier.
        attendus.sort();
        sur_le_disque.sort();
        let commun = attendus.iter().zip(&sur_le_disque).take_while(|(a, b)| a == b).count();
        match (attendus.get(commun), sur_le_disque.get(commun)) {
            (None, None) => Ok(Ok(())),
            (Some(a), Some(b)) => ecart(&a.min(b).chemin),
            (Some(f), None) | (None, Some(f)) => ecart(&f.chemin),
        }
    }
}

/// Ce `.gitattributes` demande à git d'écrire autre chose que le code montré.
///
/// Chaque mot d'une ligne compte, motif et macro compris, quel que soit son signe (`-filter`, `!eol`) : un refus de trop se corrige
/// en une minute, un attribut manqué ne se voit pas. Les blancs sont ceux de git : avec ceux d'Unicode, une ligne que git lit
/// passerait pour un commentaire.
pub(super) fn change_les_octets(attributs: &[u8]) -> bool {
    let blanc = |c: char| matches!(c, ' ' | '\t' | '\r');
    String::from_utf8_lossy(attributs).split('\n').any(|ligne| {
        let ligne = ligne.trim_start_matches(blanc);
        !ligne.starts_with('#')
            && ligne.split(blanc).any(|mot| {
                let nom = mot.trim_start_matches(['-', '!']);
                INTERDITS.contains(&nom.split_once('=').map_or(nom, |(n, _)| n))
            })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const A: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    const B: &str = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

    fn code(arbre: &str, empreintes: &str, disque: &[(&str, bool)]) -> Option<CodeRefus> {
        let s = Sortie { arbre: arbre.as_bytes().to_vec(), empreintes: empreintes.as_bytes().to_vec() };
        let disque = disque.iter().map(|(c, lien)| Fichier { chemin: PathBuf::from(c), lien: *lien }).collect();
        match s.juger(disque) {
            Ok(v) => v.err().map(|r| r.code),
            Err(_) => Some(CodeRefus::DemandeIllisible),
        }
    }

    #[test]
    fn chaque_fichier_est_celui_du_commit() {
        let arbre = format!("100644 blob {A}\ta b\0120000 blob {B}\tlien\0100755 blob {B}\tz\n\u{e9}\0");
        let bons = format!("{A}\n{B}\n");
        let disque = [("lien", true), ("z\n\u{e9}", false), ("a b", false)];
        let ecart = Some(CodeRefus::SortieDifferente);
        assert_eq!(code(&arbre, &bons, &disque), None);
        assert_eq!(code(&arbre, &format!("{A}\n{A}\n"), &disque), ecart, "octets changés");
        assert_eq!(code(&arbre, &bons, &disque[..2]), ecart, "un fichier de moins");
        assert_eq!(code(&arbre, &bons, &[disque.as_slice(), &[("zz", false)]].concat()), ecart, "un fichier de plus");
        assert_eq!(code(&arbre, &bons, &[("lien", false), disque[1], disque[2]]), ecart, "un lien devenu fichier");
        let module = format!("160000 commit {A}\tsous\0");
        assert_eq!(code(&module, "", &[]), Some(CodeRefus::FichierInterdit), "sous-module sans .gitmodules");
        // Des entrées qui ne sont pas de git : une panne, jamais un accord.
        for (a, e) in [(arbre.as_str(), A), (&arbre, &format!("{bons}{A}")), ("bonjour", ""), (&arbre, "x\ny")] {
            assert_eq!(code(a, e, &disque), Some(CodeRefus::DemandeIllisible), "{a} {e}");
        }
    }

    #[test]
    fn un_attribut_qui_change_les_octets_se_voit_partout_dans_la_ligne() {
        for mauvais in [
            "*.rs working-tree-encoding=ASCII//TRANSLIT",
            "* text=auto eol=lf",
            "\n  *.rs\tident\r\n",
            "[attr]cache filter=lfs",
            "* -text !eol",
            "\u{a0}# filter=x",
            "\"a b\" diff filter=x",
        ] {
            assert!(change_les_octets(mauvais.as_bytes()), "{mauvais}");
        }
        for bon in ["", "* text=auto", "*.png binary", "# *.rs filter=x", " \t# eol=lf", "*.rs linguist-filter=x diff"]
        {
            assert!(!change_les_octets(bon.as_bytes()), "{bon}");
        }
    }
}
