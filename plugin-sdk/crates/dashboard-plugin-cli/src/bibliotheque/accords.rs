//! La mémoire des accords : un fichier par version acceptée, sur la machine de celui qui tient la bibliothèque.
//!
//! La forge et le site sont des sorties. Ce qui s'y trouve sans être ici n'a été décidé par personne : `publier` le refuse.
//!
//! Un compte et un dépôt se reconnaissent à leur NUMÉRO. Un nom GitHub se libère, et celui qui le reprend n'est pas l'ancien.

use std::path::{Path, PathBuf};

use dashboard_plugin::catalogue::Index;
use dashboard_plugin_hote::empreinte;
use serde_json::{Value, json};

use super::constat::{Constat, proprietaire};
use super::poser;
use crate::catalogue::Verification;
use crate::erreur::{ErreurCli, Resultat};

/// Les numéros de GitHub : ils ne changent jamais de main.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Numeros {
    /// Le compte qui a ouvert la demande.
    pub compte: u64,
    /// Le propriétaire du dépôt.
    pub proprietaire: u64,
    /// Le dépôt.
    pub depot: u64,
}

impl Numeros {
    /// Lit la fiche d'un dépôt (`GET /repos/<compte>/<dépôt>`), et vérifie qu'elle parle bien de celui du constat.
    ///
    /// # Errors
    /// Ce n'est pas une fiche de GitHub (2) ; le dépôt a changé de nom, ou le demandeur n'est pas celui que son nom dit (1).
    pub fn lire(depot: &[u8], c: &Constat) -> Resultat<Self> {
        let casse = || ErreurCli::appel("La fiche du dépôt n'est pas ce que rend GitHub.");
        let v: Value = serde_json::from_slice(depot).map_err(|_| casse())?;
        let numero = |p: &str| v.pointer(p).and_then(Value::as_u64).ok_or_else(casse);
        let n = Self { compte: c.compte_numero, proprietaire: numero("/owner/id")?, depot: numero("/id")? };
        let nom = v.get("full_name").and_then(Value::as_str).ok_or_else(casse)?;
        // GitHub suit un dépôt renommé ou donné : la réponse porte alors un autre nom que celui demandé.
        if !c.ligne.depot.strip_prefix("https://github.com/").is_some_and(|d| d.eq_ignore_ascii_case(nom)) {
            return Err(ErreurCli::plugin("Rien n'est relevé : le dépôt a changé de nom ou de propriétaire."));
        }
        if c.ligne.proprietaire != (n.compte == n.proprietaire) {
            return Err(ErreurCli::plugin(
                "Rien n'est relevé : le demandeur porte le nom du propriétaire, pas son numéro (ou l'inverse).",
            ));
        }
        Ok(n)
    }

    /// Le document gardé.
    #[must_use]
    pub fn en_json(&self) -> Value {
        json!({ "compte": self.compte, "proprietaire": self.proprietaire, "depot": self.depot })
    }

    /// Relit ce que `en_json` a écrit.
    #[must_use]
    pub fn du_json(v: &Value) -> Option<Self> {
        let n = |c: &str| v.get(c)?.as_u64();
        Some(Self { compte: n("compte")?, proprietaire: n("proprietaire")?, depot: n("depot")? })
    }
}

/// Une version acceptée ici.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Accord {
    /// Le plugin.
    pub id: String,
    /// Sa version.
    pub version: String,
    /// L'empreinte du relevé que la personne a accepté.
    pub releve: String,
    /// L'empreinte de la fiche écrite dans le dépôt public, octet pour octet.
    pub fiche: String,
    /// Le dépôt de l'auteur.
    pub depot: String,
    /// À qui il est.
    pub numeros: Numeros,
    /// La demande.
    pub demande: u64,
    /// Quand, en secondes.
    pub le: i64,
    /// Il a servi : un index voulu a proposé ou retiré cette version. Il ne vaut plus pour la reposer.
    pub a_servi: bool,
}

impl Accord {
    fn en_json(&self) -> Value {
        json!({
            "schema": 1, "id": self.id, "version": self.version, "releve": self.releve, "fiche": self.fiche, "depot": self.depot,
            "numeros": self.numeros.en_json(), "demande": self.demande, "le": self.le,
            "a_servi": self.a_servi,
        })
    }

    fn du_json(v: &Value) -> Option<Self> {
        let t = |c: &str| v.get(c)?.as_str().map(str::to_owned);
        let a = Self {
            id: t("id")?,
            version: t("version")?,
            releve: t("releve")?,
            fiche: t("fiche")?,
            depot: t("depot")?,
            numeros: Numeros::du_json(v.get("numeros")?)?,
            demande: v.get("demande")?.as_u64()?,
            le: v.get("le")?.as_i64()?,
            a_servi: v.get("a_servi")?.as_bool()?,
        };
        (a.en_json() == *v).then_some(a)
    }

    fn fichier(dossier: &Path, id: &str, version: &str) -> PathBuf {
        dossier.join(format!("{id}@{version}.json"))
    }

    /// Garde l'accord.
    ///
    /// # Errors
    /// Le disque ne répond pas.
    pub fn garder(&self, dossier: &Path) -> Resultat<()> {
        std::fs::create_dir_all(dossier).map_err(|e| ErreurCli::ecriture(dossier, &e))?;
        poser(&Self::fichier(dossier, &self.id, &self.version), self.en_json().to_string().as_bytes())
    }

    /// Oublie un accord dont la version n'a jamais été publiée.
    ///
    /// # Errors
    /// Le disque ne répond pas.
    pub fn oublier(&self, dossier: &Path) -> Resultat<()> {
        let f = Self::fichier(dossier, &self.id, &self.version);
        std::fs::remove_file(&f).map_err(|e| ErreurCli::ecriture(&f, &e))
    }
}

/// Tous les accords d'ici.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Accords(Vec<Accord>);

impl Accords {
    /// Lit le dossier. Absent : personne n'a encore rien accepté.
    ///
    /// # Errors
    /// Un accord illisible : le laisser de côté ferait passer un identifiant déjà pris pour un neuf.
    pub fn lire(dossier: &Path) -> Resultat<Self> {
        let entrees = match std::fs::read_dir(dossier) {
            Ok(e) => e,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Self::default()),
            Err(e) => return Err(ErreurCli::lecture(dossier, &e)),
        };
        let mut tous = Vec::new();
        for e in entrees {
            let f = e.map_err(|e| ErreurCli::lecture(dossier, &e))?.path();
            if f.extension().is_none_or(|x| x != "json") {
                continue;
            }
            let octets = std::fs::read(&f).map_err(|e| ErreurCli::lecture(&f, &e))?;
            let lu = serde_json::from_slice(&octets).ok().and_then(|v| Accord::du_json(&v));
            tous.push(lu.ok_or_else(|| ErreurCli::appel(format!("L'accord « {} » est illisible.", f.display())))?);
        }
        Ok(Self(tous))
    }

    /// Le dernier accord donné à cet identifiant.
    #[must_use]
    pub fn dernier(&self, id: &str) -> Option<&Accord> {
        self.0.iter().filter(|a| a.id == id).max_by_key(|a| (a.le, a.version.as_str()))
    }

    /// L'accord d'une version.
    #[must_use]
    pub fn de(&self, id: &str, version: &str) -> Option<&Accord> {
        self.0.iter().find(|a| a.id == id && a.version == version)
    }

    /// Pourquoi cette fiche ne peut pas entrer dans l'index ; `None` : le dernier accord de ce plugin l'a écrite, à l'octet près, et n'a
    /// pas encore servi. Un ancien accord ne ramène pas une version remplacée ou retirée : personne ne l'a redemandée.
    #[must_use]
    pub fn refus(&self, id: &str, version: &str, fiche: &str) -> Option<&'static str> {
        match self.de(id, version).filter(|a| a.fiche == empreinte(fiche.as_bytes())) {
            None => Some("cette fiche n'a pas d'accord ici"),
            Some(a) if a.a_servi || self.dernier(id) != Some(a) => {
                Some("son accord a déjà servi ; la remettre demande de la relever et de l'accepter à nouveau")
            }
            Some(_) => None,
        }
    }

    /// Les versions de ce plugin qui ont reçu un accord.
    #[must_use]
    pub fn versions(&self, id: &str) -> Vec<&str> {
        self.0.iter().filter(|a| a.id == id).map(|a| a.version.as_str()).collect()
    }

    /// Note les accords que ces index ont utilisés.
    ///
    /// # Errors
    /// Le disque ne répond pas.
    pub fn user(&self, dossier: &Path, index: &[&Index]) -> Resultat<()> {
        for a in self.0.iter().filter(|a| !a.a_servi) {
            let servi = |i: &&Index| {
                i.fiche(&a.id).is_some_and(|f| f.version == a.version) || i.retrait(&a.id, &a.version).is_some()
            };
            if index.iter().any(servi) {
                Accord { a_servi: true, ..a.clone() }.garder(dossier)?;
            }
        }
        Ok(())
    }
}

/// Ce qui a été décidé ici : l'index voulu, et les accords.
#[derive(Debug, Clone, Copy)]
pub struct Decide<'a> {
    /// L'index voulu ; `None` : rien n'a encore été publié.
    pub voulu: Option<&'a Index>,
    /// Les accords.
    pub accords: &'a Accords,
}

impl Decide<'_> {
    /// Une version est déjà voulue, et le dernier accord de cet identifiant va au même propriétaire et au même dépôt.
    #[must_use]
    pub fn meme_main(&self, id: &str, n: &Numeros) -> bool {
        self.voulu.is_some_and(|i| i.fiche(id).is_some())
            && self
                .accords
                .dernier(id)
                .is_some_and(|a| (a.numeros.proprietaire, a.numeros.depot) == (n.proprietaire, n.depot))
    }

    /// Pourquoi une personne doit lire cette version ; `None` : une mise à jour du même propriétaire, sans rien qui se relise.
    ///
    /// « Neuf » veut dire que l'identifiant n'a jamais servi. Celui d'un plugin parti a pu rester dans la mémoire des gens.
    #[must_use]
    pub fn a_lire(&self, depot: &str, n: &Numeros, v: &Verification) -> Option<String> {
        let id = &v.fiche.id;
        let dernier = self.accords.dernier(id);
        let etait =
            |a: &Accord| format!("`{}` (numéro {}), dépôt {}", proprietaire(&a.depot), a.numeros.proprietaire, a.depot);
        let memes = |a: &Accord| (a.numeros.proprietaire, a.numeros.depot) == (n.proprietaire, n.depot);
        if let Some(a) = dernier.filter(|a| !memes(a)) {
            return Some(format!(
                "SON PROPRIÉTAIRE A CHANGÉ. Cet identifiant était à {}. Il est maintenant à `{}` (numéro {})",
                etait(a),
                proprietaire(depot),
                n.proprietaire
            ));
        }
        if let Some(publiee) = self.voulu.and_then(|i| i.fiche(id)) {
            return match dernier {
                Some(_) => v.a_relire.map(str::to_owned),
                None => Some(format!(
                    "il est publié sous `{}`, mais aucun accord d'ici ne dit à quel numéro de compte",
                    publiee.auteur
                )),
            };
        }
        let retire = self.voulu.is_some_and(|i| i.retraits.iter().any(|r| r.id == *id));
        Some(match dernier {
            Some(a) if retire => format!("cet identifiant a déjà servi, et a été retiré. Il était à {}", etait(a)),
            Some(a) => format!("cet identifiant a déjà reçu un accord ici. Il est à {}", etait(a)),
            None if retire => "cet identifiant a déjà servi, et a été retiré ; ce n'est pas un plugin neuf".to_owned(),
            None => "un plugin neuf".to_owned(),
        })
    }
}
