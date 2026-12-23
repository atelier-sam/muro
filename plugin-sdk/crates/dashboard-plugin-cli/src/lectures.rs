//! Les lectures d'un plugin `wasm` quand c'est le KIT qui le rend (`dashboard-plugin run`) : les règles de l'app, pas un
//! raccourci.
//!
//! Dans le Dashboard, une lecture du module devient une ligne vers l'application, qui la juge (`adresseDeBoite`), forme
//! les en-têtes nommés (`JetonsPlugin.entetes(nommes:)`) et l'envoie. Ici, c'est ce module qui juge et forme, par les
//! MÊMES règles, dans le même ordre :
//!
//! 1. l'adresse se lit sans ambiguïté (`adresse::analyser`), en `http` ou `https` ;
//! 2. son site (hôte ET port, comparés exactement) est l'un de ceux du manifeste (`hotes`) ou un site qu'une valeur de
//!    réglage de type adresse désigne ;
//! 3. chaque en-tête NOMMÉ est déclaré par le manifeste (sans casse), sinon la lecture entière est refusée ;
//! 4. un jeton cité n'est cherché qu'APRÈS avoir vérifié que le site de la lecture est l'un des siens ;
//! 5. la valeur remplie reste en ASCII imprimable, 1 024 caractères au plus (aucun retour à la ligne : pas d'en-tête
//!    glissé dans un autre).
//!
//! Deux différences, dites par `run` : les jetons viennent de l'environnement (`DASHBOARD_SECRET_<NOM>`), jamais d'un
//! argument (visible de tous les processus) ; et la lecture part par `curl` (argv, sans shell, configuration et en-têtes
//! sur son entrée standard, jamais dans ses arguments), ou d'un fichier de réponses enregistrées.

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use dashboard_plugin::adresse;
use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin::reglage::TypeReglage;
use dashboard_plugin::secret::{HotesSecret, Morceau, morceaux};
use dashboard_plugin_hote::bornes;
use dashboard_plugin_hote::{EchecHttp, ReponseHttp};
use serde_json::Value;

use crate::erreur::{ErreurCli, Resultat};

/// Le préfixe des variables d'environnement qui portent les jetons : `DASHBOARD_SECRET_HA_TOKEN` pour le jeton `ha_token`.
pub const PREFIXE_SECRET: &str = "DASHBOARD_SECRET_";
/// Ce qu'une lecture attend au plus (la session des sondes de l'app : 10 s), jamais au-delà de la fin du rendu.
pub const ATTENTE: Duration = Duration::from_secs(10);
/// Le plus long qu'une valeur d'en-tête remplie peut être (`SecretPlugin.borneValeurRemplie`).
const BORNE_VALEUR_REMPLIE: usize = 1024;
/// Le plus long qu'un jeton peut être (`SecretPlugin.borneValeur`).
const BORNE_JETON: usize = 512;

/// Un site permis : hôte en minuscules, port écrit ou non. Comparé EXACTEMENT, comme `HoteAutorise` dans l'app :
/// `nas.local` ne permet pas `nas.local:8123`.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Site {
    hote: String,
    port: Option<u16>,
}

impl Site {
    fn depuis(brut: &str) -> Option<Site> {
        adresse::normaliser_site(brut.trim()).map(|(hote, port)| Site { hote, port })
    }

    /// `site` ou `site:port`.
    #[must_use]
    pub fn ecriture(&self) -> String {
        self.port.map_or_else(|| self.hote.clone(), |p| format!("{}:{p}", self.hote))
    }
}

/// Ce qu'un exemplaire a le droit de lire, et avec quoi : tiré du manifeste et des valeurs de CET exemplaire.
#[derive(Debug, Clone)]
pub struct Garde {
    sites: Vec<Site>,
    entetes: BTreeMap<String, String>,
    /// Les valeurs effectives des réglages (saisie, sinon défaut), en texte.
    valeurs: BTreeMap<String, String>,
    types: BTreeMap<String, TypeReglage>,
    secrets: Vec<dashboard_plugin::Secret>,
}

impl Garde {
    /// La garde d'un plugin `wasm`. `valeurs` : les réglages effectifs de l'exemplaire, en texte.
    ///
    /// # Errors
    /// Le manifeste n'est pas un plugin `wasm`.
    pub fn nouvelle(m: &Manifeste, valeurs: BTreeMap<String, String>) -> Resultat<Garde> {
        let Transport::Wasm { hotes, entetes, .. } = &m.transport else {
            return Err(ErreurCli::appel("Ce plugin n'est pas un module WebAssembly."));
        };
        let mut sites: Vec<Site> = hotes.iter().filter_map(|h| Site::depuis(h)).collect();
        for r in m.reglages.iter().filter(|r| r.type_ == TypeReglage::Adresse) {
            if let Some(s) = valeurs.get(&r.cle).and_then(|v| Site::depuis(v))
                && !sites.contains(&s)
            {
                sites.push(s);
            }
        }
        Ok(Garde {
            sites,
            entetes: entetes.clone(),
            valeurs,
            types: m.reglages.iter().map(|r| (r.cle.clone(), r.type_)).collect(),
            secrets: m.secrets.clone(),
        })
    }

    /// Les sites que l'exemplaire peut lire, dans l'ordre : ceux du manifeste, puis ceux des réglages.
    #[must_use]
    pub fn sites(&self) -> &[Site] {
        &self.sites
    }

    /// Juge une lecture et forme ses en-têtes. `jeton` donne la valeur d'un jeton par son nom (l'environnement pour
    /// `run`, un jeton fictif pour les réponses enregistrées) : il n'est appelé qu'après le jugement du site.
    ///
    /// # Errors
    /// La raison du refus, en phrase (elle part au module comme `refusee`).
    pub fn juger(
        &self,
        url: &str,
        noms: &[String],
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<Vec<(String, String)>, String> {
        let Some(a) = adresse::analyser(url).filter(|a| a.schema == "http" || a.schema == "https") else {
            return Err("adresse refusée : http ou https seulement, sans identifiant ni ambiguïté".to_owned());
        };
        let site = Site { hote: a.hote, port: a.port };
        if !self.sites.contains(&site) {
            return Err(format!(
                "le site « {} » n'est ni déclaré par le manifeste ni choisi dans un réglage",
                site.ecriture()
            ));
        }
        let mut choisis: BTreeMap<&str, &str> = BTreeMap::new();
        for nom in noms {
            let Some((declare, modele)) = self.entetes.iter().find(|(d, _)| d.eq_ignore_ascii_case(nom)) else {
                return Err(format!("l'en-tête « {nom} » n'est pas déclaré par le manifeste"));
            };
            choisis.insert(declare.as_str(), modele.as_str());
        }
        let mut sortie = Vec::with_capacity(choisis.len());
        for (nom, modele) in choisis {
            sortie.push((nom.to_owned(), self.remplir(nom, modele, &site, jeton)?));
        }
        Ok(sortie)
    }

    fn remplir(
        &self,
        nom: &str,
        modele: &str,
        site: &Site,
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<String, String> {
        let illisible = || format!("l'en-tête « {nom} » ne se forme pas");
        let Ok(parties) = morceaux(modele).collect::<Result<Vec<Morceau<'_>>, _>>() else { return Err(illisible()) };
        let mut valeur = String::new();
        for p in parties {
            match p {
                Morceau::Texte(t) => valeur.push_str(t),
                Morceau::Valeur(_) => return Err(illisible()),
                Morceau::Reglage(cle) => {
                    // Une adresse ne se cite pas dans un en-tête (le manifeste le refuse déjà) ; une valeur absente ne
                    // forme rien.
                    let est_adresse = self.types.get(cle) == Some(&TypeReglage::Adresse);
                    match self.valeurs.get(cle) {
                        Some(v) if !est_adresse => valeur.push_str(v),
                        _ => return Err(illisible()),
                    }
                }
                Morceau::Secret(cle) => {
                    let Some(s) = self.secrets.iter().find(|s| s.nom == cle) else { return Err(illisible()) };
                    // Le site d'abord : une lecture vers un autre site ne touche pas aux jetons.
                    let permis: Vec<Site> = match &s.hotes {
                        HotesSecret::Liste(l) => l.iter().filter_map(|h| Site::depuis(h)).collect(),
                        HotesSecret::Adresse(r) => {
                            self.valeurs.get(r).and_then(|v| Site::depuis(v)).into_iter().collect()
                        }
                    };
                    if !permis.contains(site) {
                        return Err(format!("le jeton « {} » ne part pas vers « {} »", s.libelle, site.ecriture()));
                    }
                    let Some(v) = jeton(&s.nom).filter(|v| !v.is_empty()) else {
                        return Err(format!(
                            "le jeton « {} » n'est pas posé : {PREFIXE_SECRET}{}",
                            s.libelle,
                            s.nom.to_ascii_uppercase()
                        ));
                    };
                    let valable =
                        v.chars().count() <= BORNE_JETON && v.chars().all(|c| ('\u{21}'..='\u{7e}').contains(&c));
                    if !valable {
                        return Err(format!(
                            "le jeton « {} » n'est pas un jeton (ASCII imprimable, sans blanc)",
                            s.libelle
                        ));
                    }
                    valeur.push_str(&v);
                }
            }
        }
        let imprimable = valeur.chars().all(|c| ('\u{20}'..='\u{7e}').contains(&c));
        if valeur.is_empty() || valeur.chars().count() > BORNE_VALEUR_REMPLIE || !imprimable {
            return Err(illisible());
        }
        Ok(valeur)
    }
}

/// Un jeton lu dans l'environnement de `run` : `DASHBOARD_SECRET_<NOM>`.
#[must_use]
pub fn jeton_de_l_environnement(nom: &str) -> Option<String> {
    std::env::var(format!("{PREFIXE_SECRET}{}", nom.to_ascii_uppercase())).ok()
}

// MARK: - D'où viennent les réponses

/// Une réponse enregistrée : ce qu'un site a répondu, ou comment la lecture a échoué.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Enregistree {
    /// Une réponse.
    Reponse(ReponseHttp),
    /// Un échec de la lecture (`injoignable`, `delai-depasse`, `trop-grosse`, `redirection`).
    Echec(EchecHttp),
}

/// Le fichier de réponses enregistrées de `run --reponses` :
///
/// ```json
/// {"lectures": [
///   {"url": "http://ha.local:8123/api/states/light.salon", "statut": 200,
///    "entetes": {"content-type": "application/json"}, "corps_fichier": "salon.json"},
///   {"url": "http://ha.local:8123/api/states/sensor.cave", "echec": "injoignable"}
/// ]}
/// ```
///
/// `corps` (un texte) ou `corps_fichier` (un fichier à côté de celui-ci) ; une adresse que le fichier ne connaît pas
/// est refusée en le disant. Les réponses passent la même garde que les vraies : un site non déclaré reste refusé.
pub fn lire_enregistrees(chemin: &Path) -> Resultat<BTreeMap<String, Enregistree>> {
    let octets = std::fs::read(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
    let illisible =
        |quoi: String| ErreurCli::appel(format!("Réponses enregistrées « {} » : {quoi}.", chemin.display()));
    let racine: Value = serde_json::from_slice(&octets).map_err(|e| illisible(format!("JSON illisible ({e})")))?;
    let Some(lectures) = racine.get("lectures").and_then(Value::as_array) else {
        return Err(illisible("il faut un tableau « lectures »".to_owned()));
    };
    let dossier = chemin.parent().map_or_else(|| PathBuf::from("."), Path::to_path_buf);
    let mut table = BTreeMap::new();
    for (i, l) in lectures.iter().enumerate() {
        let n = i + 1;
        let Some(url) = l.get("url").and_then(Value::as_str) else {
            return Err(illisible(format!("la lecture {n} n'a pas d'« url »")));
        };
        let issue = if let Some(echec) = l.get("echec").and_then(Value::as_str) {
            Enregistree::Echec(match echec {
                "injoignable" => EchecHttp::Injoignable("réponse enregistrée".to_owned()),
                "delai-depasse" => EchecHttp::DelaiDepasse,
                "trop-grosse" => EchecHttp::TropGrosse,
                "redirection" => EchecHttp::Redirection(302),
                autre => return Err(illisible(format!("lecture {n} : échec « {autre} » inconnu"))),
            })
        } else {
            let statut = l.get("statut").and_then(Value::as_u64).and_then(|s| u16::try_from(s).ok());
            let Some(statut) = statut.filter(|s| (100..=599).contains(s)) else {
                return Err(illisible(format!("lecture {n} : « statut » de 100 à 599, ou « echec »")));
            };
            let corps = match (l.get("corps").and_then(Value::as_str), l.get("corps_fichier").and_then(Value::as_str)) {
                (Some(c), None) => c.as_bytes().to_vec(),
                (None, Some(f)) => {
                    let p = dossier.join(f);
                    std::fs::read(&p).map_err(|e| ErreurCli::lecture(&p, &e))?
                }
                (None, None) => Vec::new(),
                (Some(_), Some(_)) => return Err(illisible(format!("lecture {n} : « corps » OU « corps_fichier »"))),
            };
            let entetes = l
                .get("entetes")
                .and_then(Value::as_object)
                .map(|o| {
                    o.iter().filter_map(|(k, v)| v.as_str().map(|v| (k.to_ascii_lowercase(), v.to_owned()))).collect()
                })
                .unwrap_or_default();
            Enregistree::Reponse(ReponseHttp { statut, entetes, corps })
        };
        table.insert(url.to_owned(), issue);
    }
    Ok(table)
}

/// Rend ce qu'une réponse ENREGISTRÉE donne au module, par les règles d'une vraie lecture : le corps au-delà de 1 Mo
/// est trop gros, une redirection n'est jamais suivie, `set-cookie` n'arrive pas, 32 en-têtes au plus.
pub fn servir_enregistree(e: &Enregistree) -> Result<ReponseHttp, EchecHttp> {
    match e {
        Enregistree::Echec(x) => Err(x.clone()),
        Enregistree::Reponse(r) => finir(r.statut, r.entetes.clone(), r.corps.clone()),
    }
}

fn finir(statut: u16, entetes: Vec<(String, String)>, corps: Vec<u8>) -> Result<ReponseHttp, EchecHttp> {
    if (300..400).contains(&statut) {
        return Err(EchecHttp::Redirection(statut));
    }
    if corps.len() > bornes::CORPS {
        return Err(EchecHttp::TropGrosse);
    }
    let entetes = entetes.into_iter().filter(|(n, _)| n != "set-cookie").take(bornes::ENTETES_REPONSE).collect();
    Ok(ReponseHttp { statut, entetes, corps })
}

// MARK: - La vraie lecture, par curl

/// Le programme `curl` : celui du système, jamais un `curl` trouvé dans le PATH de l'auteur.
pub(crate) fn curl() -> &'static str {
    if Path::new("/usr/bin/curl").exists() { "/usr/bin/curl" } else { "curl" }
}

/// Une chaîne dans la syntaxe de configuration de curl : entre guillemets, `\` et `"` échappés. Les valeurs ont déjà été
/// jugées en ASCII imprimable : rien d'autre à échapper.
pub(crate) fn citer(s: &str) -> String {
    let mut c = String::with_capacity(s.len() + 2);
    c.push('"');
    for ch in s.chars() {
        if ch == '\\' || ch == '"' {
            c.push('\\');
        }
        c.push(ch);
    }
    c.push('"');
    c
}

/// Un GET par `curl`, aux règles de la boîte : `http`/`https` seulement, AUCUNE redirection suivie, aucun cookie, aucun
/// fichier de configuration de l'auteur (`-q`), environnement réduit à PATH et HOME, 1 Mo de corps, `attente` au plus.
/// L'adresse et les en-têtes passent sur l'entrée standard de curl (`--config -`) : un jeton n'est jamais un argument,
/// donc jamais visible par `ps`.
pub fn lire_par_curl(url: &str, entetes: &[(String, String)], attente: Duration) -> Result<ReponseHttp, EchecHttp> {
    let dossier = Temporaire::nouveau().map_err(|e| EchecHttp::Injoignable(format!("dossier temporaire : {e}")))?;
    let fichier_entetes = dossier.chemin.join("entetes");
    let fichier_corps = dossier.chemin.join("corps");
    let mut config = format!("url = {}\n", citer(url));
    for (nom, valeur) in entetes {
        config.push_str(&format!("header = {}\n", citer(&format!("{nom}: {valeur}"))));
    }
    let secondes = format!("{:.3}", attente.as_secs_f64().max(0.001));
    let enfant = Command::new(curl())
        .arg("-q")
        .args(["--silent", "--show-error", "--globoff", "--proto", "=http,https", "--max-redirs", "0"])
        .args(["--max-time", &secondes, "--max-filesize", &bornes::CORPS.to_string()])
        .arg("--dump-header")
        .arg(&fichier_entetes)
        .arg("--output")
        .arg(&fichier_corps)
        .args(["--config", "-"])
        .env_clear()
        .env("PATH", crate::run::PATH_FIXE)
        .env("HOME", std::env::var_os("HOME").unwrap_or_default())
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn();
    let mut enfant = enfant.map_err(|e| EchecHttp::Injoignable(format!("curl ne se lance pas : {e}")))?;
    if let Some(mut entree) = enfant.stdin.take() {
        // Quelques centaines d'octets : sous la capacité d'un tube, l'écriture ne bloque pas.
        let _ = entree.write_all(config.as_bytes());
    }
    let mut erreur = String::new();
    if let Some(mut e) = enfant.stderr.take() {
        let _ = e.by_ref().take(16 * 1024).read_to_string(&mut erreur);
    }
    let statut = enfant.wait().map_err(|e| EchecHttp::Injoignable(format!("curl : {e}")))?;
    match statut.code() {
        Some(0) => {}
        Some(28) => return Err(EchecHttp::DelaiDepasse),
        Some(63) => return Err(EchecHttp::TropGrosse),
        _ => {
            let raison = erreur.lines().next().unwrap_or("raison inconnue").trim_start_matches("curl: ").to_owned();
            return Err(EchecHttp::Injoignable(raison.chars().take(bornes::LIGNE_JOURNAL).collect()));
        }
    }
    let brut = std::fs::read(&fichier_entetes).unwrap_or_default();
    let (statut, entetes) =
        lire_entetes(&brut).ok_or_else(|| EchecHttp::Injoignable("réponse sans statut".to_owned()))?;
    let corps = std::fs::read(&fichier_corps).unwrap_or_default();
    finir(statut, entetes, corps)
}

/// La ligne de statut et les en-têtes du DERNIER bloc écrit par `--dump-header` (un `100 Continue` le précède parfois).
fn lire_entetes(brut: &[u8]) -> Option<(u16, Vec<(String, String)>)> {
    let texte = String::from_utf8_lossy(brut);
    let mut dernier: Option<(u16, Vec<(String, String)>)> = None;
    for ligne in texte.split("\r\n").flat_map(|l| l.split('\n')) {
        if ligne.starts_with("HTTP/") {
            let statut = ligne.split_whitespace().nth(1).and_then(|s| s.parse::<u16>().ok())?;
            dernier = Some((statut, Vec::new()));
        } else if let (Some((_, entetes)), Some((nom, valeur))) = (dernier.as_mut(), ligne.split_once(':')) {
            entetes.push((nom.trim().to_ascii_lowercase(), valeur.trim().to_owned()));
        }
    }
    dernier
}

/// Un dossier temporaire à nous, retiré à la fin de la lecture.
pub(crate) struct Temporaire {
    pub(crate) chemin: PathBuf,
}

impl Temporaire {
    pub(crate) fn nouveau() -> std::io::Result<Temporaire> {
        use std::sync::atomic::{AtomicU64, Ordering};
        static COMPTEUR: AtomicU64 = AtomicU64::new(0);
        let n = COMPTEUR.fetch_add(1, Ordering::Relaxed);
        let chemin = std::env::temp_dir().join(format!("dashboard-plugin-lecture-{}-{n}", std::process::id()));
        std::fs::create_dir(&chemin)?;
        Ok(Temporaire { chemin })
    }
}

impl Drop for Temporaire {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.chemin);
    }
}

/// Le temps qui reste avant `echeance`, plafonné à `ATTENTE`.
#[must_use]
pub fn attente_jusqu_a(echeance: Instant) -> Duration {
    echeance.saturating_duration_since(Instant::now()).min(ATTENTE)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn manifeste(transport: &str, reste: &str) -> Manifeste {
        let brut = format!(
            r#"{{"schema":2,"id":"essai","nom":"Essai","version":"1.0.0","composant":"text","formes":["medium"],
               "transport":{transport}{reste}}}"#
        );
        match Manifeste::depuis_json(brut.as_bytes()) {
            Ok(m) => m,
            Err(e) => unreachable!("manifeste d'essai refusé : {e:?}\n{brut}"),
        }
    }

    fn ha() -> Manifeste {
        manifeste(
            r#"{"type":"wasm","module":"plugin.wasm","hotes":["api.exemple.fr"],
                "entetes":{"Authorization":"Bearer {secret.jeton}","Accept-Language":"{reglage.langue}"}}"#,
            r#","reglages":[{"cle":"serveur","type":"adresse","libelle":"Serveur","requis":true},
                            {"cle":"langue","type":"texte","libelle":"Langue","defaut":"fr"}],
               "secrets":[{"nom":"jeton","libelle":"Jeton HA","hotes":"adresse:serveur"}]"#,
        )
    }

    fn valeurs(paires: &[(&str, &str)]) -> BTreeMap<String, String> {
        paires.iter().map(|(k, v)| ((*k).to_owned(), (*v).to_owned())).collect()
    }

    fn garde() -> Garde {
        match Garde::nouvelle(&ha(), valeurs(&[("serveur", " HA.local:8123 "), ("langue", "fr")])) {
            Ok(g) => g,
            Err(e) => unreachable!("{}", e.message),
        }
    }

    fn jeton(nom: &str) -> Option<String> {
        (nom == "jeton").then(|| "jeton-fictif-0123".to_owned())
    }

    #[test]
    fn les_sites_sont_ceux_du_manifeste_puis_ceux_des_reglages() {
        let ecrits: Vec<String> = garde().sites().iter().map(Site::ecriture).collect();
        assert_eq!(ecrits, ["api.exemple.fr", "ha.local:8123"]);
    }

    #[test]
    fn une_lecture_declaree_passe_avec_ses_entetes_nommes() {
        let g = garde();
        let r = g.juger("http://ha.local:8123/api/states/light.salon", &["AUTHORIZATION".to_owned()], &jeton);
        assert_eq!(r, Ok(vec![("Authorization".to_owned(), "Bearer jeton-fictif-0123".to_owned())]));
        let r = g.juger("https://api.exemple.fr/x", &["accept-language".to_owned()], &jeton);
        assert_eq!(r, Ok(vec![("Accept-Language".to_owned(), "fr".to_owned())]));
        assert_eq!(g.juger("https://api.exemple.fr/x", &[], &jeton), Ok(vec![]));
    }

    #[test]
    fn un_site_hors_liste_est_refuse_le_port_compte() {
        let g = garde();
        for url in [
            "http://ha.local/api",
            "http://ha.local:8124/api",
            "http://nas.local:8123/",
            "http://api.exemple.fr.evil.fr/",
            "https://evil.fr/?u=api.exemple.fr",
            "http://user@ha.local:8123/",
        ] {
            assert!(g.juger(url, &[], &jeton).is_err(), "« {url} » devait être refusée");
        }
        for url in ["file:///etc/passwd", "ftp://api.exemple.fr/", "api.exemple.fr/x", "ws://api.exemple.fr/"] {
            let Err(raison) = g.juger(url, &[], &jeton) else { unreachable!("« {url} » devait être refusée") };
            assert!(raison.contains("http ou https"), "{raison}");
        }
    }

    #[test]
    fn un_entete_non_declare_refuse_toute_la_lecture() {
        let g = garde();
        let r = g.juger("https://api.exemple.fr/x", &["accept-language".to_owned(), "cookie".to_owned()], &jeton);
        assert_eq!(r, Err("l'en-tête « cookie » n'est pas déclaré par le manifeste".to_owned()));
    }

    #[test]
    fn le_jeton_ne_part_que_vers_ses_sites_et_n_est_lu_qu_apres() {
        let g = garde();
        let lu = std::cell::Cell::new(false);
        let espion = |nom: &str| {
            lu.set(true);
            jeton(nom)
        };
        // Site déclaré par le manifeste, mais pas l'un des sites du jeton (adresse:serveur) : refusé, jeton jamais lu.
        let r = g.juger("https://api.exemple.fr/x", &["authorization".to_owned()], &espion);
        assert!(matches!(&r, Err(m) if m.contains("ne part pas vers") && m.contains("api.exemple.fr")), "{r:?}");
        assert!(!lu.get(), "le jeton ne devait pas être cherché");
        // Contrôle positif : vers le serveur, il est lu.
        assert!(g.juger("http://ha.local:8123/", &["authorization".to_owned()], &espion).is_ok());
        assert!(lu.get());
    }

    #[test]
    fn un_jeton_absent_ou_illisible_est_dit_sans_sa_valeur() {
        let g = garde();
        let r = g.juger("http://ha.local:8123/", &["authorization".to_owned()], &|_| None);
        assert_eq!(r, Err("le jeton « Jeton HA » n'est pas posé : DASHBOARD_SECRET_JETON".to_owned()));
        for mauvais in ["avec blanc", "fin\r\nX-Injecte: 1", "é"] {
            let r = g.juger("http://ha.local:8123/", &["authorization".to_owned()], &|_| Some(mauvais.to_owned()));
            let Err(m) = r else { unreachable!("« {mauvais} » devait être refusé") };
            assert!(!m.contains(mauvais), "la phrase ne recopie jamais le jeton : {m}");
        }
    }

    #[test]
    fn un_reglage_cite_absent_ne_forme_pas_l_entete() {
        let Ok(g) = Garde::nouvelle(&ha(), valeurs(&[("serveur", "ha.local:8123")])) else { unreachable!() };
        let r = g.juger("https://api.exemple.fr/x", &["accept-language".to_owned()], &jeton);
        assert_eq!(r, Err("l'en-tête « Accept-Language » ne se forme pas".to_owned()));
    }

    #[test]
    fn un_plugin_qui_n_est_pas_wasm_n_a_pas_de_garde() {
        let m = manifeste(r#"{"type":"file","chemin":"/tmp/x.json"}"#, "");
        assert!(Garde::nouvelle(&m, BTreeMap::new()).is_err());
    }

    #[test]
    fn une_reponse_enregistree_suit_les_regles_d_une_vraie() {
        let r = |statut, corps: Vec<u8>| {
            Enregistree::Reponse(ReponseHttp {
                statut,
                entetes: vec![("set-cookie".to_owned(), "a=b".to_owned()), ("etag".to_owned(), "1".to_owned())],
                corps,
            })
        };
        assert_eq!(servir_enregistree(&r(302, vec![])), Err(EchecHttp::Redirection(302)));
        assert_eq!(servir_enregistree(&r(200, vec![0; bornes::CORPS + 1])), Err(EchecHttp::TropGrosse));
        let Ok(lue) = servir_enregistree(&r(404, vec![0; bornes::CORPS])) else { unreachable!("1 Mo juste passe") };
        assert_eq!(lue.statut, 404);
        assert_eq!(lue.entetes, vec![("etag".to_owned(), "1".to_owned())], "set-cookie n'arrive jamais");
    }

    #[test]
    fn les_entetes_de_curl_se_lisent_au_dernier_bloc() {
        let brut = b"HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Type: text/xml\r\nX-Vide:\r\n\r\n";
        assert_eq!(
            lire_entetes(brut),
            Some((200, vec![("content-type".to_owned(), "text/xml".to_owned()), ("x-vide".to_owned(), String::new())]))
        );
        assert_eq!(lire_entetes(b""), None);
        assert_eq!(lire_entetes(b"HTTP/2 abc\r\n"), None);
    }

    #[test]
    fn une_valeur_citee_pour_curl_ne_sort_pas_de_ses_guillemets() {
        assert_eq!(citer(r#"a"b\c"#), r#""a\"b\\c""#);
    }
}
