//! Dire un manifeste et une réponse en phrases : ce que l'hôte comprend, et ce qu'il en ferait.

use dashboard_plugin::filtre::{self, Ouverture};
use dashboard_plugin::fraicheur::{self, Fraicheur};
use dashboard_plugin::manifeste::{ActionAutorisee, Manifeste, Transport};
use dashboard_plugin::reponse::{ActionDemandee, Donnees, Reponse};
use dashboard_plugin::secret::HotesSecret;

/// Une réponse dite en lignes, avec ce qui décide du code de sortie.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rapport {
    /// Les lignes à écrire.
    pub lignes: Vec<String>,
    /// La fraîcheur était-elle jugée (un plugin qu'on vient de lancer) ou seulement dite (une réponse gardée) ?
    pub juge: bool,
    /// La réponse est-elle fraîche à l'instant jugé ?
    pub frais: bool,
    /// Combien d'actions demandées le manifeste ne permet pas.
    pub actions_refusees: usize,
    /// Combien d'objets riches citent une commande que le manifeste refuse (le Dashboard les dessine sans geste).
    pub objets_refuses: usize,
}

/// Le manifeste en quelques lignes.
#[must_use]
pub fn manifeste(m: &Manifeste, dossier: &str) -> Vec<String> {
    let formes = m.formes.iter().map(|f| f.as_str()).collect::<Vec<_>>().join(", ");
    let transport = match m.transport_resolu(dossier) {
        Transport::Exec { argv } => format!("exec : {}", argv.join(" ")),
        Transport::Http { url, .. } => format!("http : {url}"),
        Transport::File { chemin } => format!("fichier : {chemin}"),
        Transport::Wasm { module, hotes, .. } => {
            let sites =
                if hotes.is_empty() { "aucun site déclaré".to_owned() } else { format!("lit {}", hotes.join(", ")) };
            format!("wasm : {module}, dans la boîte du Dashboard ; {sites}")
        }
    };
    let seuil = fraicheur::seuil(m.relecture_secondes);
    let mut lignes = vec![
        format!("Plugin      {} ({}) version {}", m.nom, m.id, m.version),
        format!("Composant   {}, formes : {formes} (la première est la préférée)", m.composant.as_str()),
        format!(
            "Lecture     toutes les {} s ; muet au-delà de {}",
            m.relecture_secondes,
            fraicheur::duree_en_phrase(seuil)
        ),
        format!("Transport   {transport}"),
    ];
    // Les jetons : leur NOM et les sites où ils peuvent partir, jamais une valeur (le SDK n'en connaît aucune).
    for s in &m.secrets {
        let hotes = match &s.hotes {
            HotesSecret::Liste(l) => l.join(", "),
            HotesSecret::Adresse(cle) => format!("le site choisi pour le réglage « {cle} »"),
        };
        lignes.push(format!("Jeton       {} (« {} ») : part vers {hotes}", s.nom, s.libelle));
    }
    if let Transport::Http { entetes, .. } | Transport::Wasm { entetes, .. } = &m.transport {
        for (nom, modele) in entetes {
            lignes.push(format!("En-tête     {nom} : {modele}"));
        }
    }
    // Les commandes : ce que le bouton enverra, écrit d'avance ; les en-têtes disent le NOM d'un jeton, jamais sa valeur.
    for c in &m.commandes {
        let corps = if c.corps.is_some() { ", avec un corps JSON" } else { "" };
        lignes.push(format!("Commande    {} (« {} ») : {} {}{corps}", c.id, c.libelle, c.methode.as_str(), c.url));
        for (nom, modele) in &c.entetes {
            lignes.push(format!("              en-tête {nom} : {modele}"));
        }
    }
    if m.actions_autorisees.is_empty() {
        lignes.push("Actions     aucune déclarée : ce plugin ne pourra rien ouvrir".to_owned());
    }
    for a in &m.actions_autorisees {
        lignes.push(match a {
            ActionAutorisee::Url { schemas, hotes } => {
                format!("Actions     adresses {} sur : {}", schemas.join(", "), hotes.join(", "))
            }
            ActionAutorisee::App { ids } => format!("Actions     applications : {}", ids.join(", ")),
        });
    }
    lignes
}

fn facultatif(nom: &str, valeur: Option<&String>) -> Option<String> {
    valeur.map(|v| format!("{nom} « {v} »"))
}

fn donnees(d: &Donnees) -> Vec<String> {
    match d {
        Donnees::Stat(s) => {
            let mut morceaux = vec![format!("valeur « {} »", s.valeur)];
            morceaux.extend(facultatif("unité", s.unite.as_ref()));
            morceaux.extend(facultatif("libellé", s.libelle.as_ref()));
            morceaux.extend(facultatif("détail", s.detail.as_ref()));
            if let Some(t) = s.tendance {
                morceaux.push(format!("tendance {}", t.as_str()));
            }
            vec![format!("Données     stat : {}", morceaux.join(", "))]
        }
        Donnees::Gauge(g) => {
            let mut morceaux =
                vec![format!("{} entre {} et {} ({:.0} %)", g.valeur, g.min, g.max, g.fraction() * 100.0)];
            morceaux.extend(facultatif("libellé", g.libelle.as_ref()));
            morceaux.extend(facultatif("unité", g.unite.as_ref()));
            morceaux.extend(facultatif("texte", g.texte.as_ref()));
            vec![format!("Données     gauge : {}", morceaux.join(", "))]
        }
        Donnees::Status(e) => {
            let mut morceaux = vec![format!("titre « {} »", e.titre)];
            morceaux.extend(facultatif("message", e.message.as_ref()));
            vec![format!("Données     status : {}", morceaux.join(", "))]
        }
        Donnees::Text(t) => {
            let mut morceaux = Vec::new();
            morceaux.extend(facultatif("titre", t.titre.as_ref()));
            morceaux.push(format!("texte « {} »", t.texte.replace('\n', " / ")));
            vec![format!("Données     text : {}", morceaux.join(", "))]
        }
        Donnees::List(l) => {
            let mut lignes = vec![format!(
                "Données     list : {} ligne(s){}",
                l.lignes.len(),
                l.titre.as_ref().map(|t| format!(", titre « {t} »")).unwrap_or_default()
            )];
            for ligne in &l.lignes {
                let valeur = ligne.valeur.as_ref().map(|v| format!(" | {v}")).unwrap_or_default();
                let statut = ligne.statut.map(|s| format!(" | {}", s.as_str())).unwrap_or_default();
                lignes.push(format!("              - {}{valeur}{statut}", ligne.texte));
            }
            lignes
        }
    }
}

fn action(a: &ActionDemandee, m: &Manifeste) -> (String, bool) {
    let (genre, cible) = match a {
        ActionDemandee::Url { url, .. } => ("adresse", url.as_str()),
        ActionDemandee::App { id, .. } => ("application", id.as_str()),
        ActionDemandee::Commande { id } => ("commande", id.as_str()),
        ActionDemandee::Musique { geste } => ("geste de musique", geste.as_str()),
    };
    // Le bouton d'une commande porte le libellé du MANIFESTE : la réponse n'en écrit aucun.
    let libelle = match a {
        ActionDemandee::Commande { id } => m.commandes.iter().find(|c| &c.id == id).map(|c| c.libelle.clone()),
        _ => a.label().map(str::to_owned),
    }
    .unwrap_or_else(|| cible.to_owned());
    match filtre::evaluer(a, &m.actions_autorisees, &m.commandes, &m.points) {
        Ok(Ouverture::Url(_) | Ouverture::App(_) | Ouverture::Commande(_) | Ouverture::Musique(_)) => {
            (format!("              - « {libelle} » : accordée ({genre} {cible})"), true)
        }
        Err(refus) => (format!("              - « {libelle} » : REFUSÉE, {}", refus.phrase()), false),
    }
}

/// Une réponse lue, dite en lignes. `maintenant` est l'heure de CE Mac (secondes depuis 1970) ; `juger_fraicheur`
/// dit si une réponse périmée est un défaut (un plugin qu'on vient de lancer) ou seulement une information (un
/// fichier gardé depuis hier).
#[must_use]
pub fn reponse(r: &Reponse, m: &Manifeste, maintenant: i64, juger_fraicheur: bool) -> Rapport {
    let f = fraicheur::evaluer(Some(r.generated_at_epoch), m.relecture_secondes, maintenant);
    let ligne_fraicheur = match f {
        Fraicheur::Frais { age_s } => format!("Fraîcheur   frais, écrite il y a {}", fraicheur::duree_en_phrase(age_s)),
        autre => format!(
            "Fraîcheur   {}{}",
            autre.phrase().unwrap_or_default(),
            if juger_fraicheur {
                " : le Dashboard grise ce plugin"
            } else {
                " (réponse ancienne : fraîcheur non jugée)"
            }
        ),
    };
    let mut lignes = vec![format!("Statut      {}", r.statut.as_str()), ligne_fraicheur];
    lignes.extend(donnees(&r.donnees));
    let mut refusees = 0;
    if r.actions.is_empty() {
        lignes.push("Actions     aucune demandée".to_owned());
    } else {
        lignes.push(format!("Actions     {} demandée(s)", r.actions.len()));
        for a in &r.actions {
            let (ligne, accordee) = action(a, m);
            lignes.push(ligne);
            if !accordee {
                refusees += 1;
            }
        }
    }
    let (lignes_objets, objets_refuses) = objets(r);
    lignes.extend(lignes_objets);
    Rapport { lignes, juge: juger_fraicheur, frais: f.est_frais(), actions_refusees: refusees, objets_refuses }
}

/// Les objets riches (contrat 2), déjà confrontés au manifeste (`lecture::reponse`) : ce que le Dashboard dessine et
/// les commandes que chacun envoie, ou la phrase de son refus. Sans cette ligne, l'auteur d'un plugin de maison ne voit
/// rien de ce qui fait sa carte : les lignes de `donnees` ne sont que le texte de repli.
fn objets(r: &Reponse) -> (Vec<String>, usize) {
    if r.commandes_riches.is_empty() {
        return (Vec::new(), 0);
    }
    let mut lignes = vec![format!("Objets      {} élément(s) riche(s)", r.commandes_riches.len())];
    let mut refuses = 0;
    for e in &r.commandes_riches {
        let mut quoi = vec![e.composant().to_owned()];
        quoi.extend(e.piece.as_ref().map(|p| format!("pièce « {p} »")));
        quoi.extend(e.entite.as_ref().map(|en| format!("entité {en}")));
        let tete = format!("              - « {} » ({})", e.libelle, quoi.join(", "));
        if let Some(refus) = &e.refus {
            refuses += 1;
            lignes.push(format!("{tete} : REFUSÉ, {}", refus.phrase()));
        } else {
            let citees = e.commandes_citees();
            let gestes =
                if citees.is_empty() { "aucun geste".to_owned() } else { format!("commandes {}", citees.join(", ")) };
            lignes.push(format!("{tete} : {gestes}"));
        }
    }
    (lignes, refuses)
}

/// La version de l'UNITÉ d'un thème ou d'un gabarit (jamais le `schema` ni le `theme` : la version du FORMAT) : dite, ou
/// « non versionné » quand son auteur ne l'a pas écrite (V1.9, PLAN §1.9 D-V6).
fn ligne_version(version: Option<&str>) -> String {
    version.map_or_else(|| "  version : non versionné".to_string(), |v| format!("  version : {v}"))
}

/// Un gabarit valide en lignes : son nom, sa version, puis pour chaque surface décrite ses blocs dans l'ordre, avec leur
/// place `[colonne, ligne, colonnes, lignes]`, et celle que le Dashboard garde.
#[must_use]
pub fn gabarit(g: &dashboard_plugin::gabarit_musique::Gabarit) -> Vec<String> {
    use dashboard_plugin::gabarit_musique::Surface;
    let mut lignes = vec![format!("Gabarit « {} »", g.nom), ligne_version(g.version.as_deref())];
    for s in Surface::TOUTES {
        match g.blocs(s) {
            Some(blocs) => {
                let dits = blocs
                    .iter()
                    .map(|p| format!("{} [{}, {}, {}, {}]", p.bloc.nom(), p.colonne, p.ligne, p.colonnes, p.lignes))
                    .collect::<Vec<_>>()
                    .join(" ; ");
                lignes.push(format!("  {} : {dits}", s.nom()));
            }
            None => lignes.push(format!("  {} : le dessin du Dashboard", s.nom())),
        }
    }
    lignes
}

/// Un thème valide en lignes : son nom, les contrastes mesurés dans chaque mode, ses deux familles.
#[must_use]
pub fn theme(t: &dashboard_plugin::theme::Theme) -> Vec<String> {
    use dashboard_plugin::theme::{Mode, REGLES, contraste, ratio_en_texte};
    let mut lignes = vec![format!("Thème « {} »", t.nom), ligne_version(t.version.as_deref())];
    for mode in Mode::TOUS {
        let c = t.couleurs(mode);
        let mesures = REGLES
            .iter()
            .map(|(jeton, sur, requis)| {
                format!(
                    "{} sur {} {}:1 (≥ {})",
                    jeton.nom(),
                    sur.nom(),
                    ratio_en_texte(contraste(c.get(*jeton), c.get(*sur))),
                    ratio_en_texte(*requis)
                )
            })
            .collect::<Vec<_>>()
            .join(" ; ");
        lignes.push(format!("  {} : {mesures}", mode.nom()));
    }
    lignes.push(format!("  polices : titres {}, corps {}", t.titres, t.corps));
    lignes
}
