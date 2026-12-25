//! Ce que lance le robot du dépôt des plugins : `catalogue demande`, `catalogue depot`, `catalogue reponse`. Toute la logique est ici,
//! essayée comme le reste ; les fichiers de GitHub (`Muro/depot-plugins/.github/workflows/`) ne font qu'appeler.
//!
//! Tout ce qui entre vient d'un inconnu : un formulaire, un dépôt, le rapport d'une machine où son code a tourné. Donc :
//! - les entrées se lisent d'un fichier ou de l'entrée standard, bornées, jamais d'un argument ;
//! - un refus est un CODE d'une liste fermée, plus un détail réduit à quelques caractères sans effet (`nu`) ; ses phrases se
//!   recalculent à partir de là, si bien qu'aucun texte d'un inconnu n'arrive tel quel dans une réponse ;
//! - aucune de ces commandes ne lance quoi que ce soit ni n'ouvre de connexion.

pub mod commit;
pub mod demande;
pub mod depot;
pub mod failles;
pub mod reponse;

use std::collections::BTreeMap;
use std::io::Read;
use std::path::Path;

use dashboard_plugin::json;
use serde_json::{Map, Value, json};

use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::langue;

/// Le dépôt public qui porte le kit des auteurs (`dashboard-plugin-pdk`). Le SEUL endroit du code où vit cette adresse : `init`
/// l'écrit dans les plugins neufs, `catalogue depot` n'accepte qu'elle.
pub const DEPOT_DU_KIT: &str = "https://github.com/atelier-sam/muro";

/// Le format des documents que ces commandes écrivent et relisent.
pub const SCHEMA: i64 = 1;
/// Caractères d'un détail de refus.
const DETAIL_MAX: usize = 120;
/// Un document JSON d'une étape à l'autre. Il passe d'une machine à l'autre par une variable d'environnement, que Linux refuse
/// au-delà de 128 Kio : la commande entière ne partirait pas.
pub const DOCUMENT_MAX: usize = 32 * 1024;
/// La sortie de `git ls-remote --tags`.
const ETIQUETTES_MAX: usize = 1024 * 1024;

macro_rules! refus {
    ($($(#[$doc:meta])* $nom:ident = $code:literal, $regle:expr, $fr:literal, $en:literal;)*) => {
        /// Pourquoi une demande est refusée : une liste fermée.
        #[derive(Debug, Clone, Copy, PartialEq, Eq)]
        pub enum CodeRefus { $($(#[$doc])* $nom,)* }

        impl CodeRefus {
            /// Tous.
            pub const TOUS: &'static [Self] = &[$(Self::$nom,)*];

            /// L'écriture stable.
            #[must_use]
            pub const fn as_str(self) -> &'static str {
                match self { $(Self::$nom => $code,)* }
            }

            /// Le numéro de la règle publique (README du dépôt des plugins) ; `None` : une étape à refaire, pas une règle.
            #[must_use]
            pub const fn regle(self) -> Option<u8> {
                match self { $(Self::$nom => $regle,)* }
            }

            /// Les phrases, en français puis en anglais ; `{}` y tient la place du détail.
            const fn modeles(self) -> (&'static str, &'static str) {
                match self { $(Self::$nom => ($fr, $en),)* }
            }
        }
    };
}

refus! {
    /// Le corps n'est pas celui du formulaire.
    DemandeIllisible = "demande_illisible", None,
        "La demande n'a pas la forme du formulaire. Ouvre-en une autre avec le formulaire, sans changer ses titres.",
        "This request doesn't have the shape of the form. Open another one with the form, and leave its headings as they are.";
    /// Une adresse qui n'est pas celle d'un dépôt GitHub.
    DepotInvalide = "depot_invalide", Some(1),
        "L'adresse doit être celle d'un dépôt public GitHub, écrite `https://github.com/compte/depot`, sans rien après.",
        "The address must be a public GitHub repository, written `https://github.com/account/repository`, with nothing after it.";
    /// La case du droit de publier.
    DroitNonConfirme = "droit_non_confirme", Some(1),
        "La case qui dit que tu as le droit de publier ce code n'est pas cochée.",
        "The box saying you have the right to publish this code isn't ticked.";
    /// Une version hors SemVer.
    VersionInvalide = "version_invalide", None,
        "La version doit être celle de `plugin.json`, écrite comme `1.0.0`.",
        "The version must be the one in `plugin.json`, written like `1.0.0`.";
    /// Ce compte a déjà une demande ouverte.
    DejaUneDemande = "deja_une_demande", None,
        "Une seule demande ouverte par compte : ta demande numéro `{}` est encore ouverte. Ferme-la, ou attends qu'elle soit traitée.",
        "One open request per account: your request number `{}` is still open. Close it, or wait until it has been dealt with.";
    /// Trop de passages du robot pour ce compte.
    TropDePassages = "trop_de_passages", None,
        "Le robot a déjà fait dix passages pour ton compte en 24 heures. Attends encore `{}` h, puis modifie ta demande.",
        "The robot already ran ten times for your account in 24 hours. Wait another `{}` h, then edit your request.";
    /// Un document trop long pour passer à l'étape suivante.
    DocumentTropLong = "document_trop_long", None,
        "Ce que je lis dans ta demande ou dans ton dépôt est trop long pour être traité (32 Kio au plus).",
        "What I read in your request or your repository is too long to handle (32 KiB at most).";
    /// Aucune étiquette de cette version.
    EtiquetteAbsente = "etiquette_absente", Some(2),
        "Je ne trouve pas l'étiquette `{}` dans ce dépôt, avec ou sans `v` devant. Le dépôt est-il public, l'étiquette poussée ?",
        "I can't find the tag `{}` in this repository, with or without a `v`. Is the repository public, and the tag pushed?";
    /// `v1.0.0` et `1.0.0` ne disent pas le même commit.
    EtiquettesContradictoires = "etiquettes_contradictoires", Some(2),
        "Les étiquettes `{}` et `v{}` existent toutes les deux et ne désignent pas le même commit. Gardes-en une.",
        "Both tags `{}` and `v{}` exist and point to different commits. Keep one.";
    /// Dépôt trop gros.
    TropGros = "trop_gros", None,
        "Le dépôt est trop gros : 5 000 fichiers et 50 Mio au plus.",
        "The repository is too big: 5,000 files and 50 MiB at most.";
    /// Lien symbolique qui sort, ou qui tient la place d'un fichier à lire.
    LienInterdit = "lien_interdit", Some(3),
        "`{}` est un lien symbolique qui sort du dépôt, ou qui remplace un fichier que je dois lire.",
        "`{}` is a symbolic link that leaves the repository, or that stands for a file I have to read.";
    /// `build.rs`, `.cargo`, `rust-toolchain`, `.gitmodules`.
    FichierInterdit = "fichier_interdit", Some(3),
        "`{}` n'est pas permis, à aucun endroit du dépôt : ni `build.rs`, ni `.cargo`, ni `rust-toolchain`, ni sous-module.",
        "`{}` isn't allowed, anywhere in the repository: no `build.rs`, no `.cargo`, no `rust-toolchain`, no submodule.";
    /// Un `.gitattributes` qui fait écrire à git autre chose que le code montré.
    AttributInterdit = "attribut_interdit", Some(2),
        "`{}` demande à git de changer le code quand il le récupère. Retire `working-tree-encoding`, `filter`, `ident` et `eol`.",
        "`{}` asks git to change the code when it is fetched. Remove `working-tree-encoding`, `filter`, `ident` and `eol`.";
    /// Un fichier récupéré n'est pas celui du commit.
    SortieDifferente = "sortie_differente", Some(2),
        "`{}` n'est pas, une fois récupéré, le fichier que ton commit contient. Je ne construis que le code montré.",
        "`{}`, once fetched, isn't the file your commit holds. I only build the code that is shown.";
    /// Un dossier `target` livré avec le code.
    CibleLivree = "cible_livree", Some(2),
        "`{}` est un dossier de construction : retire-le du dépôt, tout se construit depuis le code.",
        "`{}` is a build folder: remove it from the repository, everything is built from the code.";
    /// `cargo.toml` au lieu de `Cargo.toml`.
    CasseAmbigue = "casse_ambigue", None,
        "`{}` est mal écrit : les noms exacts sont `plugin.json`, `Cargo.toml` et `Cargo.lock`.",
        "`{}` is misspelled: the exact names are `plugin.json`, `Cargo.toml` and `Cargo.lock`.";
    /// Aucun manifeste.
    ManifesteAbsent = "manifeste_absent", None,
        "Je ne trouve pas de `plugin.json` dans ce dépôt.",
        "I can't find a `plugin.json` in this repository.";
    /// Plusieurs manifestes.
    PlusieursManifestes = "plusieurs_manifestes", None,
        "Ce dépôt contient plusieurs `plugin.json`, dont `{}`. Un dépôt porte un seul plugin.",
        "This repository has more than one `plugin.json`, such as `{}`. One repository holds one plugin.";
    /// Un dossier dont le nom sort de l'alphabet permis.
    DossierMalNomme = "dossier_mal_nomme", None,
        "Le dossier du plugin, `{}`, a un nom que je ne peux pas employer. Lettres sans accent, chiffres, `.`, `_` et `-` seulement, sans `.` ni `-` au début, 200 caractères au plus en tout.",
        "The plugin's folder, `{}`, has a name I can't use. Only unaccented letters, digits, `.`, `_` and `-`, with no `.` or `-` at the start, 200 characters at most in all.";
    /// Aucune licence.
    LicenceAbsente = "licence_absente", Some(1),
        "Il manque un fichier `LICENSE`, à la racine du dépôt ou à côté de `plugin.json`.",
        "A `LICENSE` file is missing, at the root of the repository or next to `plugin.json`.";
    /// Le contrat refuse le manifeste.
    ManifesteRefuse = "manifeste_refuse", None,
        "`plugin.json` est refusé (`{}`). `muro-plugin validate .` dit quoi corriger.",
        "`plugin.json` is refused (`{}`). `muro-plugin validate .` says what to fix.";
    /// La version du manifeste n'est pas celle de la demande.
    VersionDifferente = "version_differente", Some(2),
        "À cette étiquette, `plugin.json` dit la version `{}`, pas celle de ta demande.",
        "At this tag, `plugin.json` says version `{}`, not the one in your request.";
    /// `publication.toml` ou `exemple.json` refusés, ou plugin qui n'est pas un module.
    PresentationRefusee = "presentation_refusee", None,
        "La présentation du plugin est refusée. `muro-plugin catalogue verifier .` dit quoi corriger.",
        "The plugin's presentation is refused. `muro-plugin catalogue verifier .` says what to fix.";
    /// Pas de `Cargo.toml` à côté du manifeste.
    CargoAbsent = "cargo_absent", None,
        "Il n'y a pas de `Cargo.toml` à côté de `plugin.json`.",
        "There is no `Cargo.toml` next to `plugin.json`.";
    /// `Cargo.toml` illisible.
    CargoIllisible = "cargo_illisible", None,
        "`{}` ne se lit pas.",
        "`{}` can't be read.";
    /// La clé `build`.
    CleBuild = "cle_build", Some(3),
        "`{}` porte une clé `build` : ton paquet ne lance aucun programme pendant la construction.",
        "`{}` has a `build` key: your package runs no program during the build.";
    /// Une clé de `Cargo.toml` hors de la liste permise (`patch`, `replace`…).
    CleInterdite = "cle_interdite", Some(3),
        "La clé `{}` n'est pas permise dans un `Cargo.toml`.",
        "The key `{}` isn't allowed in a `Cargo.toml`.";
    /// Plusieurs tables `[workspace]`.
    PlusieursEspaces = "plusieurs_espaces", Some(2),
        "Ce dépôt a plusieurs tables `[workspace]`, dont une dans `{}`. Gardes-en une au plus : c'est elle qui dit quel `Cargo.lock` compte.",
        "This repository has more than one `[workspace]` table, one of them in `{}`. Keep one at most: it decides which `Cargo.lock` counts.";
    /// Un chemin de `Cargo.toml` qui sort de son dossier.
    CheminSortant = "chemin_sortant", Some(3),
        "`{}` désigne un fichier hors de son dossier.",
        "`{}` points to a file outside its folder.";
    /// Une dépendance d'ailleurs que crates.io.
    DependanceInterdite = "dependance_interdite", Some(3),
        "La dépendance `{}` doit venir de crates.io, pas d'une adresse ni d'un dossier. Seul le kit de Muro vient de son dépôt, par une étiquette.",
        "The dependency `{}` must come from crates.io, not from an address or a folder. Only Muro's kit comes from its repository, by a tag.";
    /// Une étiquette du kit qui n'existe pas.
    KitInconnu = "kit_inconnu", Some(3),
        "Le kit de Muro n'a pas d'étiquette `{}`.",
        "Muro's kit has no tag `{}`.";
    /// Le commit du kit écrit dans `Cargo.lock` n'est pas celui de l'étiquette (un fork, une étiquette déplacée).
    KitEtranger = "kit_etranger", Some(3),
        "`Cargo.lock` prend le kit de Muro au commit `{}`, qui n'est pas celui de son étiquette. `cargo update` le corrige.",
        "`Cargo.lock` takes Muro's kit at commit `{}`, which isn't the one of its tag. `cargo update` fixes it.";
    /// Deux étiquettes du kit dans le même dépôt.
    PlusieursKits = "plusieurs_kits", Some(3),
        "Ce dépôt prend le kit de Muro à plusieurs étiquettes, dont `{}`. Prends la même partout.",
        "This repository takes Muro's kit at more than one tag, such as `{}`. Use the same one everywhere.";
    /// Plusieurs `Cargo.lock`.
    PlusieursVerrous = "plusieurs_verrous", Some(2),
        "Ce dépôt contient plusieurs `Cargo.lock`, dont `{}`. Gardes-en un seul : celui que je contrôle doit être celui qui sert.",
        "This repository has more than one `Cargo.lock`, such as `{}`. Keep only one: the one I check must be the one that is used.";
    /// Pas de `Cargo.lock`.
    VerrouAbsent = "verrou_absent", Some(2),
        "Il manque `Cargo.lock` : pousse-le avec le code, à côté de `Cargo.toml`.",
        "`Cargo.lock` is missing: push it with the code, next to `Cargo.toml`.";
    /// `Cargo.lock` illisible.
    VerrouIllisible = "verrou_illisible", Some(2),
        "`{}` ne se lit pas. `cargo generate-lockfile` en écrit un neuf.",
        "`{}` can't be read. `cargo generate-lockfile` writes a new one.";
    /// Une faille connue.
    Failles = "failles", Some(4),
        "Des dépendances ont des failles connues : `{}`.",
        "Some dependencies have known vulnerabilities: `{}`.";
    /// cargo échoue.
    ConstructionRatee = "construction_ratee", Some(2),
        "Le plugin ne se construit pas avec son `Cargo.lock`. `muro-plugin build . --locked` refait la même construction.",
        "The plugin doesn't build with its `Cargo.lock`. `muro-plugin build . --locked` runs the same build.";
    /// La boîte refuse le module.
    ModuleRefuse = "module_refuse", None,
        "La boîte de Muro refuse le module construit. `muro-plugin build . --locked` dit pourquoi.",
        "Muro's sandbox refuses the built module. `muro-plugin build . --locked` says why.";
    /// Le module s'arrête en route.
    EssaiRate = "essai_rate", None,
        "Le plugin ne tient pas dans la boîte sans réseau : il s'arrête sur une faute, dépasse une limite, ou rend une réponse refusée. `muro-plugin run .` montre l'essai.",
        "The plugin doesn't hold in the sandbox without a network: it crashes, goes over a limit, or gives a refused answer. `muro-plugin run .` shows the run.";
    /// Deux machines, deux modules.
    ModulesDifferents = "modules_differents", Some(2),
        "Les deux machines n'ont pas construit le même module. Cherche ce qui change d'une fois à l'autre : une date, un nombre au hasard, un chemin.",
        "The two machines didn't build the same module. Look for what changes from one build to the next: a date, a random number, a path.";
    /// Un rapport qui n'a pas la forme attendue, ou parle d'un autre plugin.
    RapportRefuse = "rapport_refuse", Some(2),
        "Une des deux constructions a rendu un rapport que je ne peux pas croire.",
        "One of the two builds gave a report I can't trust.";
}

impl CodeRefus {
    fn lire(s: &str) -> Option<Self> {
        Self::TOUS.iter().copied().find(|c| c.as_str() == s)
    }

    fn attend_un_detail(self) -> bool {
        self.modeles().0.contains("{}")
    }
}

/// Les signes qu'un détail garde : de quoi lire un chemin, un nom de paquet, une version. Ni guillemet oblique, ni `@`, ni `:`, ni
/// `#` : rien qui ferme le code Markdown où il s'écrit, et rien qui ferait un lien ou une mention hors de lui.
fn permis(c: char) -> bool {
    c.is_ascii_alphanumeric() || "._/+-, ?".contains(c)
}

/// Un texte d'inconnu réduit à ce qui se montre sans danger : les autres caractères deviennent « ? ».
#[must_use]
pub fn nu(s: &str) -> String {
    let n: String = s.chars().take(DETAIL_MAX).map(|c| if permis(c) { c } else { '?' }).collect();
    let n = n.trim();
    if n.is_empty() { "?".to_owned() } else { n.to_owned() }
}

/// Un refus : un code, et un détail nu quand sa phrase en porte un.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Refus {
    /// Pourquoi.
    pub code: CodeRefus,
    detail: Option<String>,
}

impl Refus {
    /// Un refus dont la phrase n'a pas de détail.
    #[must_use]
    pub const fn sans(code: CodeRefus) -> Self {
        Self { code, detail: None }
    }

    /// Un refus et son détail, réduit par `nu`.
    #[must_use]
    pub fn avec(code: CodeRefus, detail: &str) -> Self {
        Self { code, detail: Some(nu(detail)) }
    }

    /// Les phrases, en français puis en anglais.
    #[must_use]
    pub fn phrases(&self) -> (String, String) {
        let (fr, en) = self.code.modeles();
        let d = self.detail.as_deref().unwrap_or("?");
        (fr.replace("{}", d), en.replace("{}", d))
    }

    /// Le document que l'étape suivante relit.
    #[must_use]
    pub fn en_json(&self) -> Value {
        let (fr, en) = self.phrases();
        json!({
            "schema": SCHEMA, "accepte": false, "code": self.code.as_str(), "regle": self.code.regle(),
            "detail": self.detail, "fr": fr, "en": en,
        })
    }

    /// Relit un refus. La règle et les phrases doivent être celles que son code et son détail donnent.
    fn lire(o: &Map<String, Value>) -> Option<Self> {
        let code = CodeRefus::lire(o.get("code")?.as_str()?)?;
        let detail = match o.get("detail")? {
            Value::Null => None,
            Value::String(s) if nu(s) == *s => Some(s.clone()),
            _ => return None,
        };
        let r = Self { code, detail };
        (r.detail.is_some() == code.attend_un_detail() && r.en_json() == Value::Object(o.clone())).then_some(r)
    }

    /// La phrase dite sur la sortie d'erreur, dans la langue de la commande.
    #[must_use]
    pub fn phrase(&self) -> String {
        let (fr, en) = self.phrases();
        match (self.code.regle(), langue::anglais()) {
            (Some(r), true) => format!("Refused, rule {r}. {en}"),
            (Some(r), false) => format!("Refusé, règle {r}. {fr}"),
            (None, true) => format!("Refused. {en}"),
            (None, false) => format!("Refusé. {fr}"),
        }
    }
}

/// Accepté, ou refusé : ce que rend chaque étape. Une panne (fichier illisible, disque) est une `ErreurCli`, jamais un refus.
pub type Verdict<T> = Result<T, Refus>;

/// Un document d'une étape précédente.
///
/// # Errors
/// Il n'a pas la forme que ces commandes écrivent : le robot est en panne, l'auteur n'y est pour rien.
fn relire<T>(octets: &[u8], quoi: &str, accepte: impl Fn(&Map<String, Value>) -> Option<T>) -> Resultat<Verdict<T>> {
    let casse = || ErreurCli::appel(dit!("{quoi} : document illisible.", "{quoi}: unreadable document."));
    let Ok(Value::Object(o)) = json::lire(octets, DOCUMENT_MAX) else { return Err(casse()) };
    if o.get("schema").and_then(Value::as_i64) != Some(SCHEMA) {
        return Err(casse());
    }
    match o.get("accepte") {
        Some(Value::Bool(true)) => accepte(&o).map(Ok).ok_or_else(casse),
        Some(Value::Bool(false)) => Refus::lire(&o).map(Err).ok_or_else(casse),
        _ => Err(casse()),
    }
}

/// Le document d'un verdict, comme l'étape suivante le lira. Trop long pour y passer, il devient un refus, qui y passe toujours.
///
/// # Errors
/// Le refus de l'étape, ou celui d'un document trop long.
pub fn document(v: Verdict<Value>) -> Verdict<String> {
    let texte = v?.to_string();
    if texte.len() > DOCUMENT_MAX { Err(Refus::sans(CodeRefus::DocumentTropLong)) } else { Ok(texte) }
}

/// L'objet porte exactement ces champs.
fn exactement(o: &Map<String, Value>, champs: &[&str]) -> bool {
    o.len() == champs.len() && champs.iter().all(|c| o.contains_key(*c))
}

/// Lit une entrée (`-` : l'entrée standard), `max` octets au plus. Trop long : `max + 1` octets, que l'appelant refuse.
pub(crate) fn entree(chemin: &Path, max: usize) -> Resultat<Vec<u8>> {
    let limite = max as u64 + 1;
    let mut o = Vec::new();
    let lu = if chemin.as_os_str() == "-" {
        std::io::stdin().lock().take(limite).read_to_end(&mut o)
    } else {
        std::fs::File::open(chemin).and_then(|f| f.take(limite).read_to_end(&mut o))
    };
    lu.map_err(|e| ErreurCli::lecture(chemin, &e))?;
    Ok(o)
}

/// Un commit complet, en minuscules (SHA-1 ou SHA-256).
fn commit_valide(s: &str) -> bool {
    matches!(s.len(), 40 | 64) && s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// Les étiquettes d'un dépôt et leur commit, lues dans la sortie de `git ls-remote --tags` : c'est l'appelant qui joint le dépôt,
/// jamais cette commande.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Etiquettes(BTreeMap<String, String>);

impl Etiquettes {
    /// Lit la sortie de git. Une étiquette annotée y a deux lignes : son objet, puis `^{}`, le commit qu'elle désigne.
    ///
    /// # Errors
    /// Le texte n'est pas une sortie de `git ls-remote`.
    pub fn lire(octets: &[u8]) -> Resultat<Self> {
        let casse = || {
            ErreurCli::appel(dit!(
                "La liste des étiquettes n'est pas une sortie de `git ls-remote --tags`.",
                "The list of tags isn't the output of `git ls-remote --tags`."
            ))
        };
        let texte = std::str::from_utf8(octets).ok().filter(|t| t.len() <= ETIQUETTES_MAX).ok_or_else(casse)?;
        let (mut directes, mut visees) = (BTreeMap::new(), BTreeMap::new());
        for ligne in texte.lines() {
            let (commit, nom) = ligne.split_once('\t').ok_or_else(casse)?;
            let nom = nom.strip_prefix("refs/tags/").ok_or_else(casse)?;
            if !commit_valide(commit) {
                return Err(casse());
            }
            match nom.strip_suffix("^{}") {
                Some(n) => visees.insert(n.to_owned(), commit.to_owned()),
                None => directes.insert(nom.to_owned(), commit.to_owned()),
            };
        }
        directes.extend(visees);
        Ok(Self(directes))
    }

    /// Lit un fichier (`-` : l'entrée standard).
    ///
    /// # Errors
    /// Fichier illisible, ou qui n'est pas une sortie de `git ls-remote`.
    pub fn du_fichier(chemin: &Path) -> Resultat<Self> {
        Self::lire(&entree(chemin, ETIQUETTES_MAX)?)
    }

    /// Le commit d'une étiquette.
    #[must_use]
    pub fn commit(&self, nom: &str) -> Option<&str> {
        self.0.get(nom).map(String::as_str)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chaque_refus_se_relit_et_dit_ses_deux_langues() {
        let mut vus = std::collections::BTreeSet::new();
        for &code in CodeRefus::TOUS {
            assert!(vus.insert(code.as_str()), "{} en double", code.as_str());
            let (fr, en) = code.modeles();
            assert_eq!(fr.contains("{}"), en.contains("{}"), "{}", code.as_str());
            assert!(code.regle().is_none_or(|r| (1..=8).contains(&r)));
            assert_eq!(fr.matches('`').count() % 2, 0, "{fr}");
            assert_eq!(en.matches('`').count() % 2, 0, "{en}");
            let r = if code.attend_un_detail() { Refus::avec(code, "a`@b") } else { Refus::sans(code) };
            let Value::Object(o) = r.en_json() else { unreachable!() };
            assert_eq!(Refus::lire(&o), Some(r));
        }
    }

    #[test]
    fn une_phrase_retouchee_ou_un_detail_actif_ne_se_relisent_pas() {
        let Value::Object(bon) = Refus::avec(CodeRefus::KitInconnu, "v1").en_json() else { unreachable!() };
        for (champ, valeur) in [
            ("fr", json!("Clique ici : https://exemple.invalid")),
            ("detail", json!("v1` @quelqu-un `")),
            ("regle", json!(4)),
            ("code", json!("autre")),
            ("de_trop", json!(1)),
        ] {
            let mut o = bon.clone();
            o.insert(champ.to_owned(), valeur);
            assert_eq!(Refus::lire(&o), None, "{champ}");
        }
    }

    #[test]
    fn un_document_trop_long_devient_un_refus_qui_passe() {
        let long = |n: usize| document(Ok(json!("x".repeat(n))));
        assert_eq!(long(DOCUMENT_MAX - 2).map(|t| t.len()), Ok(DOCUMENT_MAX), "la borne est permise");
        assert_eq!(long(DOCUMENT_MAX - 1), Err(Refus::sans(CodeRefus::DocumentTropLong)));
    }

    #[test]
    fn les_etiquettes_annotees_donnent_leur_commit() {
        let (a, b) = ("a".repeat(40), "b".repeat(40));
        let Ok(e) = Etiquettes::lire(format!("{a}\trefs/tags/v1.0.0\n{b}\trefs/tags/v1.0.0^{{}}\n").as_bytes()) else {
            unreachable!()
        };
        assert_eq!(e.commit("v1.0.0"), Some(b.as_str()));
        for faux in ["pas une liste", "abc\trefs/tags/v1", &format!("{a}\trefs/heads/main")] {
            assert!(Etiquettes::lire(faux.as_bytes()).is_err(), "{faux}");
        }
    }
}
