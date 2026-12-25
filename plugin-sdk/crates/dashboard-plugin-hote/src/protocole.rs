//! Le fil entre l'application et l'hôte : une ligne JSON par message, dans les deux sens (stdin, stdout).
//!
//! L'hôte ne fait AUCUNE requête lui-même : un `http-get` du plugin devient une ligne `http` vers l'application, qui juge
//! le site (`ExemplairePlugin.hotesAutorises`), remplit les en-têtes nommés (`JetonsPlugin.entetes`, le trousseau n'est
//! lu qu'après le jugement), envoie par sa session de sondes (sans cookies, sans redirections) et rend le résultat par
//! une ligne `http`. Un jeton ne traverse donc jamais l'hôte : il vit dans le processus qui le détient déjà
//! (phase-V2.md, « § 2.1 — l'hôte », critère retenu).
//!
//! Application → hôte :
//! ```json
//! {"op":"rendre","id":7,"module":"/…/plugin.wasm","sha256":"…","config":"{…}","fuseau":{"debut_s":1763000000,"fin_s":1832000000,"decalage_debut_min":60,"changements":[{"epoque_s":1774746000,"decalage_min":120},{"epoque_s":1792890000,"decalage_min":60}]}}
//! {"op":"http","id":7,"lecture":1,"resultat":{"type":"reponse","statut":200,"entetes":[["content-type","…"]],"corps_b64":"…"}}
//! {"op":"annuler","id":7}
//! {"op":"quitter"}
//! ```
//! Hôte → application :
//! ```json
//! {"type":"pret","version":"0.1.0","wit":"dashboard:plugin@2.0.0","moteur":"wasmtime 51.0.2 (pulley64)"}
//! {"type":"http","id":7,"lecture":1,"url":"https://…","entetes":["authorization"]}
//! {"type":"journal","id":7,"message":"…"}
//! {"type":"fin","id":7,"resultat":{"type":"reponse","texte":"{…}"},"calcul_ms":3,"duree_ms":212,"lectures":1,"journal":null}
//! {"type":"protocole","detail":"…"}
//! ```
//!
//! `fuseau` est la table du fuseau du Mac (`fuseau::Fuseau`) : son décalage au début d'une fenêtre de 800 jours centrée
//! sur le rendu, puis chaque changement d'heure (instant, nouveau décalage), 64 au plus. Une table que l'hôte ne juge
//! pas valide (champ absent, changements hors de la fenêtre ou qui ne croissent pas, décalage hors de ±1 080 minutes)
//! refuse la ligne entière : une ligne `protocole` dit pourquoi, et le rendu ne part pas.

use serde::{Deserialize, Serialize};

use crate::fuseau::Fuseau;
use crate::rendu::{EchecHttp, ErreurPlugin, FinRendu, Rendu};

/// Un message de l'application.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "op", rename_all = "kebab-case")]
pub enum Entree {
    /// Lancer un rendu.
    Rendre {
        /// Le numéro du rendu, choisi par l'application, unique parmi les rendus en cours.
        id: u64,
        /// Le chemin du module (l'instantané privé de l'application, jamais le dossier de l'auteur).
        module: String,
        /// L'empreinte approuvée des octets du module.
        sha256: String,
        /// La configuration de l'exemplaire, texte JSON.
        config: String,
        /// Le fuseau du Mac : sa table de changements d'heure, jugée à la lecture (une table refusée refuse la ligne).
        fuseau: Fuseau,
    },
    /// Le résultat d'une lecture demandée par l'hôte.
    Http {
        /// Le rendu.
        id: u64,
        /// Le numéro de la lecture dans ce rendu.
        lecture: u32,
        /// Ce que l'application a obtenu.
        resultat: ResultatHttp,
    },
    /// Arrêter un rendu en cours (l'exemplaire a été retiré, la page fermée, le rendu remplacé).
    Annuler {
        /// Le rendu.
        id: u64,
    },
    /// Arrêter l'hôte.
    Quitter,
}

/// Le résultat d'une lecture, tel que l'application le rend.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum ResultatHttp {
    /// Une réponse complète.
    Reponse {
        /// Le statut.
        statut: u16,
        /// Les en-têtes, paires (nom, valeur).
        #[serde(default)]
        entetes: Vec<(String, String)>,
        /// Le corps, en base64 standard.
        corps_b64: String,
    },
    /// Refusée avant tout envoi ; la raison, en une phrase.
    Refusee {
        /// La raison.
        raison: String,
    },
    /// Le serveur n'a pas pu être joint.
    Injoignable {
        /// La raison.
        raison: String,
    },
    /// Pas de réponse complète à temps.
    DelaiDepasse,
    /// Le corps dépasse 1 Mo.
    TropGrosse,
    /// Une redirection, jamais suivie.
    Redirection {
        /// Son statut.
        statut: u16,
    },
}

/// Un message de l'hôte.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum Sortie {
    /// L'hôte est prêt (première ligne, toujours).
    Pret {
        /// La version de l'hôte.
        version: &'static str,
        /// Le paquet du contrat.
        wit: &'static str,
        /// Le moteur.
        moteur: &'static str,
    },
    /// Le plugin demande une lecture : l'application la juge et répond par `{"op":"http"}`.
    Http {
        /// Le rendu.
        id: u64,
        /// Le numéro de la lecture (1, 2, …).
        lecture: u32,
        /// L'adresse demandée (2 048 octets au plus).
        url: String,
        /// Les en-têtes NOMMÉS par le plugin (jamais une valeur).
        entetes: Vec<String>,
    },
    /// Une ligne de journal du plugin.
    Journal {
        /// Le rendu.
        id: u64,
        /// La ligne, bornée.
        message: String,
    },
    /// Un rendu est fini.
    Fin {
        /// Le rendu.
        id: u64,
        /// Comment.
        resultat: ResultatFin,
        /// Le calcul consommé, en millisecondes.
        calcul_ms: u64,
        /// La durée totale, en millisecondes.
        duree_ms: u64,
        /// Les lectures demandées.
        lectures: u32,
        /// La dernière ligne de journal.
        journal: Option<String>,
    },
    /// Une ligne reçue n'a pas été comprise. Jamais la ligne elle-même (elle peut porter un corps de réponse).
    Protocole {
        /// Ce qui n'allait pas.
        detail: String,
    },
}

/// Comment un rendu a fini, sur le fil.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "type", rename_all = "kebab-case")]
pub enum ResultatFin {
    /// La réponse du plugin, texte JSON que l'application juge comme celle de tout autre transport.
    Reponse {
        /// Le texte.
        texte: String,
    },
    /// Le plugin dit qu'il ne peut pas rendre.
    Erreur {
        /// `configuration`, `service` ou `interne`.
        cote: &'static str,
        /// Ce qu'il dit, borné.
        message: String,
    },
    /// La boîte a arrêté le rendu ou n'a pas pu le lancer.
    Echec {
        /// Le code stable (`Echec::code`).
        cause: &'static str,
        /// Le détail éventuel.
        detail: Option<String>,
    },
}

impl ResultatHttp {
    /// La forme qu'en voit le plugin. Un corps qui n'est pas du base64 valide est une faute de l'application : le
    /// plugin reçoit `injoignable`, et l'appelant le dit par une ligne `protocole`.
    ///
    /// # Errors
    /// Le texte de la ligne `protocole` à envoyer, avec l'échec à donner au plugin.
    pub fn en_reponse(self) -> Result<Result<crate::rendu::ReponseHttp, EchecHttp>, (String, EchecHttp)> {
        use base64::Engine as _;
        Ok(match self {
            ResultatHttp::Reponse { statut, entetes, corps_b64 } => {
                // Au pire 4/3 de 1 Mo : au-delà, le corps décodé dépasserait la borne ; inutile de le décoder.
                if corps_b64.len() > crate::bornes::CORPS / 3 * 4 + 4 {
                    return Ok(Err(EchecHttp::TropGrosse));
                }
                match base64::engine::general_purpose::STANDARD.decode(corps_b64.as_bytes()) {
                    Ok(corps) => Ok(crate::rendu::ReponseHttp { statut, entetes, corps }),
                    Err(_) => {
                        return Err((
                            "corps de réponse : base64 illisible".to_owned(),
                            EchecHttp::Injoignable("réponse de l'application illisible".to_owned()),
                        ));
                    }
                }
            }
            ResultatHttp::Refusee { raison } => Err(EchecHttp::Refusee(raison)),
            ResultatHttp::Injoignable { raison } => Err(EchecHttp::Injoignable(raison)),
            ResultatHttp::DelaiDepasse => Err(EchecHttp::DelaiDepasse),
            ResultatHttp::TropGrosse => Err(EchecHttp::TropGrosse),
            ResultatHttp::Redirection { statut } => Err(EchecHttp::Redirection(statut)),
        })
    }
}

impl Sortie {
    /// La ligne `fin` d'un rendu.
    #[must_use]
    pub fn fin(id: u64, rendu: Rendu) -> Self {
        let resultat = match rendu.fin {
            FinRendu::Reponse(texte) => ResultatFin::Reponse { texte },
            FinRendu::Erreur(erreur) => {
                let (cote, message) = match erreur {
                    ErreurPlugin::Configuration(m) => ("configuration", m),
                    ErreurPlugin::Service(m) => ("service", m),
                    ErreurPlugin::Interne(m) => ("interne", m),
                };
                ResultatFin::Erreur { cote, message }
            }
            FinRendu::Echec(echec) => ResultatFin::Echec { cause: echec.code(), detail: echec.detail() },
        };
        Sortie::Fin {
            id,
            resultat,
            calcul_ms: u64::try_from(rendu.calcul.as_millis()).unwrap_or(u64::MAX),
            duree_ms: u64::try_from(rendu.duree.as_millis()).unwrap_or(u64::MAX),
            lectures: rendu.lectures,
            journal: rendu.journal,
        }
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;
    use crate::fuseau::{Changement, ErreurFuseau};
    use crate::rendu::Echec;

    /// La ligne `rendre` que `ProtocoleBoite.rendre` (Swift) écrit pour la table de `TableFuseau.swift` ci-dessous,
    /// CARACTÈRE POUR CARACTÈRE (clés triées, sans espace) : `ProtocoleBoiteEcritureTests` en teste l'écriture sur ce
    /// même texte, ce test-ci sa lecture. Si l'un des deux change, l'autre rougit.
    const LIGNE_DU_DASHBOARD: &str = r#"{"config":"{}","fuseau":{"changements":[{"decalage_min":120,"epoque_s":1774746000},{"decalage_min":60,"epoque_s":1792890000}],"debut_s":1763000000,"decalage_debut_min":60,"fin_s":1832000000},"id":7,"module":"/m.wasm","op":"rendre","sha256":"ab"}"#;

    #[test]
    fn une_demande_de_rendu_se_lit() -> Result<(), serde_json::Error> {
        let entree: Entree = serde_json::from_str(LIGNE_DU_DASHBOARD)?;
        let attendu = Fuseau::nouveau(
            1_763_000_000,
            1_832_000_000,
            60,
            vec![
                Changement { epoque_s: 1_774_746_000, decalage_min: 120 },
                Changement { epoque_s: 1_792_890_000, decalage_min: 60 },
            ],
        );
        let Ok(fuseau) = attendu else { unreachable!("la table du Dashboard est valide : {attendu:?}") };
        assert_eq!(
            entree,
            Entree::Rendre {
                id: 7,
                module: "/m.wasm".to_owned(),
                sha256: "ab".to_owned(),
                config: "{}".to_owned(),
                fuseau
            }
        );
        // Ce que la table dit une fois lue : Paris passe à l'heure d'été à l'instant du premier changement.
        let Entree::Rendre { fuseau, .. } = entree else { unreachable!("une demande de rendu") };
        assert_eq!([1_774_745_999, 1_774_746_000].map(|t| fuseau.decalage_a(t)), [60, 120]);
        Ok(())
    }

    /// La ligne de rendu avec `fuseau` à la place de la table du Dashboard (`None` : sans la clé).
    fn ligne_avec(fuseau: Option<&str>) -> String {
        let table = fuseau.map_or(String::new(), |f| format!(r#","fuseau":{f}"#));
        format!(r#"{{"op":"rendre","id":7,"module":"/m.wasm","sha256":"ab","config":"{{}}"{table}}}"#)
    }

    fn refus(fuseau: Option<&str>) -> String {
        match serde_json::from_str::<Entree>(&ligne_avec(fuseau)) {
            Ok(e) => unreachable!("une table refusée a été lue : {e:?}"),
            Err(e) => e.to_string(),
        }
    }

    #[test]
    fn une_table_de_fuseau_mal_formee_refuse_la_ligne_entiere_avec_sa_raison() {
        let changements = |n: usize| -> String {
            let liste: Vec<String> = (1..=n).map(|i| format!(r#"{{"epoque_s":{i},"decalage_min":60}}"#)).collect();
            format!(r#"{{"debut_s":0,"fin_s":1000,"decalage_debut_min":0,"changements":[{}]}}"#, liste.join(","))
        };
        let tableau = [
            (
                "non croissante",
                r#"{"debut_s":0,"fin_s":1000,"decalage_debut_min":0,"changements":[{"epoque_s":9,"decalage_min":60},{"epoque_s":9,"decalage_min":120}]}"#
                    .to_owned(),
                ErreurFuseau::ChangementsNonCroissants(2).to_string(),
            ),
            (
                "hors fenêtre",
                r#"{"debut_s":0,"fin_s":1000,"decalage_debut_min":0,"changements":[{"epoque_s":1001,"decalage_min":60}]}"#
                    .to_owned(),
                ErreurFuseau::ChangementHorsFenetre(1).to_string(),
            ),
            ("65 changements", changements(65), ErreurFuseau::TropDeChangements(65).to_string()),
            (
                "décalage hors bornes",
                r#"{"debut_s":0,"fin_s":1000,"decalage_debut_min":1081,"changements":[]}"#.to_owned(),
                ErreurFuseau::DecalageHorsBornes { rang: 0, minutes: 1081 }.to_string(),
            ),
            (
                "champ absent (changements)",
                r#"{"debut_s":0,"fin_s":1000,"decalage_debut_min":0}"#.to_owned(),
                "missing field `changements`".to_owned(),
            ),
            (
                "champ absent (decalage_debut_min)",
                r#"{"debut_s":0,"fin_s":1000,"changements":[]}"#.to_owned(),
                "missing field `decalage_debut_min`".to_owned(),
            ),
        ];
        for (nom, table, attendu) in tableau {
            let dit = refus(Some(&table));
            assert!(dit.contains(&attendu), "{nom} : « {attendu} » attendu dans « {dit} »");
        }
        // La table entière manque : une demande sans fuseau n'est plus une demande (l'ancien `decalage_minutes` seul non
        // plus : un Dashboard qui parle l'ancienne forme est refusé, pas servi en UTC).
        assert!(refus(None).contains("missing field `fuseau`"));
        let ancienne = r#"{"op":"rendre","id":7,"module":"/m.wasm","sha256":"ab","config":"{}","decalage_minutes":60}"#;
        assert!(serde_json::from_str::<Entree>(ancienne).is_err());
        // Contrôle positif : la même ligne avec 64 changements est lue.
        assert!(serde_json::from_str::<Entree>(&ligne_avec(Some(&changements(64)))).is_ok());
    }

    #[test]
    fn un_resultat_http_se_lit_et_se_decode() -> Result<(), serde_json::Error> {
        let entree: Entree = serde_json::from_str(
            r#"{"op":"http","id":7,"lecture":1,"resultat":{"type":"reponse","statut":200,"entetes":[["content-type","text/plain"]],"corps_b64":"b2s="}}"#,
        )?;
        match entree {
            Entree::Http { resultat, .. } => assert_eq!(
                resultat.en_reponse(),
                Ok(Ok(crate::rendu::ReponseHttp {
                    statut: 200,
                    entetes: vec![("content-type".to_owned(), "text/plain".to_owned())],
                    corps: b"ok".to_vec(),
                }))
            ),
            autre => assert_eq!(format!("{autre:?}"), "une ligne http"),
        }
        Ok(())
    }

    #[test]
    fn un_corps_illisible_est_dit_et_le_plugin_recoit_injoignable() {
        let r = ResultatHttp::Reponse { statut: 200, entetes: vec![], corps_b64: "%%%".to_owned() };
        assert!(matches!(r.en_reponse(), Err((_, EchecHttp::Injoignable(_)))));
    }

    #[test]
    fn un_corps_trop_long_n_est_pas_decode() {
        let r = ResultatHttp::Reponse { statut: 200, entetes: vec![], corps_b64: "A".repeat(crate::bornes::CORPS * 2) };
        assert_eq!(r.en_reponse(), Ok(Err(EchecHttp::TropGrosse)));
    }

    #[test]
    fn les_echecs_de_l_application_passent_tels_quels() {
        assert_eq!(ResultatHttp::Redirection { statut: 302 }.en_reponse(), Ok(Err(EchecHttp::Redirection(302))));
        assert_eq!(ResultatHttp::DelaiDepasse.en_reponse(), Ok(Err(EchecHttp::DelaiDepasse)));
    }

    #[test]
    fn la_ligne_fin_porte_le_code_stable() -> Result<(), serde_json::Error> {
        let rendu = Rendu {
            fin: FinRendu::Echec(Echec::AccesRefuse(vec!["wasi:filesystem/types@0.2.6".to_owned()])),
            calcul: Duration::from_millis(3),
            duree: Duration::from_millis(5),
            lectures: 0,
            journal: None,
        };
        let ligne = serde_json::to_string(&Sortie::fin(9, rendu))?;
        assert_eq!(
            ligne,
            r#"{"type":"fin","id":9,"resultat":{"type":"echec","cause":"acces-refuse","detail":"wasi:filesystem/types@0.2.6"},"calcul_ms":3,"duree_ms":5,"lectures":0,"journal":null}"#
        );
        Ok(())
    }

    #[test]
    fn une_ligne_inconnue_ne_se_lit_pas() {
        assert!(serde_json::from_str::<Entree>(r#"{"op":"lancer-un-shell"}"#).is_err());
    }
}
