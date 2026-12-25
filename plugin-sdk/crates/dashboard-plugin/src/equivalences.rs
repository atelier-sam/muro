//! Les clés ANGLAISES du contrat : une seule table, appliquée une seule fois, avant toute lecture.
//!
//! Le contrat est né en français (`nom`, `composant`, `donnees`…) et ses clés françaises restent valables pour toujours.
//! Chaque clé et chaque mot fermé a aussi son écriture anglaise (`name`, `component`, `data`…). Plutôt que d'apprendre
//! deux langues à chaque lecteur du contrat, l'arbre est ramené au français juste après l'analyse stricte du JSON : les
//! règles, les bornes et les codes de refus n'existent donc qu'une fois.
//!
//! - Les octets du fichier ne changent jamais : c'est sur eux que porte l'approbation de la personne.
//! - Les deux écritures de la même clé dans le même objet sont un refus (`cle_en_double`) : en choisir une serait deviner.
//! - La table suit la FORME du contrat (le type de chaque objet), jamais le nom seul : `text` ne veut rien dire dans le
//!   corps d'une commande, dont les clés appartiennent au serveur qui le reçoit.
//!
//! La même table est écrite dans `EquivalencesPlugin.swift` ; `vecteurs/equivalences.json` prouve que les deux sont égales.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::LazyLock;

use serde_json::{Map, Value, json};

use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::reglage::cle_valide;

/// La table. Une ligne par type, `français=anglais`, `>type` dit de quel type est la valeur :
/// `@` un objet, `#` un mot d'une liste fermée, `*` un objet dont les CLÉS sont libres, `~` un texte où remplacer des
/// gabarits (à toute profondeur ; `.x}` : la fin d'un gabarit de réglage, derrière sa clé), `^` un début de texte à
/// remplacer. Une liste a le type de ses éléments.
pub const TABLE: &str = "\
@manifeste nom=name nom_traduit=translated_name composant=component formes=sizes transport>transport relecture_s=refresh_s actions_autorisees=allowed_actions>autorisation reglages=settings>reglage secrets>secret commandes=commands>commande lectures=reads>lecture_declaree abonnement=subscription>abonnement points>points connecteurs=connectors choregraphie=choreography>choregraphie
@transport argv>dossier chemin=path>dossier url>gabarits hotes=hosts entetes=headers>gabarits
@autorisation schemas=schemes hotes=hosts
@reglage cle=key type>type_reglage libelle=label requis=required choix=choices defaut=default aide=help
@secret nom=name libelle=label hotes=hosts>site oauth2>oauth2 aide=help
@oauth2 autorisation=authorization jeton=token portees=scopes
@commande libelle=label methode=method url>gabarits corps=body>gabarits parametres=parameters>parametres domaines=domains entetes=headers>gabarits
@lecture_declaree methode=method url>gabarits corps=body entetes=headers>gabarits
@parametre type>type_parametre pas=step
@abonnement hote=host>site securise=secure attributs=attributes
@points remplit=provides>point lit=reads>point commande=controls>point
@choregraphie lecture=play>effet pause>effet
@reponse donnees=data>donnees actions>action commandes_riches=rich_controls>riche musique=music>musique carte=card>carte
@donnees valeur=value unite=unit libelle=label tendance=trend>tendance texte=text titre=title lignes=lines>ligne
@ligne texte=text valeur=value statut=status places=slots>place
@action type>type_action geste=gesture>geste
@musique lecture=playback>lecture
@lecture titre=title artiste=artist en_lecture=playing duree_s=duration_s pochette=artwork cle=key
@carte phrase=sentence>piece frise=timeline>frise colonnes=columns>colonne pied=footer>piece
@frise debut=start fin=end maintenant=now rails=tracks>rail
@rail libelle=label plages=spans>plage
@plage debut=start fin=end nature=kind>nature libelle=label
@colonne titre=title sous_titre=subtitle icone=icon pieces=blocks>piece
@piece type>type_piece titre=title texte=text suite=ending statut=status places=slots>place lignes=lines>ligne_carte autres=others pied=footer valeurs=values libelles=labels surlignee=highlighted legende=caption details>detail chiffres=figures>detail
@place cle=key etat=state>etat_place titre=title precision=note duree=duration icone=icon courte=short details>detail
@ligne_carte cle=key rang=rank icone=icon titre=title precision=note etiquettes=tags>etiquette duree=duration statut=status details>detail
@detail libelle=label valeur=value
@riche composant=component>type_riche libelle=label piece=room variantes=variants>variante etat=state>etat_riche basculer=toggle regler=set entite=entity icone=icon boutons=buttons>bouton controles=controls>controle
@etat_riche allume=on niveau=level teinte=tint>teinte texte=text valeur=value unite=unit consigne=target mesure=measured ouverture=opening
@bouton commande=command membres=members couleurs=colors
@controle type>type_controle commande=command actif=active valeur=value choisi=selected confirmer=confirm
*parametres parametre
#type_reglage texte=text nombre=number booleen=boolean choix=choice adresse=address
#type_parametre entier=integer
#point musique.source@1=music.source@1
#effet eveil=wake releve=rise assoupissement=doze figer=freeze effacer=clear aucun=none
#tendance hausse=up baisse=down stable=flat
#type_action commande=command musique=music
#geste lecture=play suivant=next precedent=previous
#nature incertaine=uncertain
#type_piece places=slots liste=list phrase=sentence barres=bars chiffres=figures
#etat_place libre=free prise=taken surveiller=watch panne=down suspendue=paused inconnue=unknown
#etiquette priorite=priority court=short suspendu=paused longue=long a_vide=idle pret=ready equite=fairness
#type_riche variateur=dimmer interrupteur=switch volet=shade accessoire=accessory
#variante remplissage=fill detaillee=detailed interrupteur=switch
#teinte alerte=warning actif=active inactif=inactive
#type_controle bascule=toggle valeur=value choix=choice
~gabarits {reglage.={setting. {valeur.={value. {element.entite}={element.entity} .origine}=.origin}
^dossier {dossier}/={folder}/
^site adresse:=setting:";

/// Le type racine de `plugin.json`.
pub(crate) const MANIFESTE: &str = "manifeste";
/// Le type racine d'une réponse.
pub(crate) const REPONSE: &str = "reponse";

/// Une clé d'un objet du contrat.
struct Champ {
    francais: &'static str,
    /// `None` : le mot est le même dans les deux langues (`transport`).
    anglais: Option<&'static str>,
    /// Le type de sa valeur, s'il y a quelque chose à traduire dedans.
    contenu: Option<&'static str>,
}

enum Genre {
    Objet(Vec<Champ>),
    Mots(Vec<(&'static str, &'static str)>),
    Dictionnaire(&'static str),
    Gabarits(Vec<(&'static str, &'static str)>),
    Debuts(Vec<(&'static str, &'static str)>),
}

/// La table lue une fois. Une ligne illisible est sautée ici, et `la_table_est_bien_ecrite` rougit.
static GENRES: LazyLock<BTreeMap<&'static str, Genre>> =
    LazyLock::new(|| TABLE.lines().filter_map(lire_ligne).collect());

fn paires(mots: &[&'static str]) -> Vec<(&'static str, &'static str)> {
    mots.iter().filter_map(|m| m.split_once('=')).collect()
}

fn lire_ligne(ligne: &'static str) -> Option<(&'static str, Genre)> {
    let mut mots = ligne.split(' ');
    let tete = mots.next()?;
    let mots: Vec<&'static str> = mots.collect();
    let nom = tete.get(1..)?;
    let genre = match tete.chars().next()? {
        '@' => Genre::Objet(
            mots.iter()
                .map(|m| {
                    let (cle, contenu) = m.split_once('>').map_or((*m, None), |(c, t)| (c, Some(t)));
                    let (francais, anglais) = cle.split_once('=').map_or((cle, None), |(f, a)| (f, Some(a)));
                    Champ { francais, anglais, contenu }
                })
                .collect(),
        ),
        '#' => Genre::Mots(paires(&mots)),
        '*' => Genre::Dictionnaire(mots.first()?),
        '~' => Genre::Gabarits(paires(&mots)),
        '^' => Genre::Debuts(paires(&mots)),
        _ => return None,
    };
    Some((nom, genre))
}

/// L'objet racine d'un document, ramené aux clés françaises.
///
/// # Errors
/// `cle_en_double` : un objet porte les deux écritures de la même clé.
pub(crate) fn en_francais(o: &Map<String, Value>, racine: &str) -> Resultat<Map<String, Value>> {
    match GENRES.get(racine) {
        Some(Genre::Objet(champs)) => objet(o, champs),
        _ => Ok(o.clone()),
    }
}

fn objet(o: &Map<String, Value>, champs: &[Champ]) -> Resultat<Map<String, Value>> {
    // Dans l'ordre de la table, pour que les deux langages nomment la même paire quand il y en a plusieurs.
    for c in champs {
        if let Some(anglais) = c.anglais
            && o.contains_key(c.francais)
            && o.contains_key(anglais)
        {
            return Err(ErreurContrat::avec(CodeErreur::CleEnDouble, format!("{} = {anglais}", c.francais)));
        }
    }
    let mut sortie = Map::new();
    for (cle, valeur) in o {
        let champ = champs.iter().find(|c| c.francais == cle || c.anglais == Some(cle.as_str()));
        let nom = champ.map_or(cle.as_str(), |c| c.francais);
        let valeur = match champ.and_then(|c| c.contenu) {
            Some(type_) => traduire(valeur, type_)?,
            None => valeur.clone(),
        };
        sortie.insert(nom.to_owned(), valeur);
    }
    Ok(sortie)
}

/// La profondeur est bornée par le lecteur JSON (`json::PROFONDEUR_MAX`). Une valeur d'un autre genre que celui du
/// contrat (un nombre là où un objet est attendu) passe telle quelle : c'est le lecteur du champ qui la refuse.
fn traduire(v: &Value, type_: &str) -> Resultat<Value> {
    if let Value::Array(l) = v {
        return l.iter().map(|x| traduire(x, type_)).collect::<Resultat<Vec<_>>>().map(Value::Array);
    }
    Ok(match (v, GENRES.get(type_)) {
        (Value::Object(o), Some(Genre::Objet(champs))) => Value::Object(objet(o, champs)?),
        (Value::Object(o), Some(Genre::Dictionnaire(contenu))) => valeurs(o, contenu)?,
        // Un corps de commande, des en-têtes : les clés sont au serveur, seuls les gabarits de leurs textes sont à nous.
        (Value::Object(o), Some(Genre::Gabarits(_))) => valeurs(o, type_)?,
        (Value::String(s), Some(Genre::Mots(mots))) => {
            Value::String(mots.iter().find(|(_, a)| a == s).map_or(s.as_str(), |(f, _)| f).to_owned())
        }
        (Value::String(s), Some(Genre::Gabarits(g))) => Value::String(g.iter().fold(s.clone(), |s, (f, a)| {
            if a.starts_with('.') { traduire_suffixe(&s, a, f) } else { s.replace(a, f) }
        })),
        (Value::String(s), Some(Genre::Debuts(d))) => Value::String(
            d.iter()
                .find_map(|(f, a)| s.strip_prefix(a).map(|reste| format!("{f}{reste}")))
                .unwrap_or_else(|| s.clone()),
        ),
        _ => v.clone(),
    })
}

/// Une paire qui commence par « . » est la FIN d'un gabarit de réglage : elle ne se traduit que derrière une clé
/// (`{reglage.serveur.origin}`). Un réglage, une valeur ou un jeton NOMMÉ « origin » (`{reglage.origin}`) garde son nom. Le
/// début du gabarit est déjà en français : sa paire vient avant dans la table.
fn traduire_suffixe(s: &str, anglais: &str, francais: &str) -> String {
    let mut sortie = String::with_capacity(s.len());
    let mut reste = s;
    while let Some((avant, apres)) = reste.split_once(anglais) {
        sortie.push_str(avant);
        let cle = sortie.rsplit_once('{').and_then(|(_, dedans)| dedans.strip_prefix("reglage."));
        sortie.push_str(if cle.is_some_and(cle_valide) { francais } else { anglais });
        reste = apres;
    }
    sortie.push_str(reste);
    sortie
}

fn valeurs(o: &Map<String, Value>, type_: &str) -> Resultat<Value> {
    o.iter().map(|(k, v)| Ok((k.clone(), traduire(v, type_)?))).collect::<Resultat<Map<_, _>>>().map(Value::Object)
}

// MARK: - Le schéma JSON dans les deux langues

/// Un schéma JSON dérivé des types (donc français), complété de l'écriture anglaise de chaque clé et de chaque mot fermé.
/// La table de la lecture est aussi celle du schéma : un éditeur ne peut pas souligner une clé que le lecteur accepte.
pub(crate) fn schema_bilingue(mut schema: Value, racine: &'static str) -> Value {
    let Some(o) = schema.as_object_mut() else { return schema };
    let mut types = match o.remove("$defs") {
        Some(Value::Object(d)) => d,
        _ => Map::new(),
    };
    let mut faits = BTreeSet::new();
    doubler(o, racine, &mut types, &mut faits);
    o.insert("$defs".to_owned(), Value::Object(types));
    schema
}

fn doubler(
    s: &mut Map<String, Value>,
    type_: &'static str,
    types: &mut Map<String, Value>,
    faits: &mut BTreeSet<(String, &'static str)>,
) {
    // Une définition partagée se complète une fois par type de la table. Elle est retirée le temps de la visite : une
    // définition qui se cite elle-même ne tourne pas en rond.
    if let Some(nom) = s.get("$ref").and_then(Value::as_str).and_then(|r| r.strip_prefix("#/$defs/")).map(str::to_owned)
        && faits.insert((nom.clone(), type_))
        && let Some(Value::Object(mut d)) = types.remove(&nom)
    {
        doubler(&mut d, type_, types, faits);
        types.insert(nom, Value::Object(d));
    }
    for cle in ["anyOf", "oneOf", "allOf"] {
        for v in s.get_mut(cle).and_then(Value::as_array_mut).into_iter().flatten().filter_map(Value::as_object_mut) {
            doubler(v, type_, types, faits);
        }
    }
    if let Some(v) = s.get_mut("items").and_then(Value::as_object_mut) {
        doubler(v, type_, types, faits);
    }
    match GENRES.get(type_) {
        Some(Genre::Objet(champs)) => doubler_les_cles(s, champs, types, faits),
        Some(Genre::Mots(mots)) => {
            let anglais = |v: &Value| mots.iter().find(|(f, _)| v.as_str() == Some(f)).map(|(_, a)| Value::from(*a));
            if let Some(a) = s.get("const").and_then(anglais) {
                let francais = s.remove("const").unwrap_or(Value::Null);
                s.insert("enum".to_owned(), Value::Array(vec![francais, a]));
            }
        }
        Some(Genre::Dictionnaire(contenu)) => {
            if let Some(v) = s.get_mut("additionalProperties").and_then(Value::as_object_mut) {
                doubler(v, contenu, types, faits);
            }
        }
        Some(Genre::Debuts(debuts)) => {
            if let Some(Value::String(motif)) = s.get_mut("pattern") {
                for (f, a) in debuts {
                    if let Some(reste) = motif.strip_prefix(&format!("^{f}")) {
                        *motif = format!("^({f}|{a}){reste}");
                    }
                }
            }
        }
        // Les gabarits d'un texte ne se voient pas dans un schéma.
        Some(Genre::Gabarits(_)) | None => {}
    }
}

fn doubler_les_cles(
    s: &mut Map<String, Value>,
    champs: &'static [Champ],
    types: &mut Map<String, Value>,
    faits: &mut BTreeSet<(String, &'static str)>,
) {
    let mut regles: Vec<Value> = Vec::new();
    for c in champs {
        let Some(proprietes) = s.get_mut("properties").and_then(Value::as_object_mut) else { return };
        let Some(Value::Object(p)) = proprietes.get_mut(c.francais) else { continue };
        if let Some(contenu) = c.contenu {
            doubler(p, contenu, types, faits);
        }
        let Some(anglais) = c.anglais.filter(|a| !proprietes.contains_key(*a)) else { continue };
        let Some(Value::Object(mut double)) = proprietes.get(c.francais).cloned() else { continue };
        double.insert("description".to_owned(), Value::from(format!("The English name of `{}`.", c.francais)));
        proprietes.insert(anglais.to_owned(), Value::Object(double));
        // Obligatoire : l'une OU l'autre. Facultative : jamais les deux (`cle_en_double`).
        let requises = s.get_mut("required").and_then(Value::as_array_mut);
        let requise = requises.is_some_and(|r| {
            let avant = r.len();
            r.retain(|v| v.as_str() != Some(c.francais));
            r.len() < avant
        });
        regles.push(if requise {
            json!({"oneOf": [{"required": [c.francais]}, {"required": [anglais]}]})
        } else {
            json!({"not": {"required": [c.francais, anglais]}})
        });
    }
    if !regles.is_empty() {
        s.insert("allOf".to_owned(), Value::Array(regles));
    }
}

/// L'écriture anglaise d'une clé citée seule dans un refus (`valeur` → `value`), pour les messages anglais ; le mot lui-même
/// s'il n'est pas une clé du contrat. La première ligne de la table qui le connaît gagne.
#[must_use]
pub fn cle_anglaise(francais: &str) -> &str {
    TABLE
        .lines()
        .filter(|l| l.starts_with('@'))
        .flat_map(|l| l.split(' ').skip(1))
        .filter_map(|m| m.split('>').next().and_then(|c| c.split_once('=')))
        .find(|(f, _)| *f == francais)
        .map_or(francais, |(_, a)| a)
}

#[cfg(test)]
#[allow(clippy::panic, clippy::indexing_slicing, reason = "un test qui échoue doit dire pourquoi, en paniquant")]
mod tests {
    use super::*;

    /// Une faute de frappe dans la table ne se voit pas à l'usage : la clé anglaise serait ignorée comme un champ inconnu.
    #[test]
    fn la_table_est_bien_ecrite() {
        assert_eq!(GENRES.len(), TABLE.lines().count(), "une ligne illisible, ou un type écrit deux fois");
        for (nom, genre) in GENRES.iter() {
            let (mots, contenus): (Vec<&str>, Vec<&str>) = match genre {
                Genre::Objet(c) => (
                    c.iter().flat_map(|c| [Some(c.francais), c.anglais]).flatten().collect(),
                    c.iter().filter_map(|c| c.contenu).collect(),
                ),
                Genre::Mots(p) | Genre::Gabarits(p) | Genre::Debuts(p) => {
                    assert!(!p.is_empty(), "{nom} : vide");
                    (p.iter().flat_map(|(f, a)| [*f, *a]).collect(), Vec::new())
                }
                Genre::Dictionnaire(t) => (Vec::new(), vec![t]),
            };
            // Un mot anglais qui serait aussi une clé française du même objet rendrait un vieux plugin ambigu.
            assert_eq!(mots.iter().collect::<BTreeSet<_>>().len(), mots.len(), "{nom} : un mot écrit deux fois");
            for c in contenus {
                assert!(GENRES.contains_key(c), "{nom} : type « {c} » inconnu");
            }
        }
    }

    #[test]
    fn une_cle_citee_dans_un_refus_se_dit_en_anglais() {
        assert_eq!(cle_anglaise("valeur"), "value");
        assert_eq!(cle_anglaise("max"), "max");
    }
}
