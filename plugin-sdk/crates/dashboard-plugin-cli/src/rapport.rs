//! Dire un manifeste et une réponse en phrases : ce que l'hôte comprend, et ce qu'il en ferait.

use dashboard_plugin::contrat::Tendance;
use dashboard_plugin::equivalences;
use dashboard_plugin::filtre::{self, CodeRefus, Ouverture};
use dashboard_plugin::fraicheur::{self, Fraicheur};
use dashboard_plugin::json;
use dashboard_plugin::manifeste::{ActionAutorisee, Manifeste, Transport};
use dashboard_plugin::reponse::{ActionDemandee, Donnees, Reponse};
use dashboard_plugin::riche::{CodeRiche, RefusRiche};
use dashboard_plugin::secret::HotesSecret;

use crate::{dit, langue};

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
        Transport::Exec { argv } => dit!("exec : {}", "exec: {}", argv.join(" ")),
        Transport::Http { url, .. } => dit!("http : {url}", "http: {url}"),
        Transport::File { chemin } => dit!("fichier : {chemin}", "file: {chemin}"),
        Transport::Wasm { module, hotes, .. } => {
            let sites = if hotes.is_empty() {
                dit!("aucun site déclaré", "no site declared")
            } else {
                dit!("lit {}", "reads {}", hotes.join(", "))
            };
            dit!(
                "wasm : {module}, dans la boîte du Dashboard ; {sites}",
                "wasm: {module}, in the app's sandbox; {sites}"
            )
        }
    };
    let seuil = fraicheur::seuil(m.relecture_secondes);
    let mut lignes = vec![
        dit!("Plugin      {} ({}) version {}", "Plugin      {} ({}) version {}", m.nom, m.id, m.version),
        dit!(
            "Composant   {}, formes : {formes} (la première est la préférée)",
            "Component   {}, sizes: {formes} (preferred one first)",
            m.composant.as_str()
        ),
        dit!(
            "Lecture     toutes les {} s ; muet au-delà de {}",
            "Refresh     every {} s; silent after {}",
            m.relecture_secondes,
            duree(seuil)
        ),
        dit!("Transport   {transport}", "Transport   {transport}"),
    ];
    // Les jetons : leur NOM et les sites où ils peuvent partir, jamais une valeur (le SDK n'en connaît aucune).
    for s in &m.secrets {
        let hotes = match &s.hotes {
            HotesSecret::Liste(l) => l.join(", "),
            HotesSecret::Adresse(cle) => {
                dit!("le site choisi pour le réglage « {cle} »", "the site chosen in the setting \"{cle}\"")
            }
        };
        lignes.push(dit!(
            "Jeton       {} (« {} ») : part vers {hotes}",
            "Secret      {} (\"{}\"): sent to {hotes}",
            s.nom,
            s.libelle
        ));
    }
    if let Transport::Http { entetes, .. } | Transport::Wasm { entetes, .. } = &m.transport {
        for (nom, modele) in entetes {
            lignes.push(dit!("En-tête     {nom} : {modele}", "Header      {nom}: {modele}"));
        }
    }
    // Les commandes : ce que le bouton enverra, écrit d'avance ; les en-têtes disent le NOM d'un jeton, jamais sa valeur.
    for c in &m.commandes {
        let corps = if c.corps.is_some() { dit!(", avec un corps JSON", ", with a JSON body") } else { String::new() };
        lignes.push(dit!(
            "Commande    {} (« {} ») : {} {}{corps}",
            "Command     {} (\"{}\"): {} {}{corps}",
            c.id,
            c.libelle,
            c.methode.as_str(),
            c.url
        ));
        // Le corps exact, gabarits compris : c'est lui que la capacité de la commande empreint.
        if let Some(corps) = &c.corps {
            let corps = json::canonique(corps);
            lignes.push(dit!("              corps : {corps}", "              body: {corps}"));
        }
        for (nom, modele) in &c.entetes {
            lignes.push(dit!("              en-tête {nom} : {modele}", "              header {nom}: {modele}"));
        }
        if c.sur_element() {
            let familles = c.domaines.iter().map(|d| d.as_str()).collect::<Vec<_>>().join(", ");
            lignes.push(dit!(
                "              pilote l'élément touché, de ces familles : {familles}",
                "              controls the item someone touches, in these domains: {familles}"
            ));
        }
    }
    // Les lectures déclarées partent SANS toucher : leur contenu se lit ici, comme sur l'écran d'approbation.
    for l in &m.lectures {
        lignes.push(dit!("Lecture     {} : {} {}", "Read        {}: {} {}", l.id, l.methode.as_str(), l.url));
        if let Some(corps) = l.corps_envoye() {
            lignes.push(dit!("              contenu fixe : {corps}", "              fixed content: {corps}"));
        }
        for (nom, modele) in &l.entetes {
            lignes.push(dit!("              en-tête {nom} : {modele}", "              header {nom}: {modele}"));
        }
    }
    if m.actions_autorisees.is_empty() {
        lignes.push(dit!(
            "Actions     aucune déclarée : ce plugin ne pourra rien ouvrir",
            "Actions     none declared: this plugin can't open anything"
        ));
    }
    for a in &m.actions_autorisees {
        lignes.push(match a {
            ActionAutorisee::Url { schemas, hotes } => {
                dit!(
                    "Actions     adresses {} sur : {}",
                    "Actions     addresses {} on: {}",
                    schemas.join(", "),
                    hotes.join(", ")
                )
            }
            ActionAutorisee::App { ids } => {
                dit!("Actions     applications : {}", "Actions     apps: {}", ids.join(", "))
            }
        });
    }
    lignes
}

/// Une durée dite dans la langue choisie (seul le jour n'a pas la même abréviation).
fn duree(secondes: i64) -> String {
    let d = fraicheur::duree_en_phrase(secondes);
    match d.strip_suffix(" j") {
        Some(jours) if langue::anglais() => format!("{jours} d"),
        _ => d,
    }
}

fn phrase_muet(f: Fraicheur) -> String {
    match f {
        Fraicheur::Perime { age_s } if langue::anglais() => format!("silent for {}", duree(age_s)),
        Fraicheur::HorlogeEnAvance { ecart_s } if langue::anglais() => {
            format!("the plugin's clock is {} ahead", duree(ecart_s))
        }
        autre => autre.phrase().unwrap_or_default(),
    }
}

/// Un champ facultatif : son nom français, qui se dit en anglais par la table du contrat.
fn facultatif(nom: &str, valeur: Option<&String>) -> Option<String> {
    valeur.map(|v| {
        if langue::anglais() {
            let sans_accent = nom.replace('é', "e");
            format!("{} \"{v}\"", equivalences::cle_anglaise(&sans_accent))
        } else {
            format!("{nom} « {v} »")
        }
    })
}

fn donnees(d: &Donnees) -> Vec<String> {
    match d {
        Donnees::Stat(s) => {
            let mut morceaux = vec![dit!("valeur « {} »", "value \"{}\"", s.valeur)];
            morceaux.extend(facultatif("unité", s.unite.as_ref()));
            morceaux.extend(facultatif("libellé", s.libelle.as_ref()));
            morceaux.extend(facultatif("détail", s.detail.as_ref()));
            if let Some(t) = s.tendance {
                let anglaise = match t {
                    Tendance::Hausse => "up",
                    Tendance::Baisse => "down",
                    Tendance::Stable => "flat",
                };
                morceaux.push(if langue::anglais() {
                    format!("trend {anglaise}")
                } else {
                    format!("tendance {}", t.as_str())
                });
            }
            vec![dit!("Données     stat : {}", "Data        stat: {}", morceaux.join(", "))]
        }
        Donnees::Gauge(g) => {
            let mut morceaux = vec![dit!(
                "{} entre {} et {} ({:.0} %)",
                "{} between {} and {} ({:.0}%)",
                g.valeur,
                g.min,
                g.max,
                g.fraction() * 100.0
            )];
            morceaux.extend(facultatif("libellé", g.libelle.as_ref()));
            morceaux.extend(facultatif("unité", g.unite.as_ref()));
            morceaux.extend(facultatif("texte", g.texte.as_ref()));
            vec![dit!("Données     gauge : {}", "Data        gauge: {}", morceaux.join(", "))]
        }
        Donnees::Status(e) => {
            let mut morceaux = vec![dit!("titre « {} »", "title \"{}\"", e.titre)];
            morceaux.extend(facultatif("message", e.message.as_ref()));
            vec![dit!("Données     status : {}", "Data        status: {}", morceaux.join(", "))]
        }
        Donnees::Text(t) => {
            let mut morceaux = Vec::new();
            morceaux.extend(facultatif("titre", t.titre.as_ref()));
            morceaux.push(dit!("texte « {} »", "text \"{}\"", t.texte.replace('\n', " / ")));
            vec![dit!("Données     text : {}", "Data        text: {}", morceaux.join(", "))]
        }
        Donnees::List(l) => {
            let mut lignes = vec![dit!(
                "Données     list : {} ligne(s){}",
                "Data        list: {} line(s){}",
                l.lignes.len(),
                l.titre.as_ref().map(|t| dit!(", titre « {t} »", ", title \"{t}\"")).unwrap_or_default()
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
        ActionDemandee::Url { url, .. } => (dit!("adresse", "address"), url.as_str()),
        ActionDemandee::App { id, .. } => (dit!("application", "app"), id.as_str()),
        ActionDemandee::Commande { id } => (dit!("commande", "command"), id.as_str()),
        ActionDemandee::Musique { geste } => (dit!("geste de musique", "music gesture"), geste.as_str()),
    };
    // Le bouton d'une commande porte le libellé du MANIFESTE : la réponse n'en écrit aucun.
    let libelle = match a {
        ActionDemandee::Commande { id } => m.commandes.iter().find(|c| &c.id == id).map(|c| c.libelle.clone()),
        _ => a.label().map(str::to_owned),
    }
    .unwrap_or_else(|| cible.to_owned());
    match filtre::evaluer(a, &m.actions_autorisees, &m.commandes, &m.points) {
        Ok(Ouverture::Url(_) | Ouverture::App(_) | Ouverture::Commande(_) | Ouverture::Musique(_)) => (
            dit!(
                "              - « {libelle} » : accordée ({genre} {cible})",
                "              - \"{libelle}\": allowed ({genre} {cible})"
            ),
            true,
        ),
        Err(refus) => (
            dit!(
                "              - « {libelle} » : REFUSÉE, {}",
                "              - \"{libelle}\": REFUSED, {}",
                phrase_du_filtre(&refus)
            ),
            false,
        ),
    }
}

fn phrase_du_filtre(r: &filtre::Refus) -> String {
    if !langue::anglais() {
        return r.phrase();
    }
    let d = r.detail.as_ref().map(|d| format!(" (\"{d}\")")).unwrap_or_default();
    match r.code {
        CodeRefus::SchemaInterdit => format!("a plugin never opens this kind of address{d}."),
        CodeRefus::UrlInvalide => format!("the address isn't valid{d}."),
        CodeRefus::ActionNonDeclaree => "\"allowed_actions\" doesn't declare this kind of action.".to_owned(),
        CodeRefus::SchemaHorsManifeste => format!("\"allowed_actions\" doesn't allow this address scheme{d}."),
        CodeRefus::HoteHorsManifeste => format!("\"allowed_actions\" doesn't allow this site{d}."),
        CodeRefus::AppInvalide => format!("the app identifier isn't valid{d}."),
        CodeRefus::AppHorsManifeste => format!("\"allowed_actions\" doesn't allow this app{d}."),
        CodeRefus::CommandeHorsManifeste => format!("the manifest doesn't declare this command{d}."),
        CodeRefus::CommandeSurElement => {
            format!("this command controls the item someone touches, and a plain button shows none{d}.")
        }
    }
}

fn phrase_de_l_objet(r: &RefusRiche) -> String {
    if !langue::anglais() {
        return r.phrase();
    }
    let d = &r.detail;
    match r.code {
        CodeRiche::CommandeHorsManifeste => format!("the manifest doesn't declare the command \"{d}\"."),
        CodeRiche::CommandeAvecValeur => format!("the command \"{d}\" expects a value: it isn't a plain button."),
        CodeRiche::CommandeSansValeur => format!("the command \"{d}\" doesn't set the value this component needs."),
        CodeRiche::CommandeManquante => "this component needs a command that the answer doesn't name.".to_owned(),
        CodeRiche::EntiteManquante => {
            format!("the command \"{d}\" controls the item someone touches: this item needs an \"entity\".")
        }
        CodeRiche::EntiteHorsDomaines => {
            format!("the command \"{d}\" doesn't declare this entity's domain in \"domains\".")
        }
    }
}

/// Une réponse lue, dite en lignes. `maintenant` est l'heure de CE Mac (secondes depuis 1970) ; `juger_fraicheur`
/// dit si une réponse périmée est un défaut (un plugin qu'on vient de lancer) ou seulement une information (un
/// fichier gardé depuis hier).
#[must_use]
pub fn reponse(r: &Reponse, m: &Manifeste, maintenant: i64, juger_fraicheur: bool) -> Rapport {
    let f = fraicheur::evaluer(Some(r.generated_at_epoch), m.relecture_secondes, maintenant);
    let ligne_fraicheur = match f {
        Fraicheur::Frais { age_s } => {
            dit!("Fraîcheur   frais, écrite il y a {}", "Freshness   fresh, written {} ago", duree(age_s))
        }
        autre => dit!(
            "Fraîcheur   {}{}",
            "Freshness   {}{}",
            phrase_muet(autre),
            if juger_fraicheur {
                dit!(" : le Dashboard grise ce plugin", ": the app greys this plugin out")
            } else {
                dit!(" (réponse ancienne : fraîcheur non jugée)", " (saved answer: freshness not judged)")
            }
        ),
    };
    let mut lignes = vec![dit!("Statut      {}", "Status      {}", r.statut.as_str()), ligne_fraicheur];
    lignes.extend(donnees(&r.donnees));
    let mut refusees = 0;
    if r.actions.is_empty() {
        lignes.push(dit!("Actions     aucune demandée", "Actions     none requested"));
    } else {
        lignes.push(dit!("Actions     {} demandée(s)", "Actions     {} requested", r.actions.len()));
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
    let mut lignes =
        vec![dit!("Objets      {} élément(s) riche(s)", "Controls    {} rich control(s)", r.commandes_riches.len())];
    let mut refuses = 0;
    for e in &r.commandes_riches {
        let mut quoi = vec![e.composant().to_owned()];
        quoi.extend(e.piece.as_ref().map(|p| dit!("pièce « {p} »", "room \"{p}\"")));
        quoi.extend(e.entite.as_ref().map(|en| dit!("entité {en}", "entity {en}")));
        let tete = dit!("              - « {} » ({})", "              - \"{}\" ({})", e.libelle, quoi.join(", "));
        if let Some(refus) = &e.refus {
            refuses += 1;
            lignes.push(dit!("{tete} : REFUSÉ, {}", "{tete}: REFUSED, {}", phrase_de_l_objet(refus)));
        } else {
            let citees = e.commandes_citees();
            let gestes = if citees.is_empty() {
                dit!("aucun geste", "no gesture")
            } else {
                dit!("commandes {}", "commands {}", citees.join(", "))
            };
            lignes.push(dit!("{tete} : {gestes}", "{tete}: {gestes}"));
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
