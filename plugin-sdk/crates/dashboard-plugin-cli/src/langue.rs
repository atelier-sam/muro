//! La langue des messages : le français quand le système est en français (`LC_ALL`, `LC_MESSAGES`, `LANG`), l'anglais
//! sinon, `--lang fr|en` avant tout. Le serveur MCP parle toujours anglais.
//!
//! Gardée par FIL et non passée de fonction en fonction : un message naît à vingt endroits, et une commande tient dans un
//! seul fil. Les épreuves, qui jouent plusieurs commandes à la fois, ne se la volent donc pas.
//!
//! Traduits : `init`, `validate`, `run`, `render`, `install`, `mcp`, leur aide et les refus du contrat. Les outils du
//! catalogue, des thèmes et des gabarits de musique parlent encore français.

use std::cell::{Cell, RefCell};
use std::ffi::{OsStr, OsString};
use std::path::Path;

/// La langue des messages.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Langue {
    /// Français.
    Francais,
    /// Anglais.
    Anglais,
}

thread_local! {
    static COURANTE: Cell<Langue> = const { Cell::new(Langue::Francais) };
    static PROGRAMME: RefCell<String> = RefCell::new("dashboard-plugin".to_owned());
}

/// Les messages de ce fil sont-ils en anglais ?
#[must_use]
pub fn anglais() -> bool {
    COURANTE.get() == Langue::Anglais
}

/// Choisit la langue des messages de ce fil.
pub fn choisir(l: Langue) {
    COURANTE.set(l);
}

/// Le nom sous lequel la personne a lancé l'outil (`muro-plugin` dans l'app, `dashboard-plugin` compilé) : les conseils
/// doivent se recopier tels quels.
#[must_use]
pub fn programme() -> String {
    PROGRAMME.with_borrow(Clone::clone)
}

/// La langue d'un appel : `--lang` s'il est donné, sinon la première variable posée. Pure.
#[must_use]
pub fn langue_de(args: &[OsString], variable: impl Fn(&str) -> Option<OsString>) -> Langue {
    let mut suite = args.iter();
    while let Some(a) = suite.next() {
        let donnee = if a == "--lang" { suite.next().map(OsString::as_os_str) } else { sans_prefixe(a, "--lang=") };
        if let Some(l) = donnee {
            return de(l);
        }
    }
    ["LC_ALL", "LC_MESSAGES", "LANG"]
        .iter()
        .find_map(|v| variable(v).filter(|v| !v.is_empty()))
        .map_or(Langue::Anglais, |v| de(&v))
}

fn sans_prefixe<'a>(a: &'a OsStr, prefixe: &str) -> Option<&'a OsStr> {
    a.to_str().and_then(|s| s.strip_prefix(prefixe)).map(OsStr::new)
}

fn de(ecriture: &OsStr) -> Langue {
    if ecriture.to_string_lossy().to_ascii_lowercase().starts_with("fr") { Langue::Francais } else { Langue::Anglais }
}

/// Règle la langue et le nom du programme pour ce fil, d'après sa ligne de commande et son environnement.
pub fn regler(args: &[OsString]) {
    choisir(langue_de(args, |v| std::env::var_os(v)));
    if let Some(nom) = args.first().and_then(|a| Path::new(a).file_name()).and_then(OsStr::to_str) {
        PROGRAMME.set(nom.to_owned());
    }
}

/// Un message dans la langue choisie : le français, l'anglais, puis les arguments communs aux deux.
#[macro_export]
macro_rules! dit {
    ($fr:literal, $en:literal $(, $arg:expr)* $(,)?) => {
        if $crate::langue::anglais() { format!($en $(, $arg)*) } else { format!($fr $(, $arg)*) }
    };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn la_langue_vient_de_l_option_puis_du_systeme() {
        let args = |a: &[&str]| a.iter().map(OsString::from).collect::<Vec<_>>();
        let sans = |_: &str| None;
        let lang = |v: &'static str| move |n: &str| (n == "LANG").then(|| OsString::from(v));
        assert_eq!(langue_de(&args(&["x"]), sans), Langue::Anglais);
        assert_eq!(langue_de(&args(&["x"]), lang("fr_FR.UTF-8")), Langue::Francais);
        assert_eq!(langue_de(&args(&["x"]), lang("de_DE.UTF-8")), Langue::Anglais);
        assert_eq!(langue_de(&args(&["x", "run", "--lang", "en"]), lang("fr_FR.UTF-8")), Langue::Anglais);
        assert_eq!(langue_de(&args(&["x", "--lang=fr", "run"]), lang("en_US.UTF-8")), Langue::Francais);
    }
}
