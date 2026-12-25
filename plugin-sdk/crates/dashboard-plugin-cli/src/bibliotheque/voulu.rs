//! L'index VOULU : le dernier qui a été décidé et signé ici. Il s'écrit sur ce disque avant de partir, et tout ce qui se signe ensuite part
//! de lui.
//!
//! Le site et la forge sont des sorties, jamais des sources. Celui qui sait écrire sur le site peut y remettre l'index d'avant un retrait,
//! signé de notre main : repartir de ce qui est servi, c'était lui rendre une date neuve (prouvé le 24/12). Ce qui est servi se compare
//! au voulu, et se remplace.
//!
//! Un corollaire : personne d'autre ne sait signer. Un index bien signé et PLUS RÉCENT que le voulu ne vient donc pas d'un voleur ; c'est
//! le voulu d'ici qui est vieux (une sauvegarde restaurée, un second Mac). Signer sa suite effacerait un retrait.

use std::io::Write as _;
use std::path::{Path, PathBuf};

use dashboard_plugin::catalogue::{Index, TAILLE_MAX_INDEX, fiche_verifiee};
use dashboard_plugin::json;
use dashboard_plugin::publication::{Retrait, Textes, VersionsRetirees};
use dashboard_plugin::semver::VersionSemVer;
use dashboard_plugin_hote::empreinte;
use ed25519_dalek::SigningKey;
use serde_json::Value;

use super::accords::Accords;
use super::modules::{self, Modules, joindre};
use super::poser;
use super::servi::Signe;
use crate::catalogue::{lever, lire_fiche_source, lire_retraits, signer};
use crate::erreur::{ErreurCli, Resultat};

/// Le nom du témoin, à côté du voulu : un index a déjà été décidé ici. Le voulu perdu, il interdit de recommencer comme si de rien n'était.
const TEMOIN: &str = "deja-publie";
/// L'écart permis entre l'heure d'ici et celle d'une autre machine.
pub const MARGE: i64 = 600;

fn temoin(voulu: &Path) -> PathBuf {
    voulu.with_file_name(TEMOIN)
}

/// Lit le voulu, et vérifie sa signature.
///
/// # Errors
/// Il manque, ou sa signature est fausse (1) : rien ne se fait sans lui.
pub fn lire(chemin: &Path, cle: &[u8; 32]) -> Resultat<Signe> {
    let arret = |r: &str| {
        ErreurCli::plugin(format!(
            "L'index voulu ({}) {r}. Rien ne part sans lui. `reprendre` montre ce que le site sert, et n'en repart que si tu en \
             recopies l'empreinte.",
            chemin.display()
        ))
    };
    let octets = std::fs::read(chemin).map_err(|_| arret("manque ou ne se lit pas"))?;
    Signe::de_la_valeur(&octets, cle).map_err(|r| arret(&format!("est abîmé : {r}")))
}

/// Le dernier index que le site a servi après un envoi d'ici ; `None` : aucun, ou un fichier abîmé.
#[must_use]
pub fn confirme(chemin: &Path, cle: &[u8; 32]) -> Option<Signe> {
    Signe::de_la_valeur(&std::fs::read(chemin).ok()?, cle).ok()
}

/// `autre` prouve que `voulu` est vieux : il est signé, et n'a pas pu l'être avant lui.
#[must_use]
pub fn devance(autre: &Signe, voulu: &Signe) -> bool {
    autre.index.genere > voulu.index.genere || (autre.index.genere == voulu.index.genere && autre != voulu)
}

/// Rien n'a jamais été publié d'ici.
///
/// # Errors
/// Un voulu, ou la trace d'un voulu (1).
pub fn jamais_publie(chemin: &Path) -> Resultat<()> {
    if chemin.exists() || temoin(chemin).exists() {
        return Err(ErreurCli::plugin(
            "Un index a déjà été publié d'ici : recommencer comme au premier jour perdrait ses retraits.",
        ));
    }
    Ok(())
}

/// Écrit le voulu d'un coup, et ne rend la main qu'une fois les octets sur le disque : la suite les envoie.
///
/// # Errors
/// Le disque ne répond pas.
pub fn ecrire(chemin: &Path, s: &Signe) -> Resultat<()> {
    poser_durable(&temoin(chemin), b"")?;
    poser_durable(chemin, &s.valeur())
}

/// Écrit un fichier d'un coup, jusque sur le disque.
///
/// # Errors
/// Le disque ne répond pas.
pub fn poser_durable(c: &Path, octets: &[u8]) -> Resultat<()> {
    let dossier = c.parent().filter(|d| !d.as_os_str().is_empty()).unwrap_or(Path::new("."));
    let ecrire = || -> std::io::Result<()> {
        std::fs::create_dir_all(dossier)?;
        let neuf = c.with_extension("neuf");
        let mut f = std::fs::File::create(&neuf)?;
        f.write_all(octets)?;
        f.sync_all()?;
        std::fs::rename(&neuf, c)?;
        // Le nouveau nom est dans le dossier : lui aussi doit être sur le disque.
        std::fs::File::open(dossier)?.sync_all()
    };
    ecrire().map_err(|e| ErreurCli::ecriture(c, &e))
}

/// Signe un index qui suit ceux de `avant` (le voulu ; pour un retrait, toutes les copies d'ici). La seule porte de la signature : c'est ici qu'un retrait ne peut pas disparaître.
///
/// # Errors
/// Il recule, il perd un retrait qu'on n'a pas levé en le nommant, l'app le refuserait, ou la clé n'est pas la nôtre (1).
pub fn signer_la_suite(
    neuf: Vec<u8>,
    avant: &[&Signe],
    leves: &[String],
    cle: &SigningKey,
    publique: &[u8; 32],
) -> Resultat<Signe> {
    let non = |r: String| ErreurCli::plugin(format!("Rien n'est signé : {r}."));
    let index = Index::depuis_json(&neuf).map_err(|e| non(format!("l'index est refusé ({e})")))?;
    for v in avant {
        if index.genere <= v.index.genere {
            return Err(non("il n'est pas plus récent que le dernier voulu".to_owned()));
        }
        lever(&v.index.retraits, &index.retraits, leves)?;
        modules::gardees(&v.index.retraits, &index.retraits, leves)?;
    }
    let signature = signer(&neuf, cle);
    Signe::verifier(neuf, signature.as_bytes(), publique).map_err(non)
}

// MARK: - Redater

/// Le début d'un index : ses clés sont triées, la date vient donc toujours en tête (`Index::en_json`).
const TETE: &[u8] = b"{\"genere\":";

/// Tout ce que porte un index, sa date mise à part.
fn contenu(index: &[u8]) -> Resultat<&[u8]> {
    index
        .strip_prefix(TETE)
        .map(|r| r.split_at(r.iter().take_while(|o| o.is_ascii_digit()).count()))
        .filter(|(date, suite)| !date.is_empty() && suite.starts_with(b","))
        .map(|(_, suite)| suite)
        .ok_or_else(|| ErreurCli::plugin("Cet index n'a pas été écrit par `catalogue indexer`."))
}

/// Le voulu, avec une date neuve et rien d'autre de changé. Les octets se recopient, ils ne se réécrivent pas : une fiche d'un genre que
/// cette version de l'outil ne lit pas serait perdue.
///
/// # Errors
/// Le voulu n'a pas la forme écrite par l'outil.
pub fn redater(voulu: &Signe, genere: i64) -> Resultat<Vec<u8>> {
    Ok([TETE, genere.to_string().as_bytes(), contenu(&voulu.octets)?].concat())
}

// MARK: - L'heure

/// La date à donner au prochain index. Datée trop loin dans le futur, elle ferait refuser tous les suivants ; trop tôt, l'app l'ignorerait.
/// `site` et `forge` : l'heure que chacun donne. `retrait` : il part même sans heure sûre, daté d'une seconde après le voulu.
///
/// # Errors
/// L'horloge d'ici ne se vérifie pas, ou elle est fausse.
pub fn heure(ici: i64, site: Option<i64>, forge: Option<i64>, voulu: Option<i64>, retrait: bool) -> Resultat<i64> {
    let suivante = voulu.map(|v| v.saturating_add(1));
    let reference = site.or(forge);
    let sure = reference.is_some_and(|r| ici.abs_diff(r) <= MARGE.unsigned_abs());
    if sure && suivante.is_none_or(|s| s <= ici.saturating_add(MARGE)) {
        return Ok(suivante.map_or(ici, |s| s.max(ici)));
    }
    if let Some(s) = suivante.filter(|_| retrait) {
        return Ok(s);
    }
    Err(ErreurCli::plugin(match reference {
        None => "Ni le site ni la forge ne donnent l'heure : rien n'est daté sans la comparer.".to_owned(),
        Some(_) if sure => {
            "L'index voulu est daté du futur : `retirer` marche encore, le reste attend cette date.".to_owned()
        }
        Some(r) => format!("L'heure de cette machine est fausse de {} secondes : règle-la.", ici.abs_diff(r)),
    }))
}

/// L'heure d'un en-tête `Date`, en secondes : `Wed, 24 Dec 2026 19:15:57 GMT`.
#[must_use]
pub fn lire_date(s: &str) -> Option<i64> {
    const MOIS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    let m: Vec<&str> = s.trim().split([' ', ':']).collect();
    let [_, jour, mois, an, h, min, sec, "GMT"] = m.as_slice() else { return None };
    let mois = u8::try_from(MOIS.iter().position(|x| x == mois)? + 1).ok()?;
    let d = tz::UtcDateTime::new(
        an.parse().ok()?,
        mois,
        jour.parse().ok()?,
        h.parse().ok()?,
        min.parse().ok()?,
        sec.parse().ok()?,
        0,
    );
    d.ok().map(|d| d.unix_time())
}

// MARK: - Retirer

/// Ce qu'on retire.
#[derive(Debug, Clone)]
pub struct DemandeRetrait {
    /// Le plugin.
    pub id: String,
    /// La version ; `None` : toutes, passées et à venir.
    pub version: Option<String>,
    /// Pourquoi, dans les deux langues : l'app le montre.
    pub raison: Textes,
    /// La personne accepte qu'une version sans empreinte connue ne soit retirée que par son nom.
    pub sans_empreinte: bool,
}

/// La copie la plus récente.
#[must_use]
pub fn le_plus_recent<'a>(copies: &[&'a Signe]) -> Option<&'a Signe> {
    copies.iter().copied().max_by_key(|s| s.index.genere)
}

/// Ce que `connus` retire et que `ici` ne retire pas.
#[must_use]
pub fn manquants(connus: &[Retrait], ici: &[Retrait]) -> Vec<Retrait> {
    let toutes = |id: &str| ici.iter().any(|a| a.id == id && a.versions == VersionsRetirees::Toutes);
    connus
        .iter()
        .filter(|r| !toutes(&r.id))
        .filter_map(|r| {
            let versions = match &r.versions {
                VersionsRetirees::Toutes => VersionsRetirees::Toutes,
                VersionsRetirees::Liste(l) => {
                    let l: Vec<String> = l.iter().filter(|v| !ici.iter().any(|a| a.vise(&r.id, v))).cloned().collect();
                    if l.is_empty() {
                        return None;
                    }
                    VersionsRetirees::Liste(l)
                }
            };
            Some(Retrait { versions, ..r.clone() })
        })
        .collect()
}

/// Ajoute ce qui manque. Une version ne se vise pas deux fois, la liste serait illisible : « toutes » remplace celles qui l'étaient déjà.
fn unir(ici: &mut Vec<Retrait>, connus: &[Retrait]) -> Vec<Retrait> {
    let ajoutes = manquants(connus, ici);
    for r in &ajoutes {
        let mut r = r.clone();
        if r.versions == VersionsRetirees::Toutes {
            for a in ici.extract_if(.., |a| a.id == r.id) {
                joindre(&mut r.modules, a.modules);
                r.modules_inconnus |= a.modules_inconnus;
            }
        }
        ici.push(r);
    }
    ajoutes
}

/// Reprend les empreintes qu'une autre copie signée porte pour les mêmes retraits.
fn unir_modules(ici: &mut [Retrait], connus: &[Retrait]) -> bool {
    let mut change = false;
    for r in connus {
        let neufs: Vec<String> =
            r.modules.iter().filter(|m| !ici.iter().any(|a| a.id == r.id && a.arrete_module(m))).cloned().collect();
        let vise = |a: &&mut Retrait| versions(r).iter().any(|v| a.vise(&r.id, v));
        if !neufs.is_empty()
            && let Some(a) = ici.iter_mut().find(vise)
        {
            joindre(&mut a.modules, neufs);
            change = true;
        }
    }
    change
}

/// Des retraits, tels qu'on les nomme.
#[must_use]
pub fn nommes(l: &[Retrait]) -> String {
    l.iter().flat_map(|r| versions(r).into_iter().map(|v| format!("{}@{v}", r.id))).collect::<Vec<_>>().join(", ")
}

/// La plus récente des `copies`, moins ce qu'on retire. Un retrait ne dépend ni du site ni de la forge ; ce qu'il trouve en plus, il le
/// garde : aucun retrait connu ne se perd, quelle que soit la copie qui le porte. Un retrait déjà fait rend la même liste redatée, pour
/// qu'un envoi raté se refasse par la même commande.
///
/// # Errors
/// Aucune copie, un identifiant que rien ici ne connaît, une version ou une raison refusée, une empreinte introuvable que la personne n'a
/// pas acceptée d'avance (1).
pub fn retirer(
    copies: &[&Signe],
    accords: &Accords,
    connus: &Modules,
    d: &DemandeRetrait,
    genere: i64,
) -> Resultat<(Vec<u8>, String)> {
    let non = |r: &str| ErreurCli::plugin(format!("Rien n'est retiré : {r}."));
    let base = le_plus_recent(copies).ok_or_else(|| non("je n'ai aucun index, ni ici ni sur le site"))?;
    let connu = |i: &Index| i.fiche(&d.id).is_some() || i.retraits.iter().any(|r| r.id == d.id);
    if !copies.iter().any(|s| connu(&s.index)) && accords.dernier(&d.id).is_none() {
        return Err(non("rien ici ne connaît de plugin de cet identifiant"));
    }
    if d.version.as_deref().is_some_and(|v| VersionSemVer::lire(v).is_err()) {
        return Err(non("la version doit s'écrire comme `1.0.0`"));
    }
    let mut liste = base.index.retraits.clone();
    let mut retrouves = Vec::new();
    let mut completes = false;
    for s in copies {
        retrouves.extend(unir(&mut liste, &s.index.retraits));
        completes |= unir_modules(&mut liste, &s.index.retraits);
    }
    let quoi = format!("{} {}", d.id, d.version.as_deref().unwrap_or("toutes ses versions"));
    let mut demande = Retrait {
        id: d.id.clone(),
        versions: d.version.as_ref().map_or(VersionsRetirees::Toutes, |v| VersionsRetirees::Liste(vec![v.clone()])),
        modules: connus.de(&d.id, d.version.as_deref()),
        modules_inconnus: false,
        raison: d.raison.clone(),
        le: genere,
    };
    let deja = manquants(std::slice::from_ref(&demande), &liste).is_empty();
    // Ce que le retrait n'arrêterait que par son nom et sa version.
    let sans: Vec<&str> = match d.version.as_deref() {
        _ if deja => Vec::new(),
        Some(v) if demande.modules.is_empty() => vec![v],
        Some(_) => Vec::new(),
        None => {
            let mut v = accords.versions(&d.id);
            v.retain(|v| connus.de(&d.id, Some(v)).is_empty() && !liste.iter().any(|r| r.vise(&d.id, v)));
            if v.is_empty() && demande.modules.is_empty() && !liste.iter().any(|r| r.id == d.id) {
                v.push("toutes");
            }
            v
        }
    };
    if !sans.is_empty() && !d.sans_empreinte {
        return Err(non(&format!(
            "je ne connais pas l'empreinte du module de {} ({}). Le même fichier, sous un autre nom, continuerait de tourner. Si c'est \
             voulu, relance avec --sans-empreinte",
            d.id,
            sans.join(", ")
        )));
    }
    demande.modules_inconnus = !sans.is_empty();
    unir(&mut liste, &[demande]);
    for r in liste.iter_mut().filter(|r| r.id == d.id) {
        completes |= connus.completer(r);
    }
    let mut dit =
        if deja { format!("Déjà retiré ici : {quoi}. Je le renvoie.") } else { format!("Retiré : {quoi}.") };
    if !sans.is_empty() {
        dit.push_str(&format!(" SANS EMPREINTE, par son nom seulement : {}.", sans.join(", ")));
    }
    if !retrouves.is_empty() {
        dit.push_str(&format!(" Gardé aussi, d'une autre copie : {}.", nommes(&retrouves)));
    }
    // La personne voit ce qu'elle arrête de plus que l'index d'avant.
    for m in modules::absentes(&liste, &base.index.retraits) {
        dit.push_str(&format!("\n  empreinte ajoutée : {m}"));
    }
    if deja && retrouves.is_empty() && !completes {
        return Ok((redater(base, genere)?, dit));
    }
    let casse = || ErreurCli::plugin("L'index ne se relit pas.");
    let mut v = json::lire(&base.octets, TAILLE_MAX_INDEX).map_err(|_| casse())?;
    let o = v.as_object_mut().ok_or_else(casse)?;
    // Un index ne propose pas une version qu'il retire.
    o.get_mut("plugins").and_then(Value::as_array_mut).ok_or_else(casse)?.retain(|f| {
        let champ = |c: &str| f.get(c).and_then(Value::as_str).unwrap_or_default();
        !liste.iter().any(|r| r.vise(champ("id"), champ("version")))
    });
    o.insert("retraits".to_owned(), liste.iter().map(Retrait::en_json).collect());
    o.insert("genere".to_owned(), genere.into());
    let mut octets = serde_json::to_vec(&v).map_err(|_| casse())?;
    octets.push(b'\n');
    Index::depuis_json(&octets).map_err(|e| non(&format!("l'index serait refusé ({e})")))?;
    Ok((octets, dit))
}

// MARK: - La forge

fn texte(c: &Path) -> Resultat<Option<String>> {
    match std::fs::read_to_string(c) {
        Ok(t) => Ok(Some(t)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(ErreurCli::lecture(c, &e)),
    }
}

/// Les versions qu'un retrait vise, telles que `--lever` les nomme.
#[must_use]
pub fn versions(r: &Retrait) -> Vec<&str> {
    match &r.versions {
        VersionsRetirees::Toutes => vec!["toutes"],
        VersionsRetirees::Liste(l) => l.iter().map(String::as_str).collect(),
    }
}

/// Recopie les retraits voulus dans le dépôt public, et y enlève la fiche de ce plugin si sa version est visée. Ne touche à rien d'autre :
/// un retrait que la forge porte et pas l'index voulu y reste, et `conforme` le nommera. Rend le message du commit, qui dit ce que la
/// personne a choisi de retirer sans empreinte.
///
/// # Errors
/// Le disque ne répond pas.
pub fn deposer_retraits(depot: &Path, voulu: &Index, id: &str) -> Resultat<String> {
    let chemin = depot.join("retraits.toml");
    let mut liste = voulu.retraits.clone();
    let forge = lire_retraits(&texte(&chemin)?.unwrap_or_default(), i64::MAX)?;
    unir(&mut liste, &forge);
    let ecrit = super::accord::retraits_toml(&liste);
    if lire_retraits(&ecrit, i64::MAX)? != liste {
        return Err(ErreurCli::appel("Le fichier des retraits écrit ne se relit pas."));
    }
    poser(&chemin, ecrit.as_bytes())?;
    let fiche = depot.join("plugins").join(format!("{id}.toml"));
    if let Some(t) = texte(&fiche)?
        && lire_fiche_source(&t).is_ok_and(|f| voulu.retrait(id, &f.version).is_some())
    {
        std::fs::remove_file(&fiche).map_err(|e| ErreurCli::ecriture(&fiche, &e))?;
    }
    let sans: Vec<&str> = voulu
        .retraits
        .iter()
        .filter(|r| r.id == id && r.modules_inconnus)
        .flat_map(versions)
        .filter(|v| {
            // « Toutes » hérite l'aveu d'une version déjà retirée ainsi : ce choix-là est déjà écrit.
            let deja = |f: &&Retrait| f.id == id && f.modules_inconnus && (*v == "toutes" || versions(f).contains(v));
            !forge.iter().any(|f| deja(&f))
        })
        .collect();
    Ok(if sans.is_empty() {
        format!("Retire {id}")
    } else {
        format!("Retire {id} (sans empreinte connue, choix explicite : {})", sans.join(", "))
    })
}

/// Le dépôt public ne porte que ce qui a été décidé ici. N'importe qui d'autre peut un jour savoir y écrire : une fiche posée là n'a été
/// lue par personne.
///
/// # Errors
/// Tout ce qui n'a pas d'accord, nommé (1).
pub fn conforme(depot: &Path, voulu: Option<&Index>, accords: &Accords, site: &str, leves: &[String]) -> Resultat<()> {
    let mut ecarts = Vec::new();
    let mut vues = Vec::new();
    let dossier = depot.join("plugins");
    for e in std::fs::read_dir(&dossier).map_err(|e| ErreurCli::lecture(&dossier, &e))? {
        let c = e.map_err(|e| ErreurCli::lecture(&dossier, &e))?.path();
        if c.extension().is_none_or(|x| x != "toml") {
            continue;
        }
        let t = std::fs::read_to_string(&c).map_err(|e| ErreurCli::lecture(&c, &e))?;
        let f = lire_fiche_source(&t)?;
        let qui = format!("{} {}", f.id, f.version);
        if f.wasm != format!("{site}/plugins/m/{}.wasm", f.sha256) {
            ecarts.push(format!("{qui} : son module n'est pas chez nous ({})", super::visible(&f.wasm)));
        }
        // Une fiche déjà voulue, à l'identique, reste : après `reprendre`, les accords peuvent manquer.
        let deja = voulu.and_then(|i| i.fiche(&f.id)).is_some_and(|p| {
            let porte = Value::Object(p.manifeste_brut.clone()).to_string();
            fiche_verifiee(&f, &f.sha256, porte.as_bytes(), i64::MAX).is_ok_and(|n| n == *p)
        });
        if !deja && let Some(raison) = accords.refus(&f.id, &f.version, &t) {
            ecarts.push(format!("{qui} : {raison}"));
        }
        vues.push(f.id);
    }
    for f in voulu.map_or(&[][..], |i| &i.fiches).iter().filter(|f| !vues.contains(&f.id)) {
        ecarts.push(format!("{} {} : sa fiche a disparu de la forge sans `retirer`", f.id, f.version));
    }
    let forge = lire_retraits(&texte(&depot.join("retraits.toml"))?.unwrap_or_default(), i64::MAX)?;
    let voulus = voulu.map_or(&[][..], |i| &i.retraits);
    let porte = |l: &[Retrait], r: &Retrait, v: &str| {
        l.iter().any(|a| a.id == r.id && a.raison == r.raison && versions(a).contains(&v))
    };
    for (r, v) in forge.iter().flat_map(|r| versions(r).into_iter().map(move |v| (r, v))) {
        if !porte(voulus, r, v) {
            ecarts.push(format!("{}@{v} : retiré sur la forge, pas ici ; passe par `retirer`", r.id));
        }
    }
    for (r, v) in voulus.iter().flat_map(|r| versions(r).into_iter().map(move |v| (r, v))) {
        if !porte(&forge, r, v) && !leves.contains(&format!("{}@{v}", r.id)) {
            ecarts.push(format!("{}@{v} : retiré ici, pas sur la forge ; relance la même commande `retirer`", r.id));
        }
    }
    if ecarts.is_empty() {
        return Ok(());
    }
    ecarts.sort();
    Err(ErreurCli::plugin(format!(
        "Rien n'est publié, la forge ne dit pas ce qui a été décidé ici. {}.",
        ecarts.join(" ; ")
    )))
}

// MARK: - Reprendre

/// L'empreinte d'un index signé, telle qu'une personne la recopie.
#[must_use]
pub fn empreinte_de(s: &Signe) -> String {
    empreinte(&s.valeur())
}

/// Repart de `source`, quand le voulu est perdu ou vieux. La seule fois où un index venu du site peut devenir le voulu : il est signé, rien
/// de ce qu'on sait ici ne le dit dépassé, et une personne a lu ce qu'il contient avant d'en recopier l'empreinte.
/// `forge` : les retraits que porte le clone du dépôt public. Il n'est pas de confiance : il peut arrêter la reprise, jamais y ajouter.
///
/// # Errors
/// Le voulu va bien, l'empreinte n'est pas celle-là, l'index est plus ancien que le dernier confirmé, ou il perd un retrait ou une empreinte connus (1).
pub fn reprendre(
    chemin: &Path,
    source: &Signe,
    confirme: Option<&Signe>,
    forge: &[Retrait],
    donnee: &str,
    cle: &[u8; 32],
) -> Resultat<()> {
    let non = |r: String| Err(ErreurCli::plugin(format!("Rien n'est repris : {r}.")));
    if lire(chemin, cle).is_ok_and(|v| !devance(source, &v)) {
        return Err(ErreurCli::plugin("Rien à reprendre : l'index voulu d'ici est bon, et c'est lui qui compte."));
    }
    if confirme.is_some_and(|c| source.index.genere < c.index.genere) {
        return non("cet index est plus ancien que le dernier confirmé ici".to_owned());
    }
    let confirmes = confirme.map_or(&[][..], |c| &c.index.retraits);
    let mut connus = confirmes.to_vec();
    unir(&mut connus, forge);
    let perdus = manquants(&connus, &source.index.retraits);
    if !perdus.is_empty() {
        return non(format!(
            "il perdrait {}. Refais d'abord chacun de ces retraits par `retirer`, qui repart de lui",
            nommes(&perdus)
        ));
    }
    // Le même retrait, avec moins de modules : les noms et les versions ne le montrent pas. `unir` ne joint pas les empreintes.
    let perdues = modules::absentes(&[confirmes, forge].concat(), &source.index.retraits);
    if !perdues.is_empty() {
        return non(format!(
            "il n'arrêterait plus ces empreintes, que le dernier confirmé ou la forge portent : {}. Refais d'abord ces retraits par \
             `retirer`, qui dit les empreintes qu'il remet : seulement celles acceptées ou signées ici",
            perdues.join(", ")
        ));
    }
    if donnee != empreinte_de(source) {
        return non("cette empreinte n'est pas celle de l'index montré".to_owned());
    }
    ecrire(chemin, source)
}
