//! Ce que le site sert : la valeur qu'on lui envoie, et ce qu'il rend vraiment. On le COMPARE à ce qui est voulu ; on n'en repart jamais.
//!
//! L'index et sa signature voyagent dans UNE valeur, la signature sur la première ligne, l'index derrière, octet pour octet. Deux
//! valeurs s'écriraient l'une après l'autre, et une app qui lit entre les deux verrait une signature fausse.
//!
//! Un module est rangé sous son empreinte : il ne se remplace jamais, il s'ajoute.

use std::io::{Read as _, Write as _};
use std::path::Path;
use std::process::{Command, Stdio};

use dashboard_plugin::catalogue::{Index, TAILLE_MAX_INDEX, archive, section_manifeste};
use dashboard_plugin_hote::{bornes, empreinte};
use serde_json::Value;

use super::releve::instant;
use super::voulu::{devance, manquants, nommes};
use crate::catalogue::{Telechargeur, verifier_signature};
use crate::erreur::{ErreurCli, Resultat};
use crate::lectures::{citer, curl};

/// Une signature en base64 et sa fin de ligne : l'app n'en lit pas plus.
const SIGNATURE_MAX: usize = 1024;
/// Le nom de la valeur de l'index dans l'espace du site.
const NOM_INDEX: &str = "index";
/// La réponse de l'hébergeur à un envoi.
const REPONSE_MAX: u64 = 64 * 1024;

/// Un index signé, vérifié.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Signe {
    /// Ses octets exacts : ce que la signature couvre.
    pub octets: Vec<u8>,
    /// La signature, telle qu'elle est servie.
    pub signature: String,
    /// L'index lu.
    pub index: Index,
}

impl Signe {
    /// La signature d'abord, le contenu ensuite, comme l'app.
    ///
    /// # Errors
    /// Ce qui ne va pas, en une phrase sans point final.
    pub fn verifier(octets: Vec<u8>, signature: &[u8], cle: &[u8; 32]) -> Result<Self, String> {
        let signature = std::str::from_utf8(signature)
            .ok()
            .filter(|s| s.len() <= SIGNATURE_MAX && !s.trim().is_empty() && !s.trim().contains(char::is_whitespace))
            .ok_or("la signature n'en est pas une")?;
        if !verifier_signature(&octets, signature, cle) {
            return Err("la signature n'est pas celle de cet index".to_owned());
        }
        let index = Index::depuis_json(&octets).map_err(|e| format!("l'index est refusé ({e})"))?;
        Ok(Self { signature: format!("{}\n", signature.trim()), octets, index })
    }

    /// La valeur à envoyer : la signature, sa fin de ligne, l'index.
    #[must_use]
    pub fn valeur(&self) -> Vec<u8> {
        [self.signature.as_bytes(), &self.octets].concat()
    }

    /// Relit une valeur, et la vérifie.
    ///
    /// # Errors
    /// Ce n'en est pas une, ou sa signature est fausse.
    pub fn de_la_valeur(valeur: &[u8], cle: &[u8; 32]) -> Result<Self, String> {
        let fin = valeur.iter().position(|o| *o == b'\n').ok_or("ce n'est pas un index signé")?;
        let (signature, index) = valeur.split_at(fin + 1);
        Self::verifier(index.to_vec(), signature, cle)
    }

    /// Lit ce que le site sert, comme l'app : l'index, puis sa signature.
    ///
    /// # Errors
    /// Le site ne répond pas, ou ce qu'il sert ne se vérifie pas.
    pub fn lire(site: &str, cle: &[u8; 32], t: &dyn Telechargeur) -> Result<Self, String> {
        let adresse = format!("{site}/plugins/index.json");
        let octets = t.telecharger(&adresse, TAILLE_MAX_INDEX as u64)?;
        let signature = t.telecharger(&format!("{adresse}.sig"), SIGNATURE_MAX as u64)?;
        Self::verifier(octets, &signature, cle)
    }
}

/// Ce qu'on attend de ce que le site sert.
#[derive(Debug, Default)]
pub struct Attendu<'a> {
    /// Exactement cette valeur : ce qui vient d'être envoyé.
    pub valeur: Option<&'a [u8]>,
    /// Le dernier index vu d'ici : la date ne recule pas, et aucun de ses retraits ne disparaît.
    pub dernier_vu: Option<&'a Index>,
    /// L'âge permis, en jours, et l'instant où l'on regarde.
    pub age: Option<(i64, i64)>,
}

/// Ce que le site rend.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Vu {
    /// Un index bien signé, ancien ou non.
    Signe(Box<Signe>),
    /// Plus rien, ou rien qui se vérifie.
    Mauvais(String),
    /// Il ne répond pas : on ne sait pas.
    Muet(String),
}

/// Regarde ce que le site sert, sans en juger l'âge.
#[must_use]
pub fn regarder(site: &str, cle: &[u8; 32], t: &dyn Telechargeur) -> Vu {
    match Signe::lire(site, cle, t) {
        Ok(s) => Vu::Signe(Box::new(s)),
        Err(r) => match t.telecharger(&format!("{site}/plugins/index.json"), TAILLE_MAX_INDEX as u64) {
            Ok(_) => Vu::Mauvais(r),
            Err(r) if absent(&r) => Vu::Mauvais("plus aucun index".to_owned()),
            // `serveur.js` ne rend 502 que pour une valeur qui n'a pas la forme écrite par `vouloir`.
            Err(r) if r.contains("error: 502") => Vu::Mauvais("un index abîmé".to_owned()),
            Err(r) => Vu::Muet(r),
        },
    }
}

/// Ce que le site sert, face à ce qu'on sait lui avoir envoyé.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Etat {
    /// L'index voulu.
    Attendu,
    /// Le dernier confirmé : l'envoi du voulu a raté, ce n'est pas une intrusion.
    EnRetard,
    /// Autre chose, plus ancien ou abîmé, ou plus rien : quelqu'un d'autre écrit chez l'hébergeur.
    Autre(String),
    /// Bien signé et plus récent que le voulu, sur le site ou dans la copie confirmée : c'est le voulu qui est vieux.
    VouluVieux,
    /// Il ne répond pas : on ne sait pas.
    Muet(String),
}

/// Compare les trois copies : la voulue, la confirmée, la servie.
#[must_use]
pub fn comparer(voulu: &Signe, confirme: Option<&Signe>, servi: Vu) -> Etat {
    if confirme.is_some_and(|c| devance(c, voulu)) {
        return Etat::VouluVieux;
    }
    match servi {
        Vu::Signe(s) if *s == *voulu => Etat::Attendu,
        Vu::Signe(s) if devance(&s, voulu) => Etat::VouluVieux,
        Vu::Signe(s) if confirme == Some(&*s) => Etat::EnRetard,
        Vu::Signe(s) => {
            Etat::Autre(format!("un index du {}, {} retrait(s)", instant(s.index.genere), s.index.retraits.len()))
        }
        Vu::Mauvais(r) => Etat::Autre(r),
        Vu::Muet(r) => Etat::Muet(r),
    }
}

/// Le site a répondu qu'il n'a rien à cette adresse, ce qui n'est pas se taire.
fn absent(raison: &str) -> bool {
    raison.contains("error: 404")
}

/// Le site n'a jamais servi d'index. Un site muet n'en est pas la preuve.
///
/// # Errors
/// Il en sert un, ou il ne répond pas.
pub fn aucun(site: &str, t: &dyn Telechargeur) -> Resultat<()> {
    match t.telecharger(&format!("{site}/plugins/index.json"), TAILLE_MAX_INDEX as u64) {
        Err(r) if absent(&r) => Ok(()),
        Err(r) => {
            Err(ErreurCli::plugin(format!("Le site ne répond pas ({r}) : rien ne prouve qu'aucun index n'est servi.")))
        }
        Ok(_) => {
            Err(ErreurCli::plugin("Un index est déjà servi : recommencer comme au premier jour perdrait ses retraits."))
        }
    }
}

/// Lit ce qui est servi et le juge. Recommence tant que `patienter` rend vrai : une écriture met une minute ou plus à se voir
/// partout, et une lecture entre l'index et sa signature peut tomber entre deux versions.
///
/// # Errors
/// La dernière raison.
pub fn controler(
    site: &str,
    cle: &[u8; 32],
    t: &dyn Telechargeur,
    a: &Attendu<'_>,
    patienter: &mut dyn FnMut() -> bool,
) -> Resultat<Signe> {
    loop {
        let raison = match Signe::lire(site, cle, t).and_then(|s| juger(&s, a).map(|()| s)) {
            Ok(s) => return Ok(s),
            Err(r) => r,
        };
        if !patienter() {
            return Err(ErreurCli::plugin(format!("Ce que le site sert ne va pas : {raison}.")));
        }
    }
}

fn juger(s: &Signe, a: &Attendu<'_>) -> Result<(), String> {
    if a.valeur.is_some_and(|v| v != s.valeur()) {
        return Err(format!(
            "ce n'est pas l'index qui vient d'être signé (celui-ci date du {})",
            instant(s.index.genere)
        ));
    }
    if let Some(p) = a.dernier_vu {
        if s.index.genere < p.genere || (s.index.genere == p.genere && s.index != *p) {
            return Err(format!(
                "ne touche à rien, quelqu'un sert une ancienne liste (du {}, j'avais vu celle du {}). Sur le Mac qui publie, lance \
                 `rafraichir`",
                instant(s.index.genere),
                instant(p.genere)
            ));
        }
        let perdus = manquants(&p.retraits, &s.index.retraits);
        if !perdus.is_empty() {
            return Err(format!(
                "une liste plus récente ne retire plus {}. As-tu voulu lever ce retrait ? Si tu n'en es pas sûr, ne touche à rien. \
                 Si oui, efface la mémoire de la sonde",
                nommes(&perdus)
            ));
        }
    }
    if let Some((jours, maintenant)) = a.age {
        let age = maintenant.saturating_sub(s.index.genere);
        if age > jours.saturating_mul(86_400) {
            return Err(format!("son index a {} jours. À 30, plus aucun plugin ne s'installe", age / 86_400));
        }
        if age < -86_400 {
            return Err("son index est daté du futur".to_owned());
        }
    }
    Ok(())
}

// MARK: - Les modules que l'index cite

/// Chaque module cité est servi, avec son empreinte. Un retrait ne passe pas par ici : il n'attend rien.
///
/// # Errors
/// Un module manque : cet index enverrait les gens vers rien.
pub fn presence(index: &Index, t: &dyn Telechargeur) -> Resultat<()> {
    let mut arret = Vec::new();
    for f in &index.fiches {
        let raison = match t.telecharger(&f.wasm, bornes::MODULE) {
            Ok(o) if empreinte(&o) == f.sha256 => continue,
            Ok(_) => "ses octets ne sont pas ceux de sa fiche".to_owned(),
            Err(r) => r,
        };
        arret.push(format!("{} {} : {raison}", f.id, f.version));
    }
    if arret.is_empty() {
        Ok(())
    } else {
        Err(ErreurCli::plugin(format!("L'index cite des modules absents ou changés. {}.", arret.join(" ; "))))
    }
}

// MARK: - Envoyer

/// Ce qu'on envoie. Le nom sous lequel il se range vient de son contenu, jamais de celui qui appelle.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Envoi {
    nom: String,
}

impl Envoi {
    /// Un index signé.
    ///
    /// # Errors
    /// Sa signature est fausse, ou l'app le refuserait.
    pub fn index(valeur: &[u8], cle: &[u8; 32]) -> Resultat<Self> {
        Signe::de_la_valeur(valeur, cle).map_err(|r| ErreurCli::plugin(format!("Rien n'est envoyé : {r}.")))?;
        Ok(Self { nom: NOM_INDEX.to_owned() })
    }

    /// Un module, rangé sous son empreinte.
    ///
    /// # Errors
    /// Ce n'est pas un module qui porte son manifeste.
    pub fn module(octets: &[u8]) -> Resultat<Self> {
        if archive(octets).is_some() || section_manifeste(octets).is_err() || octets.len() as u64 > bornes::MODULE {
            return Err(ErreurCli::plugin("Rien n'est envoyé : ce n'est pas un module de plugin."));
        }
        Ok(Self { nom: format!("{}.wasm", empreinte(octets)) })
    }

    /// Le nom de la valeur.
    #[must_use]
    pub fn nom(&self) -> &str {
        &self.nom
    }

    /// Écrit le fichier dans l'espace (`PUT <espace>/values/<nom>`). Le jeton va à curl par son entrée standard.
    ///
    /// # Errors
    /// Jeton ou adresse mal formés, réseau, refus de l'hébergeur : rien n'est écrit, ou rien ne le prouve.
    pub fn envoyer(&self, fichier: &Path, espace: &str, jeton: &str) -> Resultat<()> {
        let jeton = jeton.trim();
        if jeton.len() < 20 || !jeton.bytes().all(|o| o.is_ascii_alphanumeric() || b"-_.".contains(&o)) {
            return Err(ErreurCli::appel("Rien n'est envoyé : le jeton de l'espace est absent ou mal formé."));
        }
        if !dashboard_plugin::catalogue::adresse_https(espace) {
            return Err(ErreurCli::appel("Rien n'est envoyé : l'espace doit avoir une adresse https."));
        }
        let config = format!(
            "url = {}\nheader = {}\nheader = \"Content-Type: application/octet-stream\"\n",
            citer(&format!("{espace}/values/{}", self.nom)),
            citer(&format!("Authorization: Bearer {jeton}"))
        );
        let echec = |r: &str| ErreurCli::appel(format!("L'envoi de {} a échoué : {r}.", self.nom));
        let mut enfant = Command::new(curl())
            .arg("-q")
            .args(["--silent", "--show-error", "--globoff", "--proto", "=https", "--max-time", "120"])
            .args(["--write-out", "\n%{http_code}", "--upload-file"])
            .arg(fichier)
            .args(["--config", "-"])
            .env_clear()
            .env("PATH", crate::run::PATH_FIXE)
            .env("HOME", std::env::var_os("HOME").unwrap_or_default())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| echec("curl ne se lance pas"))?;
        if let Some(mut e) = enfant.stdin.take() {
            let _ = e.write_all(config.as_bytes());
        }
        let mut rendu = Vec::new();
        if let Some(s) = enfant.stdout.take() {
            let _ = s.take(REPONSE_MAX).read_to_end(&mut rendu);
        }
        let fini = enfant.wait().map_err(|_| echec("curl s'est arrêté"))?;
        if !fini.success() {
            return Err(echec("le réseau ne répond pas"));
        }
        let rendu = String::from_utf8_lossy(&rendu);
        let (corps, statut) = rendu.rsplit_once('\n').unwrap_or_default();
        let reussi = serde_json::from_str::<Value>(corps).is_ok_and(|v| v.get("success") == Some(&Value::Bool(true)));
        if statut == "200" && reussi { Ok(()) } else { Err(echec(&format!("l'hébergeur a répondu {statut}"))) }
    }
}
