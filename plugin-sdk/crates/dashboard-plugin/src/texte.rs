//! Le texte d'un plugin est une DONNÉE : jamais interprété, jamais plus long que la borne de son champ, jamais
//! porteur de caractères qui falsifient l'affichage (contrôles, inversion du sens d'écriture).
//!
//! Même algorithme que `TextePlugin.assainir` (Swift), prouvé par `vecteurs/textes.json`. Les bornes sont en
//! SCALAIRES Unicode (`char`), pas en graphèmes : Swift et Rust comptent de la même façon.

/// Bornes par champ, en scalaires Unicode.
pub mod borne {
    /// Nom du plugin.
    pub const NOM: usize = 40;
    /// Titre d'une carte.
    pub const TITRE: usize = 40;
    /// Libellé d'un chiffre ou d'une jauge.
    pub const LIBELLE: usize = 32;
    /// L'aide de l'auteur sous un champ du formulaire (réglage ou jeton).
    pub const AIDE: usize = 200;
    /// Valeur d'un chiffre.
    pub const VALEUR: usize = 12;
    /// Unité.
    pub const UNITE: usize = 8;
    /// Détail d'un chiffre.
    pub const DETAIL: usize = 64;
    /// Message d'un état.
    pub const MESSAGE: usize = 80;
    /// Texte du composant `text`.
    pub const TEXTE: usize = 280;
    /// Texte d'une ligne de liste.
    pub const LIGNE_TEXTE: usize = 48;
    /// Valeur d'une ligne de liste.
    pub const LIGNE_VALEUR: usize = 16;
    /// Libellé d'un bouton d'action.
    pub const ACTION_LABEL: usize = 24;
    /// Longueur d'une adresse.
    pub const URL: usize = 2048;
    /// Lignes d'une liste.
    pub const LIGNES: usize = 12;
    /// Actions d'une réponse.
    pub const ACTIONS: usize = 5;
    /// Nom d'une commande riche (une lampe, un thermostat).
    pub const RICHE_LIBELLE: usize = 32;
    /// Pièce d'une commande riche (« Salon »).
    pub const RICHE_PIECE: usize = 24;
    /// Nom d'un composant que ce Dashboard ne connaît pas, tel que la carte le répète.
    pub const RICHE_COMPOSANT_INCONNU: usize = 24;
    /// État en texte d'un accessoire (« Verrouillée », « En charge »).
    pub const RICHE_ETAT: usize = 24;
    /// Titre, artiste ou album d'une lecture de musique (point `musique.source@1`).
    pub const MUSIQUE_TEXTE: usize = 200;
    /// Identité d'un morceau rendue par une source de musique.
    pub const MUSIQUE_CLE: usize = 200;
}

/// Caractères retirés : marques de sens d'écriture (U+202A à U+202E, U+2066 à U+2069, U+200E, U+200F, U+061C)
/// qui permettent d'inverser un texte à l'écran, espaces de largeur nulle (U+200B, U+2060, U+FEFF). La jointure
/// U+200D (émojis composés) reste.
const fn est_invisible_refuse(c: char) -> bool {
    matches!(c as u32, 0x200B | 0x200E | 0x200F | 0x2060 | 0xFEFF | 0x061C | 0x202A..=0x202E | 0x2066..=0x2069)
}

fn est_controle(c: char) -> bool {
    c.is_control() || matches!(c as u32, 0x2028 | 0x2029)
}

/// Assainit puis borne. `multiligne` garde les sauts de ligne (CRLF et CR deviennent LF) ; sinon tout contrôle
/// devient une espace. Le résultat n'a ni espace ni (en multiligne) saut de ligne en tête ou en queue, et tient
/// en `max` scalaires, dernier « … » compris.
#[must_use]
pub fn assainir(brut: &str, max: usize, multiligne: bool) -> String {
    let mut sortie: Vec<char> = Vec::with_capacity(brut.len());
    let mut precedent_cr = false;
    for c in brut.chars() {
        if est_invisible_refuse(c) {
            continue;
        }
        if c == '\n' {
            if precedent_cr {
                // Le LF d'un CRLF : déjà posé.
                precedent_cr = false;
                continue;
            }
            sortie.push(if multiligne { '\n' } else { ' ' });
            continue;
        }
        precedent_cr = c == '\r';
        if c == '\r' {
            sortie.push(if multiligne { '\n' } else { ' ' });
            continue;
        }
        sortie.push(if est_controle(c) { ' ' } else { c });
    }
    let est_blanc = |c: &char| *c == ' ' || (multiligne && *c == '\n');
    let debut = sortie.iter().position(|c| !est_blanc(c)).unwrap_or(sortie.len());
    let mut texte: Vec<char> = sortie.split_off(debut);
    while texte.last().is_some_and(est_blanc) {
        texte.pop();
    }
    if texte.len() > max {
        texte.truncate(max.saturating_sub(1));
        while texte.last().is_some_and(est_blanc) {
            texte.pop();
        }
        texte.push('…');
    }
    texte.into_iter().collect()
}

/// Un texte d'une seule ligne.
#[must_use]
pub fn assainir_ligne(brut: &str, max: usize) -> String {
    assainir(brut, max, false)
}

/// Les `n` premiers caractères, pour un détail d'erreur (jamais un secret : c'est ce que le plugin a écrit).
#[must_use]
pub fn extrait(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}
