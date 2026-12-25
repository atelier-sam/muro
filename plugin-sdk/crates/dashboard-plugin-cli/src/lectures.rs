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
//! 4. un jeton cité n'est cherché qu'APRÈS avoir vérifié que le site ET le protocole de la lecture sont les siens ;
//! 5. une lecture déclarée (`lecture:etats`) prend son adresse, ses en-têtes et son corps FIXE dans le manifeste : le module
//!    n'en choisit que l'identifiant. Remplie, elle n'appelle toujours aucun service ; un `POST` ne part qu'une fois par
//!    rendu (`boite`) ;
//! 6. la valeur remplie reste en ASCII imprimable, 1 024 caractères au plus (aucun retour à la ligne : pas d'en-tête
//!    glissé dans un autre).
//!
//! Deux différences, dites par `run` : les jetons viennent de l'environnement (`DASHBOARD_SECRET_<NOM>`), jamais d'un
//! argument (visible de tous les processus) ; et la lecture part par `curl` (argv, sans shell, configuration et en-têtes
//! sur son entrée standard, jamais dans ses arguments), ou d'un fichier de réponses enregistrées.

use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use dashboard_plugin::adresse::{self, AdresseReglee, Protocole};
use dashboard_plugin::cible;
use dashboard_plugin::lecture_declaree::id_demande;
use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin::reglage::{PREFIXE_JETON, SUFFIXE_ORIGINE, TypeReglage};
use dashboard_plugin::secret::{HotesSecret, Morceau, morceaux};
use dashboard_plugin::texte;
use dashboard_plugin::{LectureDeclaree, MethodeLecture};
use dashboard_plugin_hote::bornes;
use dashboard_plugin_hote::{EchecHttp, ReponseHttp};
use serde_json::Value;

use crate::dit;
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

    /// Le site d'une adresse choisie par la personne.
    fn choisi(a: &AdresseReglee) -> Site {
        Site { hote: a.hote.clone(), port: a.port }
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
    /// Les lectures que le module peut demander par leur identifiant (`lecture:etats`).
    lectures: Vec<LectureDeclaree>,
    /// Les réglages d'adresse dont le manifeste cite l'origine : le protocole par défaut y vaut aussi pour les jetons.
    origines: BTreeSet<String>,
}

/// Une lecture jugée, prête à partir.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Requete {
    /// `GET`, ou `POST` pour une lecture déclarée.
    pub methode: MethodeLecture,
    /// L'adresse, gabarits remplis.
    pub url: String,
    /// Les en-têtes remplis.
    pub entetes: Vec<(String, String)>,
    /// Le corps FIXE d'une lecture déclarée.
    pub corps: Option<String>,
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
            if let Some(s) = valeurs.get(&r.cle).and_then(|v| AdresseReglee::lire(v.trim())).map(|a| Site::choisi(&a))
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
            lectures: m.lectures.clone(),
            origines: m.reglages.iter().filter(|r| m.cite_l_origine(&r.cle)).map(|r| r.cle.clone()).collect(),
        })
    }

    /// Les sites que l'exemplaire peut lire, dans l'ordre : ceux du manifeste, puis ceux des réglages.
    #[must_use]
    pub fn sites(&self) -> &[Site] {
        &self.sites
    }

    /// Ce que le module demande, jugé et prêt à partir : une adresse à lui (`GET`, [`Garde::juger`]), ou une lecture que le
    /// manifeste déclare (`lecture:etats`), dont il ne choisit RIEN d'autre que l'identifiant.
    ///
    /// # Errors
    /// La raison du refus, en phrase (elle part au module comme `refusee`).
    pub fn demander(
        &self,
        url: &str,
        noms: &[String],
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<Requete, String> {
        let Some(id) = id_demande(url) else {
            let entetes = self.juger(url, noms, jeton)?;
            return Ok(Requete { methode: MethodeLecture::Get, url: url.to_owned(), entetes, corps: None });
        };
        let Some(l) = self.lectures.iter().find(|l| l.id == id) else {
            return Err(dit!(
                "la lecture « {} » n'est pas déclarée par le manifeste",
                "the read \"{}\" isn't declared in the manifest",
                texte::extrait(id, 40)
            ));
        };
        if !noms.is_empty() {
            return Err(dit!(
                "une lecture déclarée porte ses propres en-têtes : le module n'en nomme aucun",
                "a declared read carries its own headers: the module names none"
            ));
        }
        let url = self.remplir_adresse(&l.url)?;
        // Rejugée une fois remplie : « /api/{reglage.x}/lock/unlock » ne devient un service qu'avec la valeur du réglage.
        if cible::lecture_qui_agirait(&url, l.methode == MethodeLecture::Post).is_some() {
            return Err(dit!(
                "une lecture n'appelle pas un service (/api/services/…), et en POST n'a que /api/template sous /api/",
                "a read doesn't call a service (/api/services/…), and as a POST only has /api/template under /api/"
            ));
        }
        let (site, protocole) = self.juger_site(&url)?;
        let entetes = self.former(l.entetes.iter().map(|(n, m)| (n.as_str(), m.as_str())), &site, protocole, jeton)?;
        Ok(Requete { methode: l.methode, url, entetes, corps: l.corps_envoye() })
    }

    /// L'adresse d'une lecture déclarée, gabarits remplis (`GabaritPlugin.remplir` dans l'app) : le site ou l'origine que la
    /// personne a choisi, et toute autre valeur encodée pour cent. La FORME est jugée depuis la lecture du manifeste ; le
    /// résultat, lui, repasse par l'analyseur strict ([`Garde::juger_site`]).
    fn remplir_adresse(&self, modele: &str) -> Result<String, String> {
        let illisible = |cle: &str| {
            dit!(
                "l'adresse de cette lecture ne se forme pas (réglage « {} »)",
                "this read's address can't be built (setting \"{}\")",
                cle
            )
        };
        let mut sortie = String::new();
        let mut reste = modele;
        while let Some((devant, apres)) = reste.split_once(PREFIXE_JETON) {
            sortie.push_str(devant);
            let Some((ecrite, suite)) = apres.split_once('}') else { return Err(illisible("")) };
            let (cle, origine) = ecrite.strip_suffix(SUFFIXE_ORIGINE).map_or((ecrite, false), |c| (c, true));
            let Some(v) = self.valeurs.get(cle) else { return Err(illisible(cle)) };
            if self.types.get(cle) == Some(&TypeReglage::Adresse) {
                let Some(a) = AdresseReglee::lire(v.trim()) else { return Err(illisible(cle)) };
                sortie.push_str(&if origine { a.origine() } else { a.site() });
            } else {
                // « . » et « .. » survivent à l'encodage, et un serveur les lit comme une remontée dans le chemin.
                let dans_le_chemin = !sortie.contains(['?', '#']);
                if origine || (dans_le_chemin && v.split(['/', '\\']).any(|m| m == "." || m == "..")) {
                    return Err(illisible(cle));
                }
                encoder(v, &mut sortie);
            }
            reste = suite;
        }
        sortie.push_str(reste);
        Ok(sortie)
    }

    /// Juge une lecture `GET` du module et forme ses en-têtes. `jeton` donne la valeur d'un jeton par son nom
    /// (l'environnement pour `run`, un jeton fictif pour les réponses enregistrées) : il n'est appelé qu'après le jugement
    /// du site et du protocole.
    ///
    /// # Errors
    /// La raison du refus, en phrase (elle part au module comme `refusee`).
    pub fn juger(
        &self,
        url: &str,
        noms: &[String],
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<Vec<(String, String)>, String> {
        let (site, protocole) = self.juger_site(url)?;
        let mut choisis: BTreeMap<&str, &str> = BTreeMap::new();
        for nom in noms {
            let Some((declare, modele)) = self.entetes.iter().find(|(d, _)| d.eq_ignore_ascii_case(nom)) else {
                return Err(dit!(
                    "l'en-tête « {nom} » n'est pas déclaré par le manifeste",
                    "the header \"{nom}\" isn't declared in the manifest"
                ));
            };
            choisis.insert(declare.as_str(), modele.as_str());
        }
        self.former(choisis.into_iter(), &site, protocole, jeton)
    }

    /// Le site et le protocole d'une adresse complète, si l'exemplaire a le droit de la joindre.
    fn juger_site(&self, url: &str) -> Result<(Site, Protocole), String> {
        let Some(a) = adresse::analyser(url).filter(|a| a.schema == "http" || a.schema == "https") else {
            return Err(dit!(
                "adresse refusée : http ou https seulement, sans identifiant ni ambiguïté",
                "address refused: http or https only, without credentials"
            ));
        };
        let protocole = if a.schema == "https" { Protocole::Https } else { Protocole::Http };
        let site = Site { hote: a.hote, port: a.port };
        if !self.sites.contains(&site) {
            return Err(dit!(
                "le site « {} » n'est ni déclaré par le manifeste ni choisi dans un réglage",
                "the site \"{}\" is neither declared in the manifest nor chosen in a setting",
                site.ecriture()
            ));
        }
        Ok((site, protocole))
    }

    fn former<'a>(
        &self,
        modeles: impl Iterator<Item = (&'a str, &'a str)>,
        site: &Site,
        protocole: Protocole,
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<Vec<(String, String)>, String> {
        modeles.map(|(nom, modele)| Ok((nom.to_owned(), self.remplir(nom, modele, site, protocole, jeton)?))).collect()
    }

    /// Les sites d'un jeton, chacun avec le protocole sous lequel la personne l'y a donné (`JetonsPlugin.sites`) : `None`
    /// quand personne ne l'a dit (un site du manifeste, une adresse sans protocole dont le manifeste ne lit pas l'origine).
    fn sites_du_jeton(&self, hotes: &HotesSecret) -> Vec<(Site, Option<Protocole>)> {
        match hotes {
            HotesSecret::Liste(l) => l.iter().filter_map(|h| Site::depuis(h)).map(|s| (s, None)).collect(),
            HotesSecret::Adresse(r) => self
                .valeurs
                .get(r)
                .and_then(|v| AdresseReglee::lire(v.trim()))
                .map(|a| (Site::choisi(&a), a.ecrit.or_else(|| self.origines.contains(r).then(|| a.protocole()))))
                .into_iter()
                .collect(),
        }
    }

    fn remplir(
        &self,
        nom: &str,
        modele: &str,
        site: &Site,
        protocole: Protocole,
        jeton: &dyn Fn(&str) -> Option<String>,
    ) -> Result<String, String> {
        let illisible = || dit!("l'en-tête « {nom} » ne se forme pas", "the header \"{nom}\" can't be built");
        let Ok(parties) = morceaux(modele).collect::<Result<Vec<Morceau<'_>>, _>>() else { return Err(illisible()) };
        let mut valeur = String::new();
        for p in parties {
            match p {
                Morceau::Texte(t) => valeur.push_str(t),
                Morceau::Valeur(_) | Morceau::Element => return Err(illisible()),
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
                    let Some((_, accorde)) =
                        self.sites_du_jeton(&s.hotes).into_iter().find(|(permis, _)| permis == site)
                    else {
                        return Err(dit!(
                            "le jeton « {} » ne part pas vers « {} »",
                            "the secret \"{}\" isn't sent to \"{}\"",
                            s.libelle,
                            site.ecriture()
                        ));
                    };
                    // Le protocole ensuite : un jeton donné en https ne part jamais en http.
                    if let Some(a) = accorde.filter(|a| *a != protocole) {
                        return Err(dit!(
                            "le jeton « {} » est donné pour « {}:// » : il ne part pas en « {}:// »",
                            "the secret \"{}\" is given for \"{}://\": it isn't sent over \"{}://\"",
                            s.libelle,
                            a.as_str(),
                            protocole.as_str()
                        ));
                    }
                    let Some(v) = jeton(&s.nom).filter(|v| !v.is_empty()) else {
                        return Err(dit!(
                            "le jeton « {} » n'est pas posé : {PREFIXE_SECRET}{}",
                            "the secret \"{}\" isn't set: {PREFIXE_SECRET}{} (never read by the MCP server)",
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

/// Pourcentage-encode en UTF-8 (`GabaritPlugin.encoder`) : seuls `A-Z a-z 0-9 - . _ ~` restent tels quels.
fn encoder(texte: &str, sortie: &mut String) {
    use std::fmt::Write as _;
    for o in texte.bytes() {
        if o.is_ascii_alphanumeric() || matches!(o, b'-' | b'.' | b'_' | b'~') {
            sortie.push(char::from(o));
        } else {
            // Écrire dans une String n'échoue jamais.
            let _ = write!(sortie, "%{o:02X}");
        }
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

/// Ce que `curl` lit sur son entrée standard : l'adresse, la méthode, le corps et les en-têtes, rien dans ses arguments.
fn configuration_curl(r: &Requete) -> String {
    let mut config = format!("url = {}\n", citer(&r.url));
    if r.methode == MethodeLecture::Post {
        // `data-raw` : un corps qui commence par « @ » ne désigne pas un fichier. Sans corps, une longueur de zéro.
        config.push_str(&format!("request = \"POST\"\ndata-raw = {}\n", citer(r.corps.as_deref().unwrap_or(""))));
        // Sans corps, le type que curl ajouterait de lui-même est retiré.
        let type_ = if r.corps.is_some() { "Content-Type: application/json" } else { "Content-Type:" };
        config.push_str(&format!("header = {}\n", citer(type_)));
    }
    for (nom, valeur) in &r.entetes {
        config.push_str(&format!("header = {}\n", citer(&format!("{nom}: {valeur}"))));
    }
    config
}

/// Une lecture par `curl`, aux règles de la boîte : `http`/`https` seulement, AUCUNE redirection suivie, aucun cookie, aucun
/// fichier de configuration de l'auteur (`-q`), environnement réduit à PATH et HOME, 1 Mo de corps, `attente` au plus.
/// L'adresse et les en-têtes passent sur l'entrée standard de curl (`--config -`) : un jeton n'est jamais un argument,
/// donc jamais visible par `ps`.
pub fn lire_par_curl(requete: &Requete, attente: Duration) -> Result<ReponseHttp, EchecHttp> {
    let dossier = Temporaire::nouveau().map_err(|e| EchecHttp::Injoignable(format!("dossier temporaire : {e}")))?;
    let fichier_entetes = dossier.chemin.join("entetes");
    let fichier_corps = dossier.chemin.join("corps");
    let config = configuration_curl(requete);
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
        // Une vingtaine de Ko au plus (un corps fixe de 8 Ko, échappé) : sous la capacité d'un tube, l'écriture ne bloque pas.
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

    /// Un module dont la lecture cite l'origine de `serveur` ; `serveur` vaut ce que la personne a tapé.
    fn garde_a_lecture(serveur: &str) -> Garde {
        let m = manifeste(
            r#"{"type":"wasm","module":"plugin.wasm","entetes":{"Authorization":"Bearer {secret.jeton}"}}"#,
            r#","reglages":[{"cle":"serveur","type":"adresse","libelle":"Serveur","requis":true},
                            {"cle":"piece","type":"texte","libelle":"Pièce"}],
               "secrets":[{"nom":"jeton","libelle":"Jeton HA","hotes":"adresse:serveur"}],
               "lectures":[{"id":"etats","methode":"POST","url":"{reglage.serveur.origine}/api/template?p={reglage.piece}",
                            "corps":{"template":"{{ \"é\" }}\n"},"entetes":{"Authorization":"Bearer {secret.jeton}"}}]"#,
        );
        match Garde::nouvelle(&m, valeurs(&[("serveur", serveur), ("piece", "a b&c")])) {
            Ok(g) => g,
            Err(e) => unreachable!("{}", e.message),
        }
    }

    #[test]
    fn une_lecture_declaree_vient_entierement_du_manifeste() {
        let g = garde_a_lecture("https://HA.exemple.fr");
        assert_eq!(
            g.demander("lecture:etats", &[], &jeton),
            Ok(Requete {
                methode: MethodeLecture::Post,
                url: "https://ha.exemple.fr/api/template?p=a%20b%26c".to_owned(),
                entetes: vec![("Authorization".to_owned(), "Bearer jeton-fictif-0123".to_owned())],
                corps: Some(r#"{"template":"{{ \"é\" }}\u000a"}"#.to_owned()),
            })
        );
        // Rien d'autre que l'identifiant : ni un nom inconnu, ni un en-tête de plus, ni une autre casse.
        for (url, noms) in [
            ("lecture:autre", vec![]),
            ("lecture:", vec![]),
            ("lecture:etats?x=1", vec![]),
            ("LECTURE:etats", vec![]),
            ("lecture:etats", vec!["authorization".to_owned()]),
        ] {
            assert!(g.demander(url, &noms, &|_| unreachable!("aucun jeton n'est lu")).is_err(), "« {url} » {noms:?}");
        }
    }

    #[test]
    fn un_jeton_donne_en_https_ne_part_pas_en_http() {
        let espion = |_: &str| -> Option<String> { unreachable!("aucun jeton ne devait être lu") };
        let noms = ["authorization".to_owned()];
        // Écrit en https : le GET du module vers le même site en clair est refusé, sans lire le jeton.
        let g = garde_a_lecture("https://ha.exemple.fr");
        let r = g.juger("http://ha.exemple.fr/api", &noms, &espion);
        assert!(matches!(&r, Err(m) if m.contains("https://") && m.contains("ne part pas")), "{r:?}");
        assert!(g.juger("https://ha.exemple.fr/api", &noms, &jeton).is_ok(), "témoin positif");
        // Rien d'écrit, mais le manifeste lit l'origine : le défaut (https pour un site public) vaut aussi pour le jeton.
        assert!(garde_a_lecture("ha.exemple.fr").juger("http://ha.exemple.fr/api", &noms, &espion).is_err());
        // Dans l'autre sens aussi : ce qui part est ce que la personne a écrit.
        assert!(garde_a_lecture("http://ha.exemple.fr").juger("https://ha.exemple.fr/api", &noms, &espion).is_err());
        // Un manifeste d'avant, sans protocole écrit : comme avant.
        assert!(garde().juger("https://ha.local:8123/", &noms, &jeton).is_ok());
    }

    #[test]
    fn curl_recoit_le_corps_echappe_et_le_type_json() {
        let r = Requete {
            methode: MethodeLecture::Post,
            url: "https://ha.exemple.fr/".to_owned(),
            entetes: vec![("Authorization".to_owned(), "Bearer x".to_owned())],
            corps: Some(r#"{"a":"\u000a"}"#.to_owned()),
        };
        assert_eq!(
            configuration_curl(&r),
            "url = \"https://ha.exemple.fr/\"\nrequest = \"POST\"\ndata-raw = \"{\\\"a\\\":\\\"\\\\u000a\\\"}\"\n\
             header = \"Content-Type: application/json\"\nheader = \"Authorization: Bearer x\"\n"
        );
        let lecture = Requete { methode: MethodeLecture::Get, corps: None, entetes: vec![], ..r };
        assert_eq!(configuration_curl(&lecture), "url = \"https://ha.exemple.fr/\"\n");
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
