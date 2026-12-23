//! Le fuseau du Mac, tel que l'application le donne à l'hôte : une TABLE de changements, pas un décalage seul.
//!
//! Un décalage unique est faux dès que la date lue n'est pas du même côté d'un changement d'heure que le rendu : une
//! vente de 0 h 30 le 1er avril, lue en novembre, tomberait la veille avec le décalage d'hiver (revue Codex, constat 15).
//! L'application, qui a la base des fuseaux du système, envoie donc ce que le plugin a besoin de savoir : le décalage au
//! début d'une fenêtre, puis chaque changement (instant, nouveau décalage) jusqu'à la fin de cette fenêtre. L'hôte ne
//! porte AUCUNE base de fuseaux : il sert [`Fuseau::decalage_a`] depuis la table, et rien d'autre.
//!
//! La fenêtre est de [`FENETRE_JOURS`] jours de part et d'autre du rendu, [`MAX_CHANGEMENTS`] changements au plus (un
//! fuseau réel en a deux ou trois par an). Hors de la fenêtre, le décalage de la borne la plus proche : le fuseau n'est
//! plus connu, il ne s'invente pas.
//!
//! Sur le fil (`protocole::Entree::Rendre.fuseau`), la même forme dans les deux sens, écrite par `TableFuseau.swift` :
//! ```json
//! {"debut_s":1763000000,"fin_s":1832000000,"decalage_debut_min":60,
//!  "changements":[{"epoque_s":1774746000,"decalage_min":120},{"epoque_s":1792890000,"decalage_min":60}]}
//! ```
//! `decalage_debut_min` est le décalage AU début de la fenêtre ; chaque changement date de l'instant où le nouveau
//! décalage commence. Les changements sont strictement croissants et dans `]debut_s, fin_s]`.

use std::fmt;

use serde::Deserialize;

/// La demi-fenêtre : 400 jours de part et d'autre du rendu.
pub const FENETRE_JOURS: i64 = 400;

/// La demi-fenêtre, en secondes.
pub const FENETRE_S: i64 = FENETRE_JOURS * 86_400;

/// Les changements qu'une table peut porter. Un fuseau réel en a deux ou trois par an : 64 est une borne, pas un usage.
pub const MAX_CHANGEMENTS: usize = 64;

/// Le plus grand décalage, en valeur absolue, en minutes (18 h : au-delà de tous les fuseaux, UTC−12 à UTC+14).
pub const DECALAGE_MAX_MIN: i32 = 1080;

/// Un changement de décalage.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
pub struct Changement {
    /// L'instant où le nouveau décalage commence, en secondes depuis 1970 (UTC).
    pub epoque_s: i64,
    /// Le décalage à partir de cet instant, en minutes.
    pub decalage_min: i32,
}

/// Pourquoi une table est refusée. La phrase ne cite jamais que des nombres de la table, rien d'autre.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErreurFuseau {
    /// La fin de la fenêtre précède son début.
    FenetreInversee,
    /// La fenêtre dépasse deux demi-fenêtres (800 jours).
    FenetreTropLarge,
    /// Plus de [`MAX_CHANGEMENTS`] changements.
    TropDeChangements(usize),
    /// Un décalage hors de ±[`DECALAGE_MAX_MIN`] minutes (le numéro du changement, 0 pour le décalage du début).
    DecalageHorsBornes {
        /// Où : 0 pour le décalage du début de fenêtre, i pour le i-ème changement (à partir de 1).
        rang: usize,
        /// Le décalage lu.
        minutes: i32,
    },
    /// Le i-ème changement (à partir de 1) tombe hors de `]debut_s, fin_s]`.
    ChangementHorsFenetre(usize),
    /// Le i-ème changement (à partir de 1) ne suit pas strictement le précédent.
    ChangementsNonCroissants(usize),
}

impl fmt::Display for ErreurFuseau {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::FenetreInversee => write!(f, "fuseau : la fenêtre finit avant de commencer"),
            Self::FenetreTropLarge => {
                write!(f, "fuseau : la fenêtre dépasse {} jours", 2 * FENETRE_JOURS)
            }
            Self::TropDeChangements(n) => {
                write!(f, "fuseau : {n} changements, {MAX_CHANGEMENTS} au plus")
            }
            Self::DecalageHorsBornes { rang: 0, minutes } => {
                write!(f, "fuseau : décalage de début hors de ±{DECALAGE_MAX_MIN} minutes ({minutes})")
            }
            Self::DecalageHorsBornes { rang, minutes } => {
                write!(f, "fuseau : décalage du changement {rang} hors de ±{DECALAGE_MAX_MIN} minutes ({minutes})")
            }
            Self::ChangementHorsFenetre(rang) => {
                write!(f, "fuseau : le changement {rang} tombe hors de la fenêtre")
            }
            Self::ChangementsNonCroissants(rang) => {
                write!(f, "fuseau : le changement {rang} ne suit pas strictement le précédent")
            }
        }
    }
}

impl std::error::Error for ErreurFuseau {}

/// Ce que dit le fil, avant jugement. Jamais exposé : on ne tient une [`Fuseau`] que juste.
#[derive(Debug, Deserialize)]
struct FuseauBrut {
    debut_s: i64,
    fin_s: i64,
    decalage_debut_min: i32,
    changements: Vec<Changement>,
}

/// Le fuseau du Mac sur une fenêtre : toujours valide (voir [`Fuseau::nouveau`]), jamais construit autrement.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "FuseauBrut")]
pub struct Fuseau {
    debut_s: i64,
    fin_s: i64,
    decalage_debut_min: i32,
    changements: Vec<Changement>,
}

impl TryFrom<FuseauBrut> for Fuseau {
    type Error = ErreurFuseau;

    fn try_from(brut: FuseauBrut) -> Result<Self, Self::Error> {
        Self::nouveau(brut.debut_s, brut.fin_s, brut.decalage_debut_min, brut.changements)
    }
}

impl Fuseau {
    /// Une table jugée : fenêtre `[debut_s, fin_s]` d'au plus 800 jours, décalage de `decalage_debut_min` à son début,
    /// puis `changements` strictement croissants dans `]debut_s, fin_s]`, 64 au plus, tous les décalages dans ±1 080 min.
    ///
    /// # Errors
    /// [`ErreurFuseau`] : la première règle que la table viole.
    pub fn nouveau(
        debut_s: i64,
        fin_s: i64,
        decalage_debut_min: i32,
        changements: Vec<Changement>,
    ) -> Result<Self, ErreurFuseau> {
        let largeur = fin_s.checked_sub(debut_s).ok_or(ErreurFuseau::FenetreTropLarge)?;
        if largeur < 0 {
            return Err(ErreurFuseau::FenetreInversee);
        }
        if largeur > 2 * FENETRE_S {
            return Err(ErreurFuseau::FenetreTropLarge);
        }
        if changements.len() > MAX_CHANGEMENTS {
            return Err(ErreurFuseau::TropDeChangements(changements.len()));
        }
        if decalage_debut_min.abs() > DECALAGE_MAX_MIN {
            return Err(ErreurFuseau::DecalageHorsBornes { rang: 0, minutes: decalage_debut_min });
        }
        let mut precedent = debut_s;
        for (i, c) in changements.iter().enumerate() {
            let rang = i + 1;
            if c.epoque_s <= debut_s || c.epoque_s > fin_s {
                return Err(ErreurFuseau::ChangementHorsFenetre(rang));
            }
            if i > 0 && c.epoque_s <= precedent {
                return Err(ErreurFuseau::ChangementsNonCroissants(rang));
            }
            if c.decalage_min.abs() > DECALAGE_MAX_MIN {
                return Err(ErreurFuseau::DecalageHorsBornes { rang, minutes: c.decalage_min });
            }
            precedent = c.epoque_s;
        }
        Ok(Self { debut_s, fin_s, decalage_debut_min, changements })
    }

    /// Un fuseau qui ne change jamais (`--decalage`, les essais). Sans changement la fenêtre ne dit rien : elle est
    /// vide.
    ///
    /// # Errors
    /// [`ErreurFuseau::DecalageHorsBornes`] : `decalage_min` hors de ±1 080 minutes.
    pub fn constant(decalage_min: i32) -> Result<Self, ErreurFuseau> {
        Self::nouveau(0, 0, decalage_min, Vec::new())
    }

    /// Le décalage du fuseau à l'instant `epoque_s`, en minutes. Avant la fenêtre, celui de son début ; après, celui de sa
    /// fin (le dernier changement) : la borne la plus proche.
    #[must_use]
    pub fn decalage_a(&self, epoque_s: i64) -> i32 {
        let deja = self.changements.partition_point(|c| c.epoque_s <= epoque_s);
        deja.checked_sub(1).and_then(|i| self.changements.get(i)).map_or(self.decalage_debut_min, |c| c.decalage_min)
    }

    /// Le début de la fenêtre (secondes depuis 1970, UTC).
    #[must_use]
    pub fn debut_s(&self) -> i64 {
        self.debut_s
    }

    /// La fin de la fenêtre (secondes depuis 1970, UTC).
    #[must_use]
    pub fn fin_s(&self) -> i64 {
        self.fin_s
    }

    /// Les changements, du plus ancien au plus récent.
    #[must_use]
    pub fn changements(&self) -> &[Changement] {
        &self.changements
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Paris en 2026 : à l'heure d'été le 29 mars à 01:00 UTC, de retour à l'heure d'hiver le 25 octobre à 01:00 UTC
    /// (`zdump -v Europe/Paris`).
    const ETE_2026: i64 = 1_774_746_000;
    const HIVER_2026: i64 = 1_792_890_000;

    fn paris() -> Fuseau {
        Fuseau::nouveau(
            ETE_2026 - 100_000,
            HIVER_2026 + 100_000,
            60,
            vec![
                Changement { epoque_s: ETE_2026, decalage_min: 120 },
                Changement { epoque_s: HIVER_2026, decalage_min: 60 },
            ],
        )
        .unwrap_or_else(|e| unreachable!("table de Paris refusée : {e}"))
    }

    #[test]
    fn le_decalage_change_a_la_seconde_du_changement() {
        let f = paris();
        assert_eq!(f.decalage_a(ETE_2026 - 1), 60);
        assert_eq!(f.decalage_a(ETE_2026), 120);
        assert_eq!(f.decalage_a(HIVER_2026 - 1), 120);
        assert_eq!(f.decalage_a(HIVER_2026), 60);
    }

    #[test]
    fn hors_fenetre_c_est_la_borne_la_plus_proche() {
        let f = paris();
        assert_eq!(f.decalage_a(i64::MIN), 60, "avant la fenêtre : le décalage de son début");
        assert_eq!(f.decalage_a(f.debut_s()), 60);
        assert_eq!(f.decalage_a(f.fin_s()), 60);
        assert_eq!(f.decalage_a(i64::MAX), 60, "après : le décalage de sa fin");
        // Contrôle : une table qui finit en été garde l'été au-delà.
        let t = Fuseau::nouveau(
            ETE_2026 - 100_000,
            HIVER_2026 - 1,
            60,
            vec![Changement { epoque_s: ETE_2026, decalage_min: 120 }],
        )
        .unwrap_or_else(|e| unreachable!("{e}"));
        assert_eq!(t.decalage_a(i64::MAX), 120);
    }

    #[test]
    fn un_fuseau_constant_ne_change_jamais() {
        let f = Fuseau::constant(-300).unwrap_or_else(|e| unreachable!("{e}"));
        assert_eq!([i64::MIN, 0, ETE_2026, i64::MAX].map(|t| f.decalage_a(t)), [-300; 4]);
        assert_eq!(Fuseau::constant(1081), Err(ErreurFuseau::DecalageHorsBornes { rang: 0, minutes: 1081 }));
    }

    fn change(epoque_s: i64, decalage_min: i32) -> Changement {
        Changement { epoque_s, decalage_min }
    }

    #[test]
    fn chaque_regle_de_la_table_a_son_refus() {
        let c = change;
        let largeur_max = 2 * FENETRE_S;
        let tableau = [
            ("fenêtre inversée", Fuseau::nouveau(10, 9, 0, vec![]), ErreurFuseau::FenetreInversee),
            ("fenêtre trop large", Fuseau::nouveau(0, largeur_max + 1, 0, vec![]), ErreurFuseau::FenetreTropLarge),
            ("fenêtre qui déborde i64", Fuseau::nouveau(-1, i64::MAX, 0, vec![]), ErreurFuseau::FenetreTropLarge),
            (
                "65 changements",
                Fuseau::nouveau(0, 1000, 0, (1..=65).map(|i| c(i, 60)).collect()),
                ErreurFuseau::TropDeChangements(65),
            ),
            (
                "décalage de début",
                Fuseau::nouveau(0, 1000, 1081, vec![]),
                ErreurFuseau::DecalageHorsBornes { rang: 0, minutes: 1081 },
            ),
            (
                "décalage de changement",
                Fuseau::nouveau(0, 1000, 0, vec![c(5, 60), c(6, -1081)]),
                ErreurFuseau::DecalageHorsBornes { rang: 2, minutes: -1081 },
            ),
            ("avant la fenêtre", Fuseau::nouveau(10, 1000, 0, vec![c(10, 60)]), ErreurFuseau::ChangementHorsFenetre(1)),
            (
                "après la fenêtre",
                Fuseau::nouveau(0, 1000, 0, vec![c(1001, 60)]),
                ErreurFuseau::ChangementHorsFenetre(1),
            ),
            (
                "même instant deux fois",
                Fuseau::nouveau(0, 1000, 0, vec![c(5, 60), c(5, 120)]),
                ErreurFuseau::ChangementsNonCroissants(2),
            ),
            (
                "ordre inversé",
                Fuseau::nouveau(0, 1000, 0, vec![c(9, 60), c(5, 120)]),
                ErreurFuseau::ChangementsNonCroissants(2),
            ),
        ];
        for (nom, obtenu, attendu) in tableau {
            assert_eq!(obtenu, Err(attendu), "{nom}");
        }
    }

    #[test]
    fn les_bornes_exactes_passent() {
        // Contrôles positifs voisins des refus : 64 changements, la largeur de 800 jours, ±1 080 minutes, un changement
        // sur la dernière seconde.
        let soixante_quatre = (1..=64).map(|i| change(i, if i % 2 == 0 { 60 } else { 120 })).collect();
        assert!(Fuseau::nouveau(0, 1000, 0, soixante_quatre).is_ok());
        assert!(Fuseau::nouveau(0, 2 * FENETRE_S, 0, vec![]).is_ok());
        assert!(Fuseau::nouveau(0, 1000, -1080, vec![change(1000, 1080)]).is_ok());
    }

    #[test]
    fn les_phrases_de_refus_se_lisent() {
        assert_eq!(ErreurFuseau::TropDeChangements(65).to_string(), "fuseau : 65 changements, 64 au plus");
        assert_eq!(
            ErreurFuseau::ChangementsNonCroissants(2).to_string(),
            "fuseau : le changement 2 ne suit pas strictement le précédent"
        );
    }
}
