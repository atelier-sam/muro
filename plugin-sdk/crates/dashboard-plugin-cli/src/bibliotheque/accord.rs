//! `catalogue accepter` : ce qui entre dans le dépôt public des plugins (`plugins/<id>.toml`).
//!
//! L'accord porte l'empreinte du RELEVÉ : ce qu'une personne a lu, c'est un module précis, d'un dépôt précis, à qui il est, et ce qu'il dit
//! de lui. L'empreinte du module seul laissait un autre compte recopier le dépôt et passer sous l'accord du premier (prouvé le 24/12).

use dashboard_plugin::catalogue::FicheSource;
use dashboard_plugin::publication::{Retrait, VersionsRetirees};
use dashboard_plugin_hote::empreinte;
use serde_json::{Map, Value};

use super::accords::{Accord, Decide};
use super::releve::{ATTENTE, Releve, instant};
use crate::catalogue::{lire_fiche_source, noms_distincts, verifier_module};
use crate::erreur::{ErreurCli, Resultat};

/// Ce qu'une personne déclare avoir fait. L'outil ne peut pas le vérifier : il exige que ce soit dit.
#[derive(Debug, Clone, Copy, Default)]
pub struct Declare {
    /// Elle a lu cette version.
    pub lu: bool,
    /// Elle a lu, dans la demande, l'accord du propriétaire du dépôt.
    pub proprietaire_vu: bool,
    /// Elle a regardé chaque dépendance que notre kit ne connaît pas.
    pub dependances_vues: bool,
}

/// Juge un accord. Rend la fiche à écrire dans le dépôt public, et l'accord à garder ici. `juger` : comme `releve::relever`.
///
/// # Errors
/// Un refus (1), avec ce qui manque.
pub fn accepter(
    r: &Releve,
    module: &[u8],
    acceptee: &str,
    declare: Declare,
    decide: Decide<'_>,
    maintenant: i64,
    juger: bool,
) -> Resultat<(String, Accord)> {
    let l = &r.constat.ligne;
    let refus =
        |raison: String| Err(ErreurCli::plugin(format!("{} {} n'est pas accepté : {raison}.", l.id, l.version)));
    let vue = r.empreinte_du_releve();
    if acceptee != vue {
        return refus("l'empreinte donnée n'est pas celle de cette fiche de lecture".to_owned());
    }
    let precedent = decide.voulu;
    // Rejugé contre l'index d'AUJOURD'HUI, et contre l'empreinte des octets gardés : l'un comme l'autre ont pu changer.
    let v = verifier_module(&r.source(maintenant, declare.lu), module, precedent, maintenant, juger)?;
    if v.inchangee {
        return refus("cette version est déjà publiée".to_owned());
    }
    if let Some(p) = precedent {
        if p.retrait(&l.id, &l.version).is_some() {
            return refus("cette version est retirée".to_owned());
        }
        if p.retraits.iter().any(|r| r.arrete_module(&v.fiche.sha256)) {
            return refus("ce module est retiré".to_owned());
        }
        let mut fiches: Vec<_> = p.fiches.iter().filter(|f| f.id != l.id).cloned().collect();
        fiches.push(v.fiche.clone());
        noms_distincts(&fiches)?;
    }
    if !l.proprietaire && !declare.proprietaire_vu {
        return refus(format!(
            "`{}` n'est pas le propriétaire du dépôt. Son accord doit être écrit dans la demande ; dis que tu l'as lu avec \
             --proprietaire-vu",
            l.compte
        ));
    }
    let a_lire = decide.a_lire(&l.depot, &r.numeros, &v);
    match &a_lire {
        Some(quoi) if !declare.lu => {
            return refus(format!("une personne doit d'abord le lire ({quoi}) ; dis que c'est fait avec --lu"));
        }
        Some(_) => {}
        // Lire une mise à jour ne raccourcit pas l'attente : elle est là pour l'auteur volé, pas pour nous.
        None => {
            let passe = r.releve_le.saturating_add(ATTENTE);
            if maintenant < passe {
                return refus(format!(
                    "une mise à jour attend 48 heures, celle-ci passe à partir du {}",
                    instant(passe)
                ));
            }
        }
    }
    if !decide.meme_main(&l.id, &r.numeros) && !r.inconnues.is_empty() && !declare.dependances_vues {
        let noms: Vec<String> = r.inconnues.iter().map(|d| format!("{} {}", d.nom, d.version)).collect();
        return refus(format!(
            "ces dépendances sont inconnues de notre kit : {}. Regarde chacune, puis dis-le avec --dependances-vues",
            noms.join(", ")
        ));
    }
    let fiche = fiche_toml(&r.source(maintenant, a_lire.is_some()))?;
    let accord = Accord {
        id: l.id.clone(),
        version: l.version.clone(),
        releve: vue,
        fiche: empreinte(fiche.as_bytes()),
        depot: l.depot.clone(),
        numeros: r.numeros,
        demande: r.constat.numero,
        le: maintenant,
        a_servi: false,
    };
    Ok((fiche, accord))
}

// MARK: - TOML

/// Une chaîne TOML. Les échappements de JSON en sont tous ; TOML interdit en plus le caractère 7F écrit tel quel.
fn chaine(s: &str) -> String {
    Value::from(s).to_string().replace('\u{7f}', "\\u007F")
}

fn en_ligne(v: &Value) -> String {
    match v {
        Value::String(s) => chaine(s),
        Value::Array(l) => format!("[{}]", l.iter().map(en_ligne).collect::<Vec<_>>().join(", ")),
        Value::Object(o) => {
            format!("{{ {} }}", o.iter().map(|(c, v)| format!("{c} = {}", en_ligne(v))).collect::<Vec<_>>().join(", "))
        }
        autre => autre.to_string(),
    }
}

/// La fiche source, telle que le dépôt public la porte. Relue avant d'être rendue : ce qui sort est ce qu'on a jugé.
fn fiche_toml(f: &FicheSource) -> Resultat<String> {
    let mut t = String::new();
    let fixes = [
        ("id", &f.id),
        ("version", &f.version),
        ("auteur", &f.auteur),
        ("source", &f.source),
        ("commit", &f.commit),
        ("wasm", &f.wasm),
        ("sha256", &f.sha256),
    ];
    for (c, v) in fixes {
        t.push_str(&format!("{c} = {}\n", chaine(v)));
    }
    let (tables, simples): (Vec<_>, Vec<_>) =
        f.publication.iter().partition(|(c, v)| v.is_object() && c.as_str() != "exemple");
    for (c, v) in simples {
        // La réponse d'exemple est un texte JSON dans la fiche.
        let v = if c == "exemple" { chaine(&v.to_string()) } else { en_ligne(v) };
        t.push_str(&format!("{c} = {v}\n"));
    }
    for (c, v) in tables {
        t.push_str(&format!("\n[{c}]\n"));
        for (c, v) in v.as_object().unwrap_or(&Map::new()) {
            t.push_str(&format!("{c} = {}\n", en_ligne(v)));
        }
    }
    if lire_fiche_source(&t)? != *f {
        return Err(ErreurCli::appel("La fiche écrite ne se relit pas comme celle qui a été jugée."));
    }
    Ok(t)
}

const ENTETE_RETRAITS: &str = "# Les versions que la bibliothèque a retirées, et pourquoi. L'app les arrête.\n\
    # `modules` est rempli par l'outil. C'est l'index signé qui fait foi : ces lignes-ci ne sont jamais recopiées dedans.\n";

/// Le fichier des retraits du dépôt public.
pub(super) fn retraits_toml(l: &[Retrait]) -> String {
    l.iter().fold(ENTETE_RETRAITS.to_owned(), |mut t, r| {
        let versions = match &r.versions {
            VersionsRetirees::Toutes => chaine("toutes"),
            VersionsRetirees::Liste(l) => en_ligne(&l.iter().map(String::as_str).collect()),
        };
        let (fr, en) = (chaine(&r.raison.fr), chaine(&r.raison.en));
        t.push_str(&format!(
            "\n[[retrait]]\nid = {}\nversions = {versions}\nmodules = {}\n{}raison = {{ fr = {fr}, en = {en} }}\nle = {}\n",
            chaine(&r.id),
            en_ligne(&r.modules.iter().map(String::as_str).collect()),
            if r.modules_inconnus { "modules_inconnus = true\n" } else { "" },
            r.le
        ));
        t
    })
}
