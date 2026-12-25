//! `build --rapport` écrit ce qu'une machine a construit ; `catalogue reponse` compare les deux rapports et rend le Markdown de la
//! réponse.
//!
//! Le code de l'auteur a tourné à côté de ces rapports : ils peuvent mentir. Ils ne servent qu'à lui répondre vite. Ce qui compte
//! pour publier se recalcule ailleurs, à partir du module lui-même.
//!
//! La réponse finit par une ligne pour machine, invisible à la lecture : `<!-- muro-robot {…} -->`. Ses champs sont toujours les
//! mêmes, `null` quand l'étape n'a pas eu lieu, et ses valeurs sont déjà jugées. Celui qui publie ne lit que celle du DERNIER
//! commentaire, écrit par le compte du robot : n'importe qui peut en recopier une dans le sien.

use std::path::Path;

use dashboard_plugin::json;
use dashboard_plugin::manifeste::id_valide;
use dashboard_plugin::semver::VersionSemVer;
use dashboard_plugin_hote::bornes;
use serde_json::{Map, Value, json};

use super::demande::{Demande, depot_valide};
use super::depot::Depot;
use super::{CodeRefus, DOCUMENT_MAX, Refus, SCHEMA, commit_valide, entree, exactement, failles};
use crate::construire::Construit;
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};

/// Un rapport de construction, au plus.
pub const RAPPORT_MAX: usize = 4 * 1024;
/// Failles nommées dans la réponse ; au-delà, leur nombre suffit.
const FAILLES_NOMMEES: usize = 5;

/// Le premier mot de la ligne pour machine.
pub const MARQUE: &str = "muro-robot";

/// Où une construction s'est arrêtée.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Etape {
    /// cargo, ou ce qu'il produit.
    Construction,
    /// La boîte refuse le module.
    Module,
    /// L'essai dans la boîte.
    Essai,
}

impl Etape {
    const TOUTES: [Self; 3] = [Self::Construction, Self::Module, Self::Essai];

    const fn as_str(self) -> &'static str {
        match self {
            Self::Construction => "construction",
            Self::Module => "module",
            Self::Essai => "essai",
        }
    }

    const fn refus(self) -> CodeRefus {
        match self {
            Self::Construction => CodeRefus::ConstructionRatee,
            Self::Module => CodeRefus::ModuleRefuse,
            Self::Essai => CodeRefus::EssaiRate,
        }
    }
}

/// Ce qu'une machine dit d'une construction.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Rapport {
    /// Un module, et ce que son manifeste porte.
    Construit {
        /// L'identifiant.
        id: String,
        /// La version.
        version: String,
        /// Le SHA-256 du module.
        empreinte: String,
        /// Sa taille, en octets.
        taille: u64,
    },
    /// Rien : l'étape qui a échoué.
    Echec(Etape),
}

impl Rapport {
    /// Le rapport d'une construction réussie.
    #[must_use]
    pub fn construit(id: &str, version: &str, c: &Construit) -> Self {
        Self::Construit {
            id: id.to_owned(),
            version: version.to_owned(),
            empreinte: c.empreinte.clone(),
            taille: c.taille as u64,
        }
    }

    /// Le document que `catalogue reponse` relit.
    #[must_use]
    pub fn en_json(&self) -> Value {
        match self {
            Self::Construit { id, version, empreinte, taille } => json!({
                "schema": SCHEMA, "construit": true, "id": id, "version": version, "empreinte": empreinte, "taille": taille,
            }),
            Self::Echec(e) => json!({ "schema": SCHEMA, "construit": false, "etape": e.as_str() }),
        }
    }

    /// Lit un rapport venu d'une machine où le code de l'auteur a tourné : borné, champs fermés.
    #[must_use]
    pub fn lire(octets: &[u8]) -> Option<Self> {
        let Value::Object(o) = json::lire(octets, RAPPORT_MAX).ok()? else { return None };
        if o.get("schema")?.as_i64() != Some(SCHEMA) {
            return None;
        }
        if !o.get("construit")?.as_bool()? {
            let etape = o.get("etape")?.as_str()?;
            let e = Etape::TOUTES.into_iter().find(|e| e.as_str() == etape)?;
            return exactement(&o, &["schema", "construit", "etape"]).then_some(Self::Echec(e));
        }
        Self::lire_construit(&o)
    }

    fn lire_construit(o: &Map<String, Value>) -> Option<Self> {
        if !exactement(o, &["schema", "construit", "id", "version", "empreinte", "taille"]) {
            return None;
        }
        let empreinte = o.get("empreinte")?.as_str().filter(|e| e.len() == 64 && commit_valide(e))?.to_owned();
        let taille = o.get("taille")?.as_u64().filter(|t| (1..=bornes::MODULE).contains(t))?;
        // `id` et `version` ne se jugent pas ici : ils ne valent que s'ils égalent ceux que le dépôt a donnés.
        let texte = |c: &str| o.get(c).and_then(Value::as_str).map(str::to_owned);
        Some(Self::Construit { id: texte("id")?, version: texte("version")?, empreinte, taille })
    }
}

/// Les fichiers des étapes précédentes. Un fichier absent ou vide : l'étape n'a rien rendu.
#[derive(Debug, Clone, Copy)]
pub struct Etapes<'a> {
    /// `catalogue demande`.
    pub demande: &'a Path,
    /// `catalogue depot`.
    pub depot: &'a Path,
    /// `catalogue failles`.
    pub failles: &'a Path,
    /// Les deux rapports de `build --rapport`.
    pub rapports: [&'a Path; 2],
}

/// D'où vient la demande.
#[derive(Debug, Clone, Copy)]
pub struct Origine<'a> {
    /// Le compte GitHub qui l'a ouverte.
    pub compte: &'a str,
    /// Le numéro du travail GitHub (`GITHUB_RUN_ID`).
    pub travail: &'a str,
}

/// Ce qu'on répond.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Issue {
    /// Tout a passé.
    Accepte {
        /// Le plugin.
        depot: Depot,
        /// L'empreinte commune.
        empreinte: String,
        /// La taille commune.
        taille: u64,
    },
    /// Un refus.
    Refuse(Refus),
    /// Une étape n'a rien rendu : l'auteur n'y est peut-être pour rien.
    Panne,
}

/// Une réponse entière : ce qu'elle dit, et de quoi elle parle.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Reponse {
    /// Ce qu'on répond.
    pub issue: Issue,
    /// Pourquoi c'est une panne, pour le journal du robot : la réponse, elle, part quand même.
    pub panne: Option<ErreurCli>,
    demande: Option<Demande>,
    compte: Option<String>,
    travail: Option<String>,
}

fn lire(chemin: &Path, max: usize) -> Resultat<Option<Vec<u8>>> {
    if !chemin.exists() {
        return Ok(None);
    }
    let o = entree(chemin, max)?;
    Ok((!o.iter().all(u8::is_ascii_whitespace)).then_some(o))
}

/// Ce que dit la ligne pour machine d'une réponse « contrôles passés ».
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ligne {
    /// Le travail GitHub qui a construit les deux modules.
    pub travail: String,
    /// L'adresse du dépôt de l'auteur.
    pub depot: String,
    /// La version.
    pub version: String,
    /// Le commit figé.
    pub commit: String,
    /// L'identifiant du plugin.
    pub id: String,
    /// L'empreinte commune aux deux constructions.
    pub empreinte: String,
    /// Le compte qui a ouvert la demande.
    pub compte: String,
    /// Ce compte est celui du dépôt.
    pub proprietaire: bool,
}

/// Pourquoi une réponse du robot ne sert pas à publier.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LigneRefusee {
    /// Pas la ligne que `Reponse::ligne` écrit.
    Illisible,
    /// Le robot a refusé la demande, ou n'est pas allé au bout.
    PasAcceptee,
}

impl Ligne {
    /// Lit la ligne d'un commentaire du robot : la dernière, et la seule. Chaque valeur est rejugée ici, champs fermés.
    ///
    /// # Errors
    /// La ligne n'a pas la forme attendue, ou ne dit pas « accepté ».
    pub fn lire(commentaire: &str) -> Result<Self, LigneRefusee> {
        let debut = format!("<!-- {MARQUE} ");
        let derniere = commentaire.trim_end().lines().last().unwrap_or_default().trim_end();
        let texte = derniere
            .strip_prefix(&debut)
            .and_then(|r| r.strip_suffix(" -->"))
            .filter(|_| commentaire.matches(&debut).count() == 1)
            .ok_or(LigneRefusee::Illisible)?;
        let Ok(Value::Object(o)) = json::lire(texte.as_bytes(), RAPPORT_MAX) else {
            return Err(LigneRefusee::Illisible);
        };
        const CHAMPS: [&str; 12] = [
            "schema",
            "resultat",
            "code",
            "travail",
            "depot",
            "version",
            "commit",
            "id",
            "empreinte",
            "taille",
            "compte",
            "proprietaire",
        ];
        if !exactement(&o, &CHAMPS) || o.get("schema").and_then(Value::as_i64) != Some(SCHEMA) {
            return Err(LigneRefusee::Illisible);
        }
        match o.get("resultat").and_then(Value::as_str) {
            Some("accepte") => Self::acceptee(&o).ok_or(LigneRefusee::Illisible),
            Some("refuse" | "panne") => Err(LigneRefusee::PasAcceptee),
            _ => Err(LigneRefusee::Illisible),
        }
    }

    fn acceptee(o: &Map<String, Value>) -> Option<Self> {
        let texte = |c: &str, bon: fn(&str) -> bool| o.get(c)?.as_str().filter(|s| bon(s)).map(str::to_owned);
        let l = Self {
            travail: texte("travail", travail_lisible)?,
            depot: texte("depot", depot_valide)?,
            version: texte("version", |s| VersionSemVer::lire(s).is_ok())?,
            commit: texte("commit", commit_valide)?,
            id: texte("id", id_valide)?,
            empreinte: texte("empreinte", |s| s.len() == 64 && commit_valide(s))?,
            compte: texte("compte", compte_lisible)?,
            proprietaire: o.get("proprietaire")?.as_bool()?,
        };
        let taille = o.get("taille")?.as_u64()?;
        (o.get("code")?.is_null() && (1..=bornes::MODULE).contains(&taille)).then_some(l)
    }
}

/// Un compte GitHub, réduit à son alphabet : d'anciens comptes finissent par un tiret, d'où une règle plus large que celle d'un
/// auteur publié.
fn compte_lisible(s: &str) -> bool {
    (1..=39).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

fn travail_lisible(s: &str) -> bool {
    (1..=20).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit())
}

/// Réunit les étapes. Rend toujours une réponse : un document de NOS étapes cassé, un fichier illisible ou une origine qui ne se lit
/// pas donnent une panne, que la personne apprend. Un rapport de construction cassé, lui, est un refus.
#[must_use]
pub fn conclure(e: &Etapes<'_>, o: &Origine<'_>) -> Reponse {
    let compte = Some(o.compte).filter(|c| compte_lisible(c)).map(str::to_owned);
    let travail = Some(o.travail).filter(|t| travail_lisible(t)).map(str::to_owned);
    let mut demande = None;
    let fait = if compte.is_some() && travail.is_some() {
        reunir(e, &mut demande)
    } else {
        Err(ErreurCli::appel(dit!("Compte ou numéro de travail illisible.", "Unreadable account or run number.")))
    };
    let (issue, panne) = match fait {
        Ok(i) => (i, None),
        Err(e) => (Issue::Panne, Some(e)),
    };
    Reponse { issue, panne, demande, compte, travail }
}

fn reunir(e: &Etapes<'_>, vue: &mut Option<Demande>) -> Resultat<Issue> {
    let Some(demande) = lire(e.demande, DOCUMENT_MAX)? else { return Ok(Issue::Panne) };
    let demande = match Demande::relire(&demande)? {
        Ok(d) => d,
        Err(r) => return Ok(Issue::Refuse(r)),
    };
    // Sans commit figé, rien n'a pu être construit.
    let (true, Some(depot)) = (vue.insert(demande).fige.is_some(), lire(e.depot, DOCUMENT_MAX)?) else {
        return Ok(Issue::Panne);
    };
    let depot = match Depot::relire(&depot)? {
        Ok(d) => d,
        Err(r) => return Ok(Issue::Refuse(r)),
    };
    let Some(avis) = lire(e.failles, DOCUMENT_MAX)? else { return Ok(Issue::Panne) };
    let failles = failles::relire(&avis)?;
    if !failles.is_empty() {
        let mut dites: Vec<String> = failles.iter().take(FAILLES_NOMMEES).cloned().collect();
        if failles.len() > FAILLES_NOMMEES {
            dites.push(format!("+{}", failles.len() - FAILLES_NOMMEES));
        }
        return Ok(Issue::Refuse(Refus::avec(CodeRefus::Failles, &dites.join(", "))));
    }
    let [Some(a), Some(b)] = [lire(e.rapports[0], RAPPORT_MAX)?, lire(e.rapports[1], RAPPORT_MAX)?] else {
        return Ok(Issue::Panne);
    };
    Ok(comparer(depot, [Rapport::lire(&a), Rapport::lire(&b)]))
}

/// La règle 2 : deux machines, le même module.
fn comparer(depot: Depot, rapports: [Option<Rapport>; 2]) -> Issue {
    let refus = |code| Issue::Refuse(Refus::sans(code));
    let [Some(a), Some(b)] = rapports else { return refus(CodeRefus::RapportRefuse) };
    match (a, b) {
        (Rapport::Echec(x), Rapport::Echec(y)) if x == y => refus(x.refus()),
        // Une machine réussit, l'autre non : la construction dépend d'autre chose que du code.
        (Rapport::Echec(_), _) | (_, Rapport::Echec(_)) => refus(CodeRefus::ModulesDifferents),
        (
            Rapport::Construit { id, version, empreinte, taille },
            Rapport::Construit { id: id2, version: version2, empreinte: empreinte2, taille: taille2 },
        ) => {
            let le_sien = |i: &str, v: &str| i == depot.id && v == depot.version;
            if !le_sien(&id, &version) || !le_sien(&id2, &version2) {
                refus(CodeRefus::RapportRefuse)
            } else if (&empreinte, taille) != (&empreinte2, taille2) {
                refus(CodeRefus::ModulesDifferents)
            } else {
                Issue::Accepte { depot, empreinte, taille }
            }
        }
    }
}

impl Reponse {
    /// Le propriétaire du dépôt, quand la demande en désigne un.
    fn proprietaire(&self) -> Option<&str> {
        self.demande.as_ref()?.depot.split('/').nth(3)
    }

    /// La demande vient-elle du propriétaire du dépôt ? GitHub ne distingue pas la casse d'un compte.
    fn du_proprietaire(&self) -> Option<bool> {
        Some(self.proprietaire()?.eq_ignore_ascii_case(self.compte.as_deref()?))
    }

    /// La ligne pour machine. Aucune valeur ne peut fermer le commentaire : aucun de leurs alphabets n'a `>`.
    #[must_use]
    pub fn ligne(&self) -> String {
        let commit = self.demande.as_ref().and_then(|d| d.fige.as_ref()).map(|(_, c)| c);
        let (resultat, code) = match &self.issue {
            Issue::Accepte { .. } => ("accepte", None),
            Issue::Refuse(r) => ("refuse", Some(r.code.as_str())),
            Issue::Panne => ("panne", None),
        };
        let (id, empreinte, taille) = match &self.issue {
            Issue::Accepte { depot, empreinte, taille, .. } => (Some(&depot.id), Some(empreinte), Some(taille)),
            _ => (None, None, None),
        };
        let v = json!({
            "schema": SCHEMA, "resultat": resultat, "code": code, "travail": self.travail,
            "depot": self.demande.as_ref().map(|d| &d.depot), "version": self.demande.as_ref().map(|d| &d.version),
            "commit": commit, "id": id, "empreinte": empreinte, "taille": taille,
            "compte": self.compte, "proprietaire": self.du_proprietaire(),
        });
        format!("<!-- {MARQUE} {v} -->")
    }

    /// Ce que la réponse a contrôlé, en une phrase par langue ; vides si la demande elle-même ne se lit pas.
    fn sujet(&self) -> [String; 2] {
        let travail = self.travail.as_deref().unwrap_or("?");
        let Some(d) = &self.demande else {
            return [format!("Travail `{travail}`."), format!("Run `{travail}`.")];
        };
        let commit = d.fige.as_ref().map(|(_, c)| format!(", commit `{c}`")).unwrap_or_default();
        [
            format!("Contrôlé : `{}`, version `{}`{commit}. Travail `{travail}`.", d.depot, d.version),
            format!("Checked: `{}`, version `{}`{commit}. Run `{travail}`.", d.depot, d.version),
        ]
    }

    /// Le demandeur n'est pas le propriétaire : permis (une organisation, un coauteur), et dit.
    fn demandeur(&self) -> [String; 2] {
        match (self.du_proprietaire(), self.compte.as_deref(), self.proprietaire()) {
            (Some(false), Some(c), Some(p)) => [
                format!("La demande vient du compte `{c}`, et le dépôt appartient à `{p}`.\n\n"),
                format!("The request comes from the account `{c}`, and the repository belongs to `{p}`.\n\n"),
            ],
            _ => [String::new(), String::new()],
        }
    }

    /// Le Markdown de la réponse, dans les deux langues, puis la ligne pour machine. Chaque valeur est dans du code Markdown et d'un
    /// alphabet qui ne peut pas en sortir : ni lien, ni image, ni HTML, ni mention.
    #[must_use]
    pub fn markdown(&self) -> String {
        let [sujet_fr, sujet_en] = self.sujet();
        let [demandeur_fr, demandeur_en] = self.demandeur();
        let corps = match &self.issue {
            Issue::Accepte { depot, empreinte, taille, .. } => {
                let tableau = |t: [&str; 3]| {
                    format!(
                        "| | |\n|---|---|\n| {} | `{}` |\n| {} | `{empreinte}` |\n| {} | {} |\n",
                        t[0],
                        depot.id,
                        t[1],
                        t[2],
                        taille.div_ceil(1024)
                    )
                };
                format!(
                    "**Contrôles passés.** Deux machines neuves ont construit le même module.\n\n{sujet_fr}\n\n{}\n{demandeur_fr}\
                     Une première version est lue par une personne avant de paraître. De même si le plugin peut faire autre chose \
                     qu'avant, ou change de nom, d'auteur, de dépôt ou de réglages. Toute autre mise à jour attend 48 heures.\n\n\
                     ---\n\n\
                     **Checks passed.** Two fresh machines built the same module.\n\n{sujet_en}\n\n{}\n{demandeur_en}\
                     A person reads a first version before it comes out. The same goes if the plugin can do something new, or \
                     changes its name, author, repository or settings. Any other update waits 48 hours.\n",
                    tableau(["Plugin", "Empreinte (SHA-256)", "Taille (Kio)"]),
                    tableau(["Plugin", "Fingerprint (SHA-256)", "Size (KiB)"])
                )
            }
            Issue::Refuse(r) => {
                let (fr, en) = r.phrases();
                let regle = |mot: &str| r.code.regle().map(|n| format!(", {mot} {n}")).unwrap_or_default();
                format!(
                    "**Refusé{}.** {fr}\n\n{sujet_fr}\n\nCorrige, pose une nouvelle étiquette si le code change, puis modifie ta \
                     demande : les contrôles repartent. Si ce refus te semble faux, réponds ici, une personne lit.\n\n---\n\n\
                     **Refused{}.** {en}\n\n{sujet_en}\n\nFix it, push a new tag if the code changes, then edit your request: the \
                     checks start again. If this refusal seems wrong, answer here, a person reads it.\n",
                    regle("règle"),
                    regle("rule")
                )
            }
            Issue::Panne => format!(
                "**Pas de réponse.** Les contrôles ne sont pas allés au bout : le robot est en panne, ou une étape a dépassé 15 \
                 minutes. {sujet_fr} Modifie ta demande pour les relancer. Si ça recommence, réponds ici, une personne \
                 lit.\n\n---\n\n\
                 **No answer.** The checks didn't finish: the robot is down, or a step went over 15 minutes. {sujet_en} Edit your \
                 request to start them again. If it happens twice, answer here, a person reads it.\n"
            ),
        };
        format!("{corps}\n{}\n", self.ligne())
    }
}
