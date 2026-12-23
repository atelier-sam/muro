//! Les dates d'un plugin : lire un instant écrit par un service, écrire un instant dans une adresse, retrouver le jour du
//! calendrier à l'heure du Mac.
//!
//! Tout est pur (aucun import de la boîte) : ces fonctions s'éprouvent dans les tests natifs d'un plugin. Un instant est
//! en secondes depuis 1970, en UTC, comme [`crate::maintenant`].
//!
//! Elles vivent ici plutôt que dans chaque plugin parce que deux exemples en avaient besoin (le flux RSS lit les dates de
//! ses articles, la caisse Square découpe ses ventes par jour) : une seule copie à éprouver, une seule à corriger.
//!
//! **Le fuseau.** L'heure du Mac se lit par un [`Fuseau`], qui dit le décalage À CET INSTANT : [`crate::fuseau`] pour le
//! fuseau du Mac (exact sur 400 jours de part et d'autre du rendu, changements d'heure compris ; au-delà, le décalage de
//! la borne la plus proche), [`Fixe`] pour un décalage qui ne change jamais, ou n'importe quelle fonction
//! `Fn(i64) -> i32` (un fuseau d'essai). Un jour d'avant un changement d'heure se découpe donc avec le décalage de CE
//! jour-là : une vente à 0 h 30 le 1er avril, lue en novembre, compte pour le 1er avril.
//!
//! [`Jour::debut`] rend le vrai minuit local. Un jour dont minuit n'existe pas (l'horloge saute de 23 h 59 à 1 h) commence
//! à son premier instant ; un jour dont minuit existe deux fois (l'horloge revient de 1 h à 0 h) commence au premier.
//! `decalage_minutes()` ([`crate::decalage_minutes`]) reste pour ÉCRIRE une heure murale (« mis à jour à 14 h 05 »).

/// Le fuseau d'un instant : de combien de minutes l'heure murale avance sur UTC à cet instant (Paris : 60 l'hiver, 120
/// l'été). Implémenté pour toute fonction `Fn(i64) -> i32` (un fuseau d'essai, une table) et pour [`Fixe`] ; le Mac
/// l'est par [`crate::FuseauDuMac`], qui interroge la boîte.
pub trait Fuseau {
    /// Le décalage avec UTC, en minutes, à l'instant `epoque_s` (secondes depuis 1970, UTC).
    fn minutes_a(&self, epoque_s: i64) -> i32;
}

impl<F: Fn(i64) -> i32> Fuseau for F {
    fn minutes_a(&self, epoque_s: i64) -> i32 {
        self(epoque_s)
    }
}

/// Un fuseau qui ne change jamais : le même décalage, en minutes, à tout instant.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Fixe(pub i32);

impl Fuseau for Fixe {
    fn minutes_a(&self, _epoque_s: i64) -> i32 {
        self.0
    }
}

/// Le plus grand écart d'un fuseau avec UTC : 18 h (les fuseaux vont de UTC−12 à UTC+14).
const ECART_MAX_S: i64 = 18 * 3600;

/// Le pas auquel [`Jour::debut`] cherche un changement de décalage : deux changements de sens contraire en moins d'une
/// heure n'existent dans aucun fuseau.
const PAS_DE_RECHERCHE_S: i64 = 3600;

/// Un jour du calendrier grégorien.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Jour {
    /// L'année (2026).
    pub annee: i64,
    /// Le mois, de 1 à 12.
    pub mois: i64,
    /// Le jour du mois, de 1 à 31.
    pub jour: i64,
}

impl Jour {
    /// Le jour, s'il existe dans le calendrier (ni 31 avril, ni 29 février 2026) entre l'an 1900 et l'an 9999.
    #[must_use]
    pub fn nouveau(annee: i64, mois: i64, jour: i64) -> Option<Jour> {
        let valide = (1900..=9999).contains(&annee)
            && (1..=12).contains(&mois)
            && (1..=jours_du_mois(annee, mois)).contains(&jour);
        valide.then_some(Jour { annee, mois, jour })
    }

    /// Le rang du jour depuis le 1er janvier 1970 (qui vaut 0) : négatif avant.
    #[must_use]
    pub fn rang(self) -> i64 {
        jours_depuis_1970(self.annee, self.mois, self.jour)
    }

    /// Le jour de ce rang depuis le 1er janvier 1970.
    #[must_use]
    pub fn du_rang(rang: i64) -> Jour {
        let (annee, mois, jour) = date_civile(rang);
        Jour { annee, mois, jour }
    }

    /// `n` jours plus tard (plus tôt quand `n` est négatif), mois et années franchis.
    #[must_use]
    pub fn plus(self, n: i64) -> Jour {
        Jour::du_rang(self.rang() + n)
    }

    /// Le premier jour de son mois.
    #[must_use]
    pub fn premier_du_mois(self) -> Jour {
        Jour { jour: 1, ..self }
    }

    /// L'instant où ce jour commence dans `fuseau` : le vrai minuit local, avec le décalage de CE jour-là.
    ///
    /// Si minuit n'existe pas ce jour-là (l'horloge saute de 23 h 59 à 1 h), c'est le premier instant du jour ; s'il
    /// existe deux fois (l'horloge revient de 1 h à 0 h), c'est le premier. Un jour tout entier sauté (changement de
    /// ligne de date) commence au premier instant du suivant.
    ///
    /// Le fuseau est interrogé à une trentaine d'instants autour du minuit (un par heure, plus une dichotomie à chaque
    /// changement) : un appel par jour à borner, pas un par vente.
    #[must_use]
    pub fn debut(self, fuseau: &impl Fuseau) -> i64 {
        // L'heure murale de minuit, lue comme si elle était UTC : le vrai minuit est à au plus 18 h de là.
        let minuit = self.rang() * 86_400;
        let (depart, arrivee) = (minuit - ECART_MAX_S, minuit + ECART_MAX_S);
        // Les tronçons à décalage constant de [depart, arrivee] : (premier instant, décalage).
        let mut troncons = vec![(depart, fuseau.minutes_a(depart))];
        let mut t = depart;
        while t < arrivee {
            let suivant = (t + PAS_DE_RECHERCHE_S).min(arrivee);
            let courant = troncons.last().map_or(0, |&(_, d)| d);
            if fuseau.minutes_a(suivant) != courant {
                let changement = premier_instant_different(fuseau, courant, t, suivant);
                troncons.push((changement, fuseau.minutes_a(changement)));
            }
            t = suivant;
        }
        // Dans chaque tronçon, le premier instant dont l'heure murale atteint minuit ; le premier tronçon qui en a un
        // donne le début du jour (dans les suivants, minuit revient, ou le jour a déjà commencé).
        troncons
            .iter()
            .enumerate()
            .find_map(|(i, &(premier, decalage))| {
                let fin = troncons.get(i + 1).map_or(i64::MAX, |&(suivant, _)| suivant);
                let instant = (minuit - i64::from(decalage) * 60).max(premier);
                (instant < fin).then_some(instant)
            })
            .unwrap_or(minuit)
    }
}

/// Le premier instant de `]avant, apres]` dont le décalage n'est plus `decalage` (le fuseau a `decalage` en `avant`, autre
/// chose en `apres`) : une dichotomie à la seconde.
fn premier_instant_different(fuseau: &impl Fuseau, decalage: i32, avant: i64, apres: i64) -> i64 {
    let (mut sans_changement, mut avec_changement) = (avant, apres);
    while avec_changement - sans_changement > 1 {
        let milieu = sans_changement + (avec_changement - sans_changement) / 2;
        if fuseau.minutes_a(milieu) == decalage {
            sans_changement = milieu;
        } else {
            avec_changement = milieu;
        }
    }
    avec_changement
}

/// Le jour du calendrier d'un instant, à l'heure de `fuseau` : celle de l'instant lui-même (une vente de l'été, lue en
/// hiver, garde son jour d'été).
#[must_use]
pub fn jour_local(instant: i64, fuseau: &impl Fuseau) -> Jour {
    Jour::du_rang((instant + i64::from(fuseau.minutes_a(instant)) * 60).div_euclid(86_400))
}

/// Un instant écrit en RFC 3339, en UTC, à la seconde : `2026-11-25T12:00:00Z`. C'est la forme que les services
/// attendent dans une adresse (`begin_time=…`) ; elle ne contient ni `+` ni espace, rien à échapper qu'un `:`.
#[must_use]
pub fn ecrire_rfc3339_utc(instant: i64) -> String {
    let j = Jour::du_rang(instant.div_euclid(86_400));
    let s = instant.rem_euclid(86_400);
    format!("{:04}-{:02}-{:02}T{:02}:{:02}:{:02}Z", j.annee, j.mois, j.jour, s / 3600, s % 3600 / 60, s % 60)
}

/// Une date RFC 3339 (`2026-11-25T08:00:00Z`, `2026-11-25T09:00:00.250+01:00`, ou le jour seul) ou RFC 822 (RSS 2.0,
/// en-têtes HTTP : `Tue, 25 Nov 2026 08:00:00 +0100`), en secondes depuis 1970. La forme est reconnue à son début (quatre
/// chiffres puis `-` : RFC 3339).
#[must_use]
pub fn lire_date(brut: &str) -> Option<i64> {
    let s = brut.trim();
    if s.as_bytes().first().is_some_and(u8::is_ascii_digit) && s.as_bytes().get(4) == Some(&b'-') {
        lire_rfc3339(s)
    } else {
        lire_rfc822(s)
    }
}

/// Une date RFC 3339. Tolérée comme les services l'écrivent : `T`, `t` ou une espace entre le jour et l'heure, des
/// fractions de seconde (ignorées), `Z`/`z`, `±hh:mm` ou `±hhmm` ; sans zone, ou le jour seul, c'est UTC. Une date hors
/// du calendrier (29 février 2026, 25 h) est illisible, jamais arrondie.
#[must_use]
pub fn lire_rfc3339(brut: &str) -> Option<i64> {
    let mut c = Curseur { o: brut.trim().as_bytes(), i: 0 };
    let annee = c.nombre(4, 4)?;
    c.signe(b'-').then_some(())?;
    let mois = c.nombre(2, 2)?;
    c.signe(b'-').then_some(())?;
    let jour = c.nombre(2, 2)?;
    if c.fini() {
        return instant(annee, mois, jour, 0, 0, 0, 0);
    }
    (c.signe(b'T') || c.signe(b't') || c.signe(b' ')).then_some(())?;
    let heure = c.nombre(2, 2)?;
    c.signe(b':').then_some(())?;
    let minute = c.nombre(2, 2)?;
    let mut seconde = 0;
    if c.signe(b':') {
        seconde = c.nombre(2, 2)?;
        if c.signe(b'.') {
            c.nombre(1, 9)?;
        }
    }
    let decalage = if c.signe(b'Z') || c.signe(b'z') {
        0
    } else {
        match c.decalage()? {
            Decalage::Chiffre(secondes) => secondes,
            Decalage::Absent => 0,
        }
    };
    c.fini().then_some(())?;
    instant(annee, mois, jour, heure, minute, seconde, decalage)
}

/// Une date RFC 822 (et ses descendantes : RFC 1123 des en-têtes HTTP). Le jour de la semaine est facultatif, l'année
/// peut avoir deux chiffres (49 → 2049, 50 → 1950), une zone en lettres inconnue compte pour UTC (RFC 822 : `-0000`
/// dit « inconnue »).
#[must_use]
pub fn lire_rfc822(brut: &str) -> Option<i64> {
    let mut c = Curseur { o: brut.trim().as_bytes(), i: 0 };
    if c.courant().is_some_and(|octet| octet.is_ascii_alphabetic()) {
        c.mot();
        c.signe(b',');
    }
    c.blancs();
    let jour = c.nombre(1, 2)?;
    c.blancs();
    let nom_du_mois = c.mot();
    let mois = MOIS_ANGLAIS
        .iter()
        .position(|abrege| nom_du_mois.get(..3) == Some(*abrege))
        .and_then(|rang| i64::try_from(rang + 1).ok())?;
    c.blancs();
    let debut_annee = c.i;
    let annee = c.nombre(2, 4)?;
    let annee = match c.i - debut_annee {
        2 if annee < 50 => 2000 + annee,
        2 => 1900 + annee,
        4 => annee,
        _ => return None,
    };
    c.blancs();
    let heure = c.nombre(1, 2)?;
    c.signe(b':').then_some(())?;
    let minute = c.nombre(2, 2)?;
    let seconde = if c.signe(b':') { c.nombre(2, 2)? } else { 0 };
    c.blancs();
    let decalage = match c.decalage()? {
        Decalage::Chiffre(secondes) => secondes,
        Decalage::Absent => zone_en_lettres(&c.mot()),
    };
    c.blancs();
    c.fini().then_some(())?;
    instant(annee, mois, jour, heure, minute, seconde, decalage)
}

/// Le nombre de jours d'un mois (février compte 29 jours les années bissextiles).
#[must_use]
pub fn jours_du_mois(annee: i64, mois: i64) -> i64 {
    match mois {
        4 | 6 | 9 | 11 => 30,
        2 if (annee % 4 == 0 && annee % 100 != 0) || annee % 400 == 0 => 29,
        2 => 28,
        _ => 31,
    }
}

/// Un curseur sur les octets d'une date.
struct Curseur<'a> {
    o: &'a [u8],
    i: usize,
}

impl Curseur<'_> {
    fn courant(&self) -> Option<u8> {
        self.o.get(self.i).copied()
    }

    fn fini(&self) -> bool {
        self.i >= self.o.len()
    }

    /// Un nombre de `min` à `max` chiffres.
    fn nombre(&mut self, min: usize, max: usize) -> Option<i64> {
        let debut = self.i;
        let mut n: i64 = 0;
        while self.i - debut < max
            && let Some(c) = self.courant().filter(u8::is_ascii_digit)
        {
            n = n * 10 + i64::from(c - b'0');
            self.i += 1;
        }
        (self.i - debut >= min).then_some(n)
    }

    fn signe(&mut self, c: u8) -> bool {
        let vu = self.courant() == Some(c);
        if vu {
            self.i += 1;
        }
        vu
    }

    fn blancs(&mut self) {
        while self.courant().is_some_and(|c| c == b' ' || c == b'\t') {
            self.i += 1;
        }
    }

    /// Un mot de lettres ASCII, en minuscules.
    fn mot(&mut self) -> String {
        let mut m = String::new();
        while let Some(c) = self.courant().filter(u8::is_ascii_alphabetic) {
            m.push(char::from(c.to_ascii_lowercase()));
            self.i += 1;
        }
        m
    }

    /// `±hh:mm` ou `±hhmm` ; `None` si le décalage est mal formé (le curseur est sur un signe, la suite ne tient pas).
    fn decalage(&mut self) -> Option<Decalage> {
        let signe = match self.courant() {
            Some(b'+') => 1,
            Some(b'-') => -1,
            _ => return Some(Decalage::Absent),
        };
        self.i += 1;
        let heures = self.nombre(2, 2)?;
        self.signe(b':');
        let minutes = self.nombre(2, 2)?;
        (heures <= 23 && minutes <= 59).then_some(Decalage::Chiffre(signe * (heures * 3600 + minutes * 60)))
    }
}

/// Ce que le curseur trouve à la place d'un décalage horaire. Un enum plutôt qu'un `Option<Option<i64>>` : les trois
/// issues (mal formé, absent, chiffré) se lisent par leur nom, et chaque format décide de ce que vaut « absent ».
enum Decalage {
    /// `±hh:mm` ou `±hhmm`, en secondes, signe compris.
    Chiffre(i64),
    /// Le curseur n'est pas sur un signe : rien (RFC 3339 sans zone) ou une zone en lettres (RFC 822).
    Absent,
}

const MOIS_ANGLAIS: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

/// Les zones nommées de la RFC 822 ; toute autre (y compris « GMT », « UT », « Z » ou rien) vaut UTC.
fn zone_en_lettres(z: &str) -> i64 {
    let heures = match z {
        "edt" => -4,
        "est" | "cdt" => -5,
        "cst" | "mdt" => -6,
        "mst" | "pdt" => -7,
        "pst" => -8,
        _ => 0,
    };
    heures * 3600
}

/// L'instant d'une date du calendrier, ou `None` si elle n'existe pas (31 avril, 25 h).
fn instant(annee: i64, mois: i64, jour: i64, heure: i64, minute: i64, seconde: i64, decalage: i64) -> Option<i64> {
    let j = Jour::nouveau(annee, mois, jour)?;
    let valide = (0..=23).contains(&heure) && (0..=59).contains(&minute) && (0..=60).contains(&seconde);
    valide.then(|| j.rang() * 86_400 + heure * 3600 + minute * 60 + seconde - decalage)
}

/// Les jours depuis le 1er janvier 1970 d'une date du calendrier grégorien (H. Hinnant, `days_from_civil`).
fn jours_depuis_1970(a: i64, m: i64, j: i64) -> i64 {
    let a = if m <= 2 { a - 1 } else { a };
    let ere = a.div_euclid(400);
    let annee_de_l_ere = a - ere * 400;
    let mois_depuis_mars = (m + 9) % 12;
    let jour_de_l_annee = (153 * mois_depuis_mars + 2) / 5 + j - 1;
    let jour_de_l_ere = annee_de_l_ere * 365 + annee_de_l_ere / 4 - annee_de_l_ere / 100 + jour_de_l_annee;
    ere * 146_097 + jour_de_l_ere - 719_468
}

/// La date du calendrier d'un nombre de jours depuis 1970 (H. Hinnant, `civil_from_days`) : (année, mois, jour).
fn date_civile(jours: i64) -> (i64, i64, i64) {
    let z = jours + 719_468;
    let ere = z.div_euclid(146_097);
    let jour_de_l_ere = z - ere * 146_097;
    let annee_de_l_ere =
        (jour_de_l_ere - jour_de_l_ere / 1460 + jour_de_l_ere / 36_524 - jour_de_l_ere / 146_096) / 365;
    let jour_de_l_annee = jour_de_l_ere - (365 * annee_de_l_ere + annee_de_l_ere / 4 - annee_de_l_ere / 100);
    let mois_depuis_mars = (5 * jour_de_l_annee + 2) / 153;
    let j = jour_de_l_annee - (153 * mois_depuis_mars + 2) / 5 + 1;
    let m = if mois_depuis_mars < 10 { mois_depuis_mars + 3 } else { mois_depuis_mars - 9 };
    let a = annee_de_l_ere + ere * 400;
    (if m <= 2 { a + 1 } else { a }, m, j)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Le 25/11/2026 à 12:00 UTC.
    const MIDI: i64 = 1_795_608_000;

    fn jour(a: i64, m: i64, j: i64) -> Jour {
        Jour { annee: a, mois: m, jour: j }
    }

    #[test]
    fn le_temoin_de_l_horloge_est_le_bon_jour() {
        assert_eq!(lire_date("2026-11-25T12:00:00Z"), Some(MIDI));
        assert_eq!(Jour::du_rang(MIDI / 86_400), jour(2026, 11, 25));
        assert_eq!(jour(1970, 1, 1).rang(), 0);
        assert_eq!(Jour::du_rang(jour(2024, 2, 29).rang()), jour(2024, 2, 29));
        assert_eq!(Jour::du_rang(-1), jour(1969, 12, 31), "avant 1970 : un rang négatif");
    }

    #[test]
    fn les_dates_des_deux_formes_se_lisent() {
        for (brut, attendu) in [
            ("Wed, 25 Nov 2026 12:00:00 GMT", Some(MIDI)),
            ("25 Nov 2026 12:00 +0000", Some(MIDI)),
            ("Wednesday, 25 November 2026 07:00:00 EST", Some(MIDI)),
            ("Wed, 25 Nov 26 04:00:00 PST", Some(MIDI)),
            ("2026-11-25T13:00:00+01:00", Some(MIDI)),
            ("2026-11-25T13:00:00.250+0100", Some(MIDI)),
            ("2026-11-25T12:00:00.123456Z", Some(MIDI)),
            ("2026-11-25 12:00:00z", Some(MIDI)),
            ("  2026-11-25T12:00:00Z  ", Some(MIDI)),
            ("2026-11-25", Some(MIDI - 12 * 3600)),
            ("Wed, 31 Apr 2026 12:00:00 GMT", None),
            ("2026-02-29T12:00:00Z", None),
            ("2024-02-29T12:00:00Z", lire_date("2024-02-29T12:00:00+00:00")),
            ("2026-11-25T25:00:00Z", None),
            ("2026-11-25T12:00:00+24:00", None),
            ("2026-11-25T12:00:00Z en trop", None),
            ("hier", None),
            ("", None),
        ] {
            assert_eq!(lire_date(brut), attendu, "« {brut} »");
        }
        assert_eq!(lire_rfc3339("Wed, 25 Nov 2026 12:00:00 GMT"), None, "chaque lecteur ne lit que sa forme");
        assert_eq!(lire_rfc822("2026-11-25T12:00:00Z"), None);
    }

    #[test]
    fn un_instant_s_ecrit_en_utc_a_la_seconde_et_se_relit() {
        assert_eq!(ecrire_rfc3339_utc(MIDI), "2026-11-25T12:00:00Z");
        assert_eq!(ecrire_rfc3339_utc(0), "1970-01-01T00:00:00Z");
        assert_eq!(
            ecrire_rfc3339_utc(-1),
            "1969-12-31T23:59:59Z",
            "avant 1970 : le jour d'avant, pas une heure négative"
        );
        for t in [MIDI, MIDI + 59, MIDI - 86_399, jour(2024, 2, 29).debut(&Fixe(0)) + 3661] {
            assert_eq!(lire_rfc3339(&ecrire_rfc3339_utc(t)), Some(t), "{t}");
        }
        assert!(!ecrire_rfc3339_utc(MIDI).contains(['+', ' ']), "rien à échapper dans une adresse");
    }

    #[test]
    fn le_jour_local_suit_le_decalage_du_mac() {
        // 23:30 UTC le 24 est déjà le 25 à Paris (UTC+1), encore le 24 à Londres.
        let tard = MIDI - 12 * 3600 - 1800;
        assert_eq!(jour_local(tard, &Fixe(60)), jour(2026, 11, 25));
        assert_eq!(jour_local(tard, &Fixe(0)), jour(2026, 11, 24));
        // 02:00 UTC le 25 est encore le 24 à New York (UTC−5).
        assert_eq!(jour_local(MIDI - 10 * 3600, &Fixe(-300)), jour(2026, 11, 24));
        assert_eq!(jour_local(-1, &Fixe(0)), jour(1969, 12, 31));
    }

    #[test]
    fn un_jour_commence_a_minuit_a_l_heure_du_mac() {
        let j = jour(2026, 11, 25);
        assert_eq!(j.debut(&Fixe(0)), MIDI - 12 * 3600);
        assert_eq!(j.debut(&Fixe(60)), MIDI - 13 * 3600, "minuit à Paris = 23:00 UTC la veille");
        assert_eq!(jour_local(j.debut(&Fixe(60)), &Fixe(60)), j, "le début d'un jour lui appartient");
        assert_eq!(
            jour_local(j.debut(&Fixe(60)) - 1, &Fixe(60)),
            jour(2026, 11, 24),
            "la seconde d'avant est la veille"
        );
    }

    // MARK: - Les changements d'heure (F4)
    //
    // Les instants des changements sont ceux de la base des fuseaux du système, relevés par `zdump -v -c 2026,2027
    // <zone>` (macOS 27) ; chaque constante dit l'instant où le NOUVEAU décalage commence.

    /// Europe/Paris : été le 29 mars 2026 à 01:00 UTC (60 → 120), hiver le 25 octobre à 01:00 UTC (120 → 60).
    const PARIS_ETE: i64 = 1_774_746_000;
    const PARIS_HIVER: i64 = 1_792_890_000;
    /// America/Santiago : fin de l'heure d'été le 5 avril 2026 à 03:00 UTC (−180 → −240), retour à l'heure d'été le
    /// 6 septembre à 04:00 UTC (−240 → −180). L'horloge saute de 23 h 59 (le 5 septembre) à 1 h : minuit n'existe pas.
    const SANTIAGO_FIN_ETE: i64 = 1_775_358_000;
    const SANTIAGO_DEBUT_ETE: i64 = 1_788_667_200;
    /// Atlantic/Azores : mêmes instants que Paris (règle européenne), décalages −60 puis 0. Le 29 mars l'horloge saute de
    /// 23 h 59 à 1 h (minuit n'existe pas), le 25 octobre elle revient de 1 h à 0 h (minuit existe deux fois).
    const AZORES_ETE: i64 = PARIS_ETE;
    const AZORES_HIVER: i64 = PARIS_HIVER;
    /// Australia/Lord_Howe : fin de l'heure d'été le 4 avril 2026 à 15:00 UTC (660 → 630, une DEMI-heure), retour le
    /// 3 octobre à 15:30 UTC (630 → 660).
    const LORD_HOWE_FIN_ETE: i64 = 1_775_314_800;
    const LORD_HOWE_DEBUT_ETE: i64 = 1_791_041_400;

    /// Un fuseau d'essai : `depart` jusqu'au premier changement, puis le décalage du dernier changement passé.
    fn zone(depart: i32, changements: &'static [(i64, i32)]) -> impl Fn(i64) -> i32 {
        move |t| changements.iter().rev().find(|&&(c, _)| c <= t).map_or(depart, |&(_, d)| d)
    }

    fn paris() -> impl Fn(i64) -> i32 {
        zone(60, &[(PARIS_ETE, 120), (PARIS_HIVER, 60)])
    }

    fn santiago() -> impl Fn(i64) -> i32 {
        zone(-180, &[(SANTIAGO_FIN_ETE, -240), (SANTIAGO_DEBUT_ETE, -180)])
    }

    fn azores() -> impl Fn(i64) -> i32 {
        zone(-60, &[(AZORES_ETE, 0), (AZORES_HIVER, -60)])
    }

    fn lord_howe() -> impl Fn(i64) -> i32 {
        zone(660, &[(LORD_HOWE_FIN_ETE, 630), (LORD_HOWE_DEBUT_ETE, 660)])
    }

    #[test]
    fn paris_decoupe_ses_jours_avec_le_decalage_de_chaque_jour() {
        let p = paris();
        // Minuit du 29 mars est encore à l'heure d'hiver (23:00 UTC la veille) ; celui du 30, à l'heure d'été.
        assert_eq!(jour(2026, 3, 29).debut(&p), PARIS_ETE - 2 * 3600);
        assert_eq!(jour(2026, 3, 30).debut(&p), PARIS_ETE + 21 * 3600);
        assert_eq!(jour(2026, 3, 30).debut(&p) - jour(2026, 3, 29).debut(&p), 23 * 3600, "le 29 mars dure 23 h");
        // Minuit du 25 octobre est à l'heure d'été (22:00 UTC la veille), celui du 26 à l'heure d'hiver.
        assert_eq!(jour(2026, 10, 25).debut(&p), PARIS_HIVER - 3 * 3600);
        assert_eq!(jour(2026, 10, 26).debut(&p), PARIS_HIVER + 22 * 3600);
        assert_eq!(jour(2026, 10, 26).debut(&p) - jour(2026, 10, 25).debut(&p), 25 * 3600, "le 25 octobre dure 25 h");
        // Chaque seconde de part et d'autre : le début d'un jour lui appartient, la seconde d'avant est la veille.
        for j in [jour(2026, 3, 29), jour(2026, 3, 30), jour(2026, 10, 25), jour(2026, 10, 26)] {
            assert_eq!(jour_local(j.debut(&p), &p), j, "{j:?}");
            assert_eq!(jour_local(j.debut(&p) - 1, &p), j.plus(-1), "{j:?} : la seconde d'avant");
        }
        // Une vente à 0 h 30 le 1er avril (heure d'été : 22:30 UTC le 31 mars), lue après coup, est du 1er avril.
        let vente = jour(2026, 4, 1).debut(&p) + 1800;
        assert_eq!(jour_local(vente, &p), jour(2026, 4, 1));
        assert_eq!(
            jour_local(vente, &Fixe(60)),
            jour(2026, 3, 31),
            "avec le décalage d'hiver, elle tomberait la veille"
        );
        // La seconde même du changement : 02:00 devient 03:00 le 29 mars, 03:00 devient 02:00 le 25 octobre.
        assert_eq!(
            [PARIS_ETE - 1, PARIS_ETE, PARIS_HIVER - 1, PARIS_HIVER].map(|t| jour_local(t, &p)),
            [jour(2026, 3, 29), jour(2026, 3, 29), jour(2026, 10, 25), jour(2026, 10, 25)]
        );
    }

    #[test]
    fn un_fuseau_fixe_ne_change_rien_aux_jours_de_changement_d_heure() {
        // Contrôle positif : un décalage constant donne partout des jours de 24 h et le minuit de l'ancienne formule.
        for decalage in [60, -300, 330, 0] {
            let f = Fixe(decalage);
            for j in [jour(2026, 3, 29), jour(2026, 10, 25), jour(2026, 11, 25)] {
                assert_eq!(j.debut(&f), j.rang() * 86_400 - i64::from(decalage) * 60, "{j:?} à {decalage}");
                assert_eq!(j.plus(1).debut(&f) - j.debut(&f), 86_400);
                assert_eq!(jour_local(j.debut(&f), &f), j);
            }
        }
    }

    #[test]
    fn santiago_n_a_pas_de_minuit_le_6_septembre_et_repete_une_heure_avant_celui_du_5_avril() {
        let s = santiago();
        // Le 6 septembre l'horloge saute de 23 h 59 à 1 h : le jour commence à son premier instant, 01:00 locale.
        let sans_minuit = jour(2026, 9, 6);
        assert_eq!(sans_minuit.debut(&s), SANTIAGO_DEBUT_ETE);
        assert_eq!(jour_local(SANTIAGO_DEBUT_ETE, &s), sans_minuit);
        assert_eq!(jour_local(SANTIAGO_DEBUT_ETE - 1, &s), jour(2026, 9, 5));
        assert_eq!(sans_minuit.debut(&s) - jour(2026, 9, 5).debut(&s), 24 * 3600, "le 5 septembre est entier");
        assert_eq!(jour(2026, 9, 7).debut(&s) - sans_minuit.debut(&s), 23 * 3600, "le 6 septembre dure 23 h");
        // Le 5 avril, l'horloge revient de minuit à 23 h : c'est l'heure de 23 h à minuit du 4 avril qui existe deux
        // fois, pas un minuit. Les deux passages sont du 4 ; le 5 commence une seule fois, à 00:00 locale (04:00 UTC).
        let (premier_passage, second_passage) = (SANTIAGO_FIN_ETE - 1800, SANTIAGO_FIN_ETE + 1800);
        assert_eq!([premier_passage, second_passage].map(|t| jour_local(t, &s)), [jour(2026, 4, 4); 2]);
        assert_eq!(jour(2026, 4, 5).debut(&s), SANTIAGO_FIN_ETE + 3600);
        assert_eq!(jour_local(SANTIAGO_FIN_ETE + 3599, &s), jour(2026, 4, 4));
        assert_eq!(jour_local(SANTIAGO_FIN_ETE + 3600, &s), jour(2026, 4, 5));
        assert_eq!(jour(2026, 4, 5).debut(&s) - jour(2026, 4, 4).debut(&s), 25 * 3600, "le 4 avril dure 25 h");
    }

    #[test]
    fn les_acores_ont_un_minuit_absent_le_29_mars_et_un_minuit_double_le_25_octobre() {
        let a = azores();
        // 29 mars : 23:59:59 (le 28) puis 01:00:00 (le 29) : le jour commence à 01:00 locale.
        assert_eq!(jour(2026, 3, 29).debut(&a), AZORES_ETE);
        assert_eq!([AZORES_ETE - 1, AZORES_ETE].map(|t| jour_local(t, &a)), [jour(2026, 3, 28), jour(2026, 3, 29)]);
        // 25 octobre : 00:00 locale existe deux fois (00:00 UTC, puis 01:00 UTC) ; le jour commence au premier.
        assert_eq!(jour(2026, 10, 25).debut(&a), AZORES_HIVER - 3600);
        assert_eq!(jour_local(AZORES_HIVER - 3600, &a), jour(2026, 10, 25));
        assert_eq!(jour_local(AZORES_HIVER - 3601, &a), jour(2026, 10, 24));
        // Le second passage de 00:30 est du même jour.
        assert_eq!(jour_local(AZORES_HIVER + 1800, &a), jour(2026, 10, 25));
        assert_eq!(jour(2026, 10, 26).debut(&a) - jour(2026, 10, 25).debut(&a), 25 * 3600);
    }

    #[test]
    fn lord_howe_change_d_une_demi_heure() {
        let l = lord_howe();
        // Le 5 avril : minuit à +11 (13:00 UTC la veille), puis l'horloge revient d'une demi-heure à 02:00 ; le 6 commence
        // à +10:30 (13:30 UTC le 5). Le 5 avril dure 24 h 30.
        assert_eq!(jour(2026, 4, 5).debut(&l), LORD_HOWE_FIN_ETE - 2 * 3600);
        assert_eq!(jour(2026, 4, 6).debut(&l), LORD_HOWE_FIN_ETE + 22 * 3600 + 1800);
        assert_eq!(jour(2026, 4, 6).debut(&l) - jour(2026, 4, 5).debut(&l), 24 * 3600 + 1800);
        // 13:15 UTC le 5 : 23:45 locale à +10:30, déjà le 6 avec l'ancien +11.
        let tard = LORD_HOWE_FIN_ETE + 22 * 3600 + 900;
        assert_eq!(jour_local(tard, &l), jour(2026, 4, 5));
        assert_eq!(jour_local(tard, &Fixe(660)), jour(2026, 4, 6));
        // Octobre : à 15:30 UTC le 3 (02:00 locale le 4) l'horloge saute d'une demi-heure à 02:30 ; le 4 octobre dure
        // 23 h 30, et il commence à +10:30 (13:30 UTC le 3).
        assert_eq!([LORD_HOWE_DEBUT_ETE - 1, LORD_HOWE_DEBUT_ETE].map(&l), [630, 660]);
        assert_eq!(jour(2026, 10, 4).debut(&l), LORD_HOWE_DEBUT_ETE - 2 * 3600);
        assert_eq!(jour(2026, 10, 5).debut(&l) - jour(2026, 10, 4).debut(&l), 23 * 3600 + 1800);
    }

    #[test]
    fn un_changement_de_decalage_legal_se_trouve_comme_un_changement_d_heure() {
        // Un fuseau qui change de décalage SANS heure d'été (un pays qui passe de +6 à +5 le 1er mars à midi UTC) :
        // `debut` ne connaît que le décalage, pas la cause.
        const CHANGEMENT: i64 = 1_772_366_400; // 1er mars 2026, 12:00 UTC
        let legal = zone(360, &[(CHANGEMENT, 300)]);
        assert_eq!(jour(2026, 2, 28).debut(&legal), jour(2026, 2, 28).rang() * 86_400 - 360 * 60);
        assert_eq!(jour(2026, 3, 2).debut(&legal), jour(2026, 3, 2).rang() * 86_400 - 300 * 60);
        // Le 1er mars commence à +6 (minuit à 18:00 UTC la veille), puis l'horloge recule d'une heure à 18:00 locale :
        // le jour dure 25 h.
        assert_eq!(jour(2026, 3, 1).debut(&legal), jour(2026, 3, 1).rang() * 86_400 - 360 * 60);
        assert_eq!(jour(2026, 3, 2).debut(&legal) - jour(2026, 3, 1).debut(&legal), 25 * 3600);
    }

    #[test]
    fn les_jours_se_comptent_par_dessus_les_mois_et_les_annees() {
        assert_eq!(jour(2026, 11, 25).plus(-13), jour(2026, 11, 12));
        assert_eq!(jour(2026, 11, 5).plus(-13), jour(2026, 10, 23));
        assert_eq!(jour(2026, 1, 3).plus(-5), jour(2025, 12, 29));
        assert_eq!(jour(2024, 2, 28).plus(1), jour(2024, 2, 29));
        assert_eq!(jour(2026, 2, 28).plus(1), jour(2026, 3, 1));
        assert_eq!(jour(2026, 11, 25).premier_du_mois(), jour(2026, 11, 1));
        assert!(jour(2026, 11, 1) < jour(2026, 11, 12), "l'ordre des jours est celui du calendrier");
        assert!(jour(2025, 12, 31) < jour(2026, 1, 1));
    }

    #[test]
    fn un_jour_hors_du_calendrier_n_existe_pas() {
        assert_eq!(Jour::nouveau(2026, 2, 29), None);
        assert_eq!(Jour::nouveau(2024, 2, 29), Some(jour(2024, 2, 29)));
        assert_eq!(Jour::nouveau(2026, 4, 31), None);
        assert_eq!(Jour::nouveau(2026, 13, 1), None);
        assert_eq!(Jour::nouveau(2026, 0, 1), None);
        assert_eq!(Jour::nouveau(1899, 12, 31), None);
        assert_eq!(jours_du_mois(1900, 2), 28, "1900 n'est pas bissextile");
        assert_eq!(jours_du_mois(2000, 2), 29, "2000 l'est");
    }
}
