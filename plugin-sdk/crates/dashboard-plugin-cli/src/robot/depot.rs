//! `catalogue depot <dossier>` : juge un dépôt récupéré AVANT le premier appel à cargo, sans rien exécuter (règles 1 à 3).
//!
//! Le dépôt ENTIER est jugé, pas seulement le dossier du plugin : cargo remonte les dossiers à la recherche de `.cargo` et d'un
//! espace de travail, et suit ses membres. Un `build.rs` ailleurs dans le dépôt est donc refusé aussi : une règle simple, qui se
//! vérifie d'un coup d'œil. Les noms se comparent sans la casse, parce que le Mac de l'auteur ne la distingue pas.
//!
//! Ce que cargo sait lire dans un `Cargo.toml` change d'une version à l'autre : ici, une liste de ce qui est PERMIS, jamais de ce
//! qui est dangereux.

use std::io::Read as _;
use std::path::{Component, Path, PathBuf};

use dashboard_plugin::manifeste::{Manifeste, id_valide};
use serde_json::{Map, Value, json};
use toml::Table;

use super::commit::{Fichier, Sortie, change_les_octets};
use super::demande::Demande;
use super::{CodeRefus, DEPOT_DU_KIT, Etiquettes, Refus, SCHEMA, Verdict, commit_valide, exactement, relire};
use crate::catalogue;
use crate::erreur::{ErreurCli, Resultat};

/// Fichiers au plus.
pub const FICHIERS_MAX: usize = 5_000;
/// Octets au plus, tous fichiers réunis.
pub const OCTETS_MAX: u64 = 50 * 1024 * 1024;
const CARGO_TOML_MAX: u64 = 256 * 1024;
const VERROU_MAX: u64 = 2 * 1024 * 1024;
const ATTRIBUTS_MAX: u64 = 256 * 1024;

/// La seule source de crates.io qu'un `Cargo.lock` écrit.
const CRATES_IO: &str = "registry+https://github.com/rust-lang/crates.io-index";

/// Un dépôt accepté : où est le plugin.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Depot {
    /// L'identifiant du plugin.
    pub id: String,
    /// Sa version, celle de la demande.
    pub version: String,
    /// Son dossier, relatif au dépôt ; `.` pour la racine.
    pub dossier: String,
    /// Le `Cargo.lock` que cargo lira, relatif au dépôt.
    pub verrou: String,
    /// L'étiquette du kit et son commit : la seule que la machine qui construit a besoin de connaître.
    pub kit: Option<(String, String)>,
}

/// Les étiquettes du kit, et celle que ce dépôt prend.
struct Kit<'a> {
    connues: &'a Etiquettes,
    prise: Option<(String, String)>,
}

impl<'a> Kit<'a> {
    /// Prend une étiquette, rend son commit. Une seule par dépôt : deux kits dans un module ne servent à personne, et la suite
    /// n'en transporte qu'une.
    fn prendre(&mut self, etiquette: &str) -> Result<&'a str, Refus> {
        let commit = self.connues.commit(etiquette).ok_or_else(|| Refus::avec(CodeRefus::KitInconnu, etiquette))?;
        match &self.prise {
            Some((e, _)) if e != etiquette => return Err(Refus::avec(CodeRefus::PlusieursKits, etiquette)),
            Some(_) => {}
            None => self.prise = Some((etiquette.to_owned(), commit.to_owned())),
        }
        Ok(commit)
    }
}

/// Ce que le parcours du dépôt a trouvé, en chemins relatifs.
#[derive(Default)]
struct Trouve {
    manifestes: Vec<PathBuf>,
    cargos: Vec<PathBuf>,
    verrous: Vec<PathBuf>,
    licences: Vec<PathBuf>,
    attributs: Vec<PathBuf>,
    /// Tout ce qui n'est pas un dossier.
    fichiers: Vec<Fichier>,
}

/// Un verdict, ou une panne de lecture.
enum Arret {
    Refus(Refus),
    Panne(ErreurCli),
}

impl From<Refus> for Arret {
    fn from(r: Refus) -> Self {
        Self::Refus(r)
    }
}

impl From<ErreurCli> for Arret {
    fn from(e: ErreurCli) -> Self {
        Self::Panne(e)
    }
}

type Suite<T> = Result<T, Arret>;

/// Juge le dépôt.
///
/// # Errors
/// Le disque ne répond pas (panne). Un refus est dans le verdict.
pub fn juger(racine: &Path, demande: &Demande, kit: &Etiquettes, sortie: &Sortie) -> Resultat<Verdict<Depot>> {
    match juger_tout(racine, demande, Kit { connues: kit, prise: None }, sortie) {
        Ok(d) => Ok(Ok(d)),
        Err(Arret::Refus(r)) => Ok(Err(r)),
        Err(Arret::Panne(e)) => Err(e),
    }
}

fn refuser<T>(code: CodeRefus, chemin: &Path) -> Suite<T> {
    Err(Refus::avec(code, &chemin.to_string_lossy()).into())
}

fn juger_tout(racine: &Path, demande: &Demande, mut kit: Kit<'_>, sortie: &Sortie) -> Suite<Depot> {
    let racine = racine.canonicalize().map_err(|e| ErreurCli::lecture(racine, &e))?;
    let mut t = parcourir(&racine)?;

    // Les attributs d'abord : leur phrase dit quoi retirer, celle d'un écart dit seulement qu'il y en a un.
    for a in &t.attributs {
        let o = lire(&racine, a, ATTRIBUTS_MAX)?;
        if o.len() as u64 > ATTRIBUTS_MAX || change_les_octets(&o) {
            return refuser(CodeRefus::AttributInterdit, a);
        }
    }
    sortie.juger(std::mem::take(&mut t.fichiers))??;

    // Tous les `Cargo.toml` d'abord : la règle de sécurité ne dépend pas de ceux que cargo prendra.
    let mut tables = Vec::with_capacity(t.cargos.len());
    for c in &t.cargos {
        let table = lire_toml(&racine, c, CARGO_TOML_MAX, CodeRefus::CargoIllisible)?;
        juger_cargo(&table, c, &mut kit)?;
        tables.push((c.parent().unwrap_or(Path::new("")), table));
    }
    // Un seul verrou et une seule table `[workspace]` : avec `--locked`, cargo lit le verrou contrôlé ici, ou il échoue. Avec deux,
    // celui que cherchent les failles pouvait ne pas être celui de la construction (prouvé le 24/12, par `workspace.exclude`).
    if let [_, autre, ..] = t.verrous.as_slice() {
        return refuser(CodeRefus::PlusieursVerrous, autre);
    }
    let mut espaces = tables.iter().filter(|(_, table)| table.contains_key("workspace"));
    if let (Some(_), Some((autre, _))) = (espaces.next(), espaces.next()) {
        return refuser(CodeRefus::PlusieursEspaces, &autre.join("Cargo.toml"));
    }
    for v in &t.verrous {
        juger_verrou(&lire_toml(&racine, v, VERROU_MAX, CodeRefus::VerrouIllisible)?, v, &mut kit)?;
    }

    let manifeste = match t.manifestes.as_slice() {
        [] => return Err(Refus::sans(CodeRefus::ManifesteAbsent).into()),
        [un] => un,
        [_, autre, ..] => return refuser(CodeRefus::PlusieursManifestes, autre),
    };
    let ici = manifeste.parent().unwrap_or(Path::new(""));
    if !t.licences.iter().any(|l| l.parent().is_some_and(|p| p == ici || p.as_os_str().is_empty())) {
        return Err(Refus::sans(CodeRefus::LicenceAbsente).into());
    }
    if !t.cargos.iter().any(|c| c.parent() == Some(ici)) {
        return Err(Refus::sans(CodeRefus::CargoAbsent).into());
    }
    // Le verrou que cargo lira : celui de l'espace de travail le plus proche en remontant, sinon celui du plugin.
    let travail = ici
        .ancestors()
        .find(|a| tables.iter().any(|(d, table)| d == a && table.contains_key("workspace")))
        .unwrap_or(ici);
    let verrou = travail.join("Cargo.lock");
    if !t.verrous.contains(&verrou) {
        return Err(Refus::sans(CodeRefus::VerrouAbsent).into());
    }

    let brut = lire(&racine, manifeste, dashboard_plugin::manifeste::TAILLE_MAX as u64)?;
    let m = Manifeste::depuis_json(&brut).map_err(|e| Refus::avec(CodeRefus::ManifesteRefuse, e.code.as_str()))?;
    if m.version != demande.version {
        return Err(Refus::avec(CodeRefus::VersionDifferente, &m.version).into());
    }
    // Le refus dit la règle en détail à l'auteur chez lui ; ici ses mots ne se recopient pas.
    catalogue::verifier_dossier(&racine.join(ici), &m).map_err(|_| Refus::sans(CodeRefus::PresentationRefusee))?;

    let texte = |p: &Path| p.to_str().filter(|s| chemin_simple(s)).map(str::to_owned);
    let dossier = if ici.as_os_str().is_empty() { Some(".".to_owned()) } else { texte(ici) };
    let (Some(dossier), Some(verrou)) = (dossier, texte(&verrou)) else {
        return refuser(CodeRefus::DossierMalNomme, ici);
    };
    Ok(Depot { id: m.id, version: m.version, dossier, verrou, kit: kit.prise })
}

/// Un chemin relatif que les étapes suivantes peuvent écrire sans précaution.
fn chemin_simple(s: &str) -> bool {
    s.len() <= 200
        && s.split('/').all(|p| {
            !p.is_empty()
                && !p.starts_with(['-', '.'])
                && p.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        })
}

// MARK: - Le parcours

fn parcourir(racine: &Path) -> Suite<Trouve> {
    let mut t = Trouve::default();
    let (mut nombre, mut octets) = (0usize, 0u64);
    let mut a_lire = vec![PathBuf::new()];
    while let Some(dossier) = a_lire.pop() {
        let ici = racine.join(&dossier);
        let entrees = std::fs::read_dir(&ici).map_err(|e| ErreurCli::lecture(&ici, &e))?;
        for entree in entrees {
            let entree = entree.map_err(|e| ErreurCli::lecture(&ici, &e))?;
            let relatif = dossier.join(entree.file_name());
            // Le dossier de git, écrit par NOTRE git : jamais un fichier de l'auteur.
            if relatif == Path::new(".git") {
                continue;
            }
            let meta = entree.metadata().map_err(|e| ErreurCli::lecture(&entree.path(), &e))?;
            nombre += 1;
            octets = octets.saturating_add(meta.len());
            if nombre > FICHIERS_MAX || octets > OCTETS_MAX {
                return Err(Refus::sans(CodeRefus::TropGros).into());
            }
            let nom = entree.file_name().to_string_lossy().to_lowercase();
            // Le nom se juge avant la nature : un lien nommé `.cargo` vaut un dossier `.cargo`.
            if matches!(nom.as_str(), ".cargo" | "build.rs" | ".gitmodules" | ".git")
                || nom.starts_with("rust-toolchain")
            {
                return refuser(CodeRefus::FichierInterdit, &relatif);
            }
            let lien = meta.file_type().is_symlink();
            if lien && !lien_dedans(racine, &entree.path()) {
                return refuser(CodeRefus::LienInterdit, &relatif);
            }
            if !meta.is_dir() {
                t.fichiers.push(Fichier { chemin: relatif.clone(), lien });
            }
            // git n'en lit que le nom exact ; sur le Mac de l'auteur, une autre casse compte aussi.
            if nom == ".gitattributes" {
                if !meta.is_file() {
                    return refuser(CodeRefus::LienInterdit, &relatif);
                }
                t.attributs.push(relatif);
                continue;
            }
            let exact = entree.file_name();
            let liste = match nom.as_str() {
                "plugin.json" => Some((&mut t.manifestes, "plugin.json")),
                "cargo.toml" => Some((&mut t.cargos, "Cargo.toml")),
                "cargo.lock" => Some((&mut t.verrous, "Cargo.lock")),
                _ => None,
            };
            if let Some((liste, attendu)) = liste {
                if exact != attendu {
                    return refuser(CodeRefus::CasseAmbigue, &relatif);
                }
                if !meta.is_file() {
                    return refuser(CodeRefus::LienInterdit, &relatif);
                }
                liste.push(relatif);
            } else if meta.is_dir() {
                a_lire.push(relatif);
            } else if ["license", "licence", "copying"].iter().any(|l| nom.starts_with(l))
                && std::fs::metadata(entree.path()).is_ok_and(|m| m.is_file() && m.len() > 0)
            {
                t.licences.push(relatif);
            }
        }
    }
    // Un dossier `target` à côté d'un `Cargo.toml` : cargo y reprendrait des morceaux déjà construits, sans les refaire.
    for c in &t.cargos {
        let cible = c.with_file_name("target");
        if std::fs::symlink_metadata(racine.join(&cible)).is_ok() {
            return refuser(CodeRefus::CibleLivree, &cible);
        }
    }
    for liste in [&mut t.manifestes, &mut t.cargos, &mut t.verrous] {
        liste.sort();
    }
    Ok(t)
}

/// Le lien mène à un endroit qui existe, dans le dépôt, et pas dans le dossier de git.
fn lien_dedans(racine: &Path, lien: &Path) -> bool {
    lien.canonicalize().is_ok_and(|c| c.starts_with(racine) && !c.starts_with(racine.join(".git")))
}

fn lire(racine: &Path, relatif: &Path, max: u64) -> Suite<Vec<u8>> {
    let chemin = racine.join(relatif);
    let mut o = Vec::new();
    std::fs::File::open(&chemin)
        .and_then(|f| f.take(max + 1).read_to_end(&mut o))
        .map_err(|e| ErreurCli::lecture(&chemin, &e))?;
    Ok(o)
}

fn lire_toml(racine: &Path, relatif: &Path, max: u64, refus: CodeRefus) -> Suite<Table> {
    let o = lire(racine, relatif, max)?;
    let table = std::str::from_utf8(&o).ok().filter(|_| o.len() as u64 <= max).and_then(|t| t.parse::<Table>().ok());
    table.map_or_else(|| refuser(refus, relatif), Ok)
}

// MARK: - Cargo.toml

const DEPENDANCES: [&str; 5] =
    ["dependencies", "dev-dependencies", "dev_dependencies", "build-dependencies", "build_dependencies"];
/// Les cibles d'un paquet, qui peuvent nommer un fichier.
const CIBLES: [&str; 5] = ["lib", "bin", "example", "test", "bench"];

fn juger_cargo(t: &Table, ou: &Path, kit: &mut Kit<'_>) -> Suite<()> {
    for (cle, v) in t {
        match cle.as_str() {
            "package" => juger_paquet(v, ou)?,
            c if DEPENDANCES.contains(&c) => juger_dependances(v, kit)?,
            "target" => {
                for (_, plateforme) in table(v, ou)? {
                    for (cle, v) in table(plateforme, ou)? {
                        if !DEPENDANCES.contains(&cle.as_str()) {
                            return Err(Refus::avec(CodeRefus::CleInterdite, cle).into());
                        }
                        juger_dependances(v, kit)?;
                    }
                }
            }
            "workspace" => {
                let w = table(v, ou)?;
                cles_permises(w, "workspace", &ESPACE)?;
                if let Some(d) = w.get("dependencies") {
                    juger_dependances(d, kit)?;
                }
                for cle in ["members", "default-members"] {
                    juger_chemins(w.get(cle), ou)?;
                }
            }
            c if CIBLES.contains(&c) => {
                let cibles = v.as_array().map_or_else(|| vec![v], |l| l.iter().collect());
                for cible in cibles {
                    juger_chemins(table(cible, ou)?.get("path"), ou)?;
                }
            }
            "features" | "profile" | "lints" | "badges" => {}
            autre => return Err(Refus::avec(CodeRefus::CleInterdite, autre).into()),
        }
    }
    Ok(())
}

fn table<'a>(v: &'a toml::Value, ou: &Path) -> Suite<&'a Table> {
    v.as_table().map_or_else(|| refuser(CodeRefus::CargoIllisible, ou), Ok)
}

/// Ce que `[package]` peut dire (manuel de cargo 1.100, « The Manifest Format »). Rien ici ne lance un programme ni ne choisit un
/// fichier que cargo lirait :
/// - l'identité et la présentation : du texte, `readme` et `license-file` compris, que seule une publication sur crates.io lit ;
/// - `edition`, `rust-version`, `resolver` : des choix dans une liste que cargo tient ;
/// - `include`, `exclude`, `publish` : la mise en paquet, jamais la construction ;
/// - `default-run`, `auto…` : quelles cibles du dossier existent, toutes dans le code jugé ;
/// - `metadata` : cargo ne la lit pas.
///
/// Hors de la liste, exprès : `build` (un programme pendant la construction, avec son propre refus), `links` (n'a de sens qu'avec
/// lui), `workspace` (désigne un autre espace de travail, donc un autre verrou).
const PAQUET: [&str; 25] = [
    "name",
    "version",
    "authors",
    "edition",
    "rust-version",
    "description",
    "documentation",
    "readme",
    "homepage",
    "repository",
    "license",
    "license-file",
    "keywords",
    "categories",
    "exclude",
    "include",
    "publish",
    "metadata",
    "default-run",
    "autolib",
    "autobins",
    "autoexamples",
    "autotests",
    "autobenches",
    "resolver",
];

/// Ce que `[workspace]` peut dire (manuel, « Workspaces »). `members`, `default-members` et `dependencies` sont jugés à part ;
/// `package` et `lints` prêtent des valeurs aux clés de `[package]` et `[lints]` ; `resolver` est un choix ; cargo ne lit pas
/// `metadata`. Hors de la liste, exprès : `exclude`, qui met un paquet du dépôt hors de l'espace, donc hors du verrou contrôlé.
const ESPACE: [&str; 7] = ["members", "default-members", "resolver", "package", "dependencies", "lints", "metadata"];

fn cles_permises(t: &Table, nom: &str, permises: &[&str]) -> Suite<()> {
    match t.keys().find(|c| !permises.contains(&c.as_str())) {
        Some(c) => Err(Refus::avec(CodeRefus::CleInterdite, &format!("{nom}.{c}")).into()),
        None => Ok(()),
    }
}

fn juger_paquet(v: &toml::Value, ou: &Path) -> Suite<()> {
    let p = table(v, ou)?;
    if p.contains_key("build") {
        return refuser(CodeRefus::CleBuild, ou);
    }
    cles_permises(p, "package", &PAQUET)
}

/// Un chemin, ou une liste de chemins, qui reste sous le dossier de ce `Cargo.toml`.
fn juger_chemins(v: Option<&toml::Value>, ou: &Path) -> Suite<()> {
    let dessous = |s: &str| Path::new(s).components().all(|c| matches!(c, Component::Normal(_) | Component::CurDir));
    let bon = match v {
        None => true,
        Some(toml::Value::String(s)) => dessous(s),
        Some(toml::Value::Array(l)) => l.iter().all(|x| x.as_str().is_some_and(dessous)),
        Some(_) => false,
    };
    if bon { Ok(()) } else { refuser(CodeRefus::CheminSortant, ou) }
}

fn juger_dependances(v: &toml::Value, kit: &mut Kit<'_>) -> Suite<()> {
    let interdite = |nom: &str| Arret::from(Refus::avec(CodeRefus::DependanceInterdite, nom));
    let Some(liste) = v.as_table() else { return Err(interdite("?")) };
    for (nom, d) in liste {
        let d = match d {
            toml::Value::String(_) => continue,
            toml::Value::Table(d) => d,
            _ => return Err(interdite(nom)),
        };
        const PERMIS: [&str; 9] = [
            "version",
            "features",
            "default-features",
            "default_features",
            "optional",
            "package",
            "workspace",
            "git",
            "tag",
        ];
        if d.keys().any(|c| !PERMIS.contains(&c.as_str())) {
            return Err(interdite(nom));
        }
        match (d.get("git"), d.get("tag")) {
            (None, None) => {}
            (Some(g), Some(t)) if g.as_str() == Some(DEPOT_DU_KIT) => {
                kit.prendre(t.as_str().ok_or_else(|| interdite(nom))?)?;
            }
            _ => return Err(interdite(nom)),
        }
    }
    Ok(())
}

// MARK: - Cargo.lock

fn juger_verrou(t: &Table, ou: &Path, kit: &mut Kit<'_>) -> Suite<()> {
    let illisible = || refuser(CodeRefus::VerrouIllisible, ou);
    if t.keys().any(|c| c != "version" && c != "package")
        || !t.get("version").and_then(toml::Value::as_integer).is_some_and(|v| matches!(v, 3 | 4))
    {
        return illisible();
    }
    for p in t.get("package").and_then(toml::Value::as_array).into_iter().flatten() {
        let Some(p) = p.as_table() else { return illisible() };
        let texte = |c: &str| p.get(c).and_then(toml::Value::as_str);
        let Some(nom) = texte("name") else { return illisible() };
        if p.keys().any(|c| !["name", "version", "source", "checksum", "dependencies"].contains(&c.as_str())) {
            return illisible();
        }
        let interdite = || Err(Refus::avec(CodeRefus::DependanceInterdite, nom).into());
        match p.get("source") {
            // Un paquet du dépôt lui-même : son `Cargo.toml` est jugé, et aucune dépendance `path` n'y passe.
            None => {}
            Some(toml::Value::String(s)) if s == CRATES_IO => {
                // Sans empreinte, cargo prendrait ce que le registre sert ce jour-là.
                if !texte("checksum").is_some_and(|c| c.len() == 64 && commit_valide(c)) {
                    return illisible();
                }
            }
            Some(toml::Value::String(s)) => {
                let du_kit = s.strip_prefix("git+").and_then(|s| s.strip_prefix(DEPOT_DU_KIT));
                let Some((tag, commit)) = du_kit.and_then(|s| s.strip_prefix("?tag=")).and_then(|s| s.split_once('#'))
                else {
                    return interdite();
                };
                // GitHub sert, sous l'adresse d'un dépôt, les commits de ses forks : seul celui de NOTRE étiquette compte.
                if kit.prendre(tag)? != commit {
                    return Err(Refus::avec(CodeRefus::KitEtranger, commit).into());
                }
            }
            Some(_) => return interdite(),
        }
    }
    Ok(())
}

// MARK: - Le document

impl Depot {
    /// Le document que l'étape suivante relit.
    #[must_use]
    pub fn en_json(&self) -> Value {
        json!({
            "schema": SCHEMA, "accepte": true, "id": self.id, "version": self.version, "dossier": self.dossier,
            "verrou": self.verrou, "kit": self.kit.as_ref().map(|(e, c)| json!({ "etiquette": e, "commit": c })),
        })
    }

    fn du_json(o: &Map<String, Value>) -> Option<Self> {
        if !exactement(o, &["schema", "accepte", "id", "version", "dossier", "verrou", "kit"]) {
            return None;
        }
        let kit = match o.get("kit")? {
            Value::Null => None,
            Value::Object(k) if exactement(k, &["etiquette", "commit"]) => Some((
                k.get("etiquette")?.as_str()?.to_owned(),
                k.get("commit")?.as_str().filter(|c| commit_valide(c))?.to_owned(),
            )),
            _ => return None,
        };
        let texte = |c: &str| o.get(c).and_then(Value::as_str).map(str::to_owned);
        Some(Self {
            id: texte("id").filter(|s| id_valide(s))?,
            version: texte("version").filter(|s| dashboard_plugin::semver::VersionSemVer::lire(s).is_ok())?,
            dossier: texte("dossier").filter(|s| s == "." || chemin_simple(s))?,
            verrou: texte("verrou").filter(|s| chemin_simple(s))?,
            kit,
        })
    }

    /// Relit ce que `en_json` a écrit, ou un refus.
    ///
    /// # Errors
    /// Un document d'une autre forme (panne).
    pub fn relire(octets: &[u8]) -> Resultat<Verdict<Self>> {
        relire(octets, "depot", Self::du_json)
    }
}
