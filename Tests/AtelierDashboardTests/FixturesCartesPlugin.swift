import Foundation
import MonitorEngine
@testable import AtelierDashboard

/// Des cartes détaillées de plugin FICTIVES (tâche #82), pour le plan, l'épreuve « rien ne sort de sa case » et les
/// captures. Elles reprennent la maquette validée (la nuit du 15/12, l'après-midi chargé) et poussent les bornes du
/// contrat (cinquante lignes, huit places, deux rails, noms au plus long, pièces écartées).
enum FixturesCartesPlugin {
    /// 15/12/2026 00:00 à Paris (UTC+1).
    static let minuit = 1_797_289_200
    static let fuseau = TimeZone(identifier: "Europe/Paris")!

    static func h(_ heures: Double) -> Int { minuit + Int(heures * 3600) }

    static let barres = PieceCarte.barres(valeurs: [22, 44, 54, 4, 6, 54, 6], libelles: ["mer", "jeu", "ven", "sam", "dim", "lun", "auj"],
                                         surlignee: 6, legende: "temps d'attente par jour")
    static let chiffres = PieceCarte.chiffres([ChiffreCarte(valeur: "225", libelle: "tâches aujourd'hui"),
                                               ChiffreCarte(valeur: "1 h 00", libelle: "attente cumulée"),
                                               ChiffreCarte(valeur: "8 min", libelle: "la plus longue")])

    static func libres(_ n: Int, courte: Bool = true) -> [PlaceCarte] {
        (1...n).map { PlaceCarte(etat: .libre, titre: "place \($0)") } + (courte ? [PlaceCarte(etat: .libre, titre: "court", courte: true)] : [])
    }

    static let mac = ColonneCarte(titre: "Mac", sousTitre: "libre", icone: "desktopcomputer", pieces: [
        .places(titre: nil, places: libres(2)),
        .phrase(PhraseCarte(texte: "Personne n'attend.")),
        .phrase(PhraseCarte(texte: "Le Mac n'est pas en pause : un essai lancé maintenant part tout de suite.")),
    ])

    /// La nuit de la maquette : le serveur en pause pour la sauvegarde, dix-huit tâches en attente.
    static var nuit: CartePlugin {
        let file: [LigneCarte] = [
            LigneCarte(rang: 1, icone: "testtube.2", titre: "Karn", precision: "Android", etiquettes: [.priorite], duree: "35 min"),
            LigneCarte(rang: 2, icone: "shippingbox.fill", titre: "Relais", precision: "construction d'image", etiquettes: [.priorite], duree: "33 min"),
            LigneCarte(rang: 3, icone: "shippingbox.fill", titre: "sans projet", precision: "docker run", etiquettes: [.court], duree: "33 min"),
            LigneCarte(rang: 4, icone: "testtube.2", titre: "Un nouveau taff", precision: "banc catalogue", etiquettes: [.court], duree: "33 min"),
            LigneCarte(rang: 5, icone: "cube.fill", titre: "Relais", precision: "rendu maquette", etiquettes: [.court], duree: "32 min"),
            LigneCarte(rang: 6, icone: "hammer.fill", titre: "Hub", precision: "build", duree: "31 min"),
            LigneCarte(rang: 7, icone: "hammer.fill", titre: "Travels", precision: "cargo", duree: "30 min"),
            LigneCarte(rang: 8, icone: "testtube.2", titre: "Baluchon", precision: "pytest", duree: "28 min"),
        ]
        return CartePlugin(
            phrase: PhraseCarte(texte: "Tout attend la sauvegarde : reprise à", accent: "04:41"),
            frise: FriseCarte(debut: minuit, fin: h(12), maintenant: h(2 + 5.0 / 60),
                              rails: [RailCarte(plages: [PlageCarte(debut: h(1.5), fin: h(4 + 41.0 / 60), libelle: "sauvegarde")])]),
            colonnes: [mac, ColonneCarte(titre: "Serveur", sousTitre: "en pause · 3 places · 18 en attente", icone: "server.rack", pieces: [
                .places(titre: nil, places: libres(3)),
                .liste(titre: nil, lignes: file, autres: 10, pied: "voie longue : 3 en attente"),
            ])],
            pied: [barres, chiffres])
    }

    /// L'après-midi chargé : le Hub tient sa place depuis 48 min.
    static var charge: CartePlugin {
        CartePlugin(
            phrase: PhraseCarte(texte: "Le Hub tient sa place depuis", accent: "48 min"),
            frise: FriseCarte(debut: h(8), fin: h(20), maintenant: h(15 + 34.0 / 60),
                              rails: [RailCarte(plages: [PlageCarte(debut: h(8), fin: h(8.25))])]),
            colonnes: [
                ColonneCarte(titre: "Mac", sousTitre: "1 sur 2", icone: "desktopcomputer", pieces: [
                    .places(titre: nil, places: [PlaceCarte(etat: .prise, titre: "Dashboard", precision: "tests", duree: "3 min", icone: "testtube.2"),
                                                 PlaceCarte(etat: .libre, titre: "place 2"),
                                                 PlaceCarte(etat: .libre, titre: "court", courte: true)]),
                    .phrase(PhraseCarte(texte: "Personne n'attend.")),
                ]),
                ColonneCarte(titre: "Serveur", sousTitre: "3 sur 3 · 2 en attente", icone: "server.rack", pieces: [
                    .places(titre: nil, places: [
                        PlaceCarte(etat: .prise, titre: "Karn", precision: "cargo", duree: "12 min", icone: "gearshape.fill"),
                        PlaceCarte(etat: .prise, titre: "Relais", precision: "image", duree: "4 min", icone: "shippingbox.fill"),
                        PlaceCarte(etat: .surveiller, titre: "Hub", precision: "vitest", duree: "48 min"),
                        PlaceCarte(etat: .prise, titre: "Baluchon", duree: "40 s", courte: true)]),
                    .liste(titre: nil, lignes: [
                        LigneCarte(rang: 1, icone: "gearshape.fill", titre: "Karn", precision: "tests Rust", duree: "2 min"),
                        LigneCarte(rang: 2, icone: "testtube.2", titre: "Un nouveau taff", precision: "pytest", etiquettes: [.court], duree: "1 min"),
                    ], autres: 0, pied: nil),
                ]),
            ],
            pied: [barres, chiffres])
    }

    /// Les bornes : cinquante lignes (et 30 de plus), huit places sur le serveur dont une en panne, une suspendue, une
    /// inconnue, des noms au plus long, deux rails, une plage incertaine, des barres non mesurées, deux pièces écartées.
    static var extreme: CartePlugin {
        let long = "un-nouveau-taff-banc-collecte-termes-bi…"
        let lignes = (1...50).map { i in
            LigneCarte(rang: i, icone: "terminal.fill", titre: i % 3 == 0 ? long : "Projet \(i)", precision: i % 2 == 0 ? long : "cargo",
                       etiquettes: i % 5 == 0 ? [.priorite, .suspendu, .longue] : [], duree: "1 h 05", statut: i % 7 == 0 ? .warn : nil)
        }
        let places: [PlaceCarte] = [
            PlaceCarte(etat: .prise, titre: "un-nouveau-taff-banc-co…", precision: "cargo", duree: "12 min 30 s…"),
            PlaceCarte(etat: .surveiller, titre: "Hub", precision: "vitest", duree: "1 h 12"),
            PlaceCarte(etat: .panne, titre: "Karn", precision: "processus arrêté", duree: "2 h"),
            PlaceCarte(etat: .suspendue, titre: "Relais", precision: "suspendu"),
            PlaceCarte(etat: .inconnue, precision: "fiche illisible"),
            PlaceCarte(etat: .libre, titre: "place 6"),
            PlaceCarte(etat: .libre, titre: "court", courte: true),
            PlaceCarte(etat: .prise, titre: "long-1", precision: "voie longue", duree: "40 min"),
        ]
        return CartePlugin(
            phrase: PhraseCarte(texte: "Le Hub tient sa place depuis bien trop longtemps sur la ferme :", accent: "1 h 12",
                                suite: "et la sauvegarde est peut-être prolongée."),
            frise: FriseCarte(debut: minuit, fin: h(12), maintenant: h(5), rails: [
                RailCarte(libelle: "Mac", plages: [PlageCarte(debut: h(3), fin: h(3.5))]),
                RailCarte(libelle: "Serveur", plages: [PlageCarte(debut: h(1.5), fin: h(4 + 40.0 / 60)),
                                                      PlageCarte(debut: h(4 + 40.0 / 60), fin: h(8), nature: .incertaine)]),
            ]),
            colonnes: [
                ColonneCarte(titre: "Mac", sousTitre: "je ne sais pas : etat.json illisible (schéma 9)", icone: "desktopcomputer", pieces: [
                    .places(titre: nil, places: [PlaceCarte(etat: .inconnue), PlaceCarte(etat: .inconnue), PlaceCarte(etat: .inconnue, courte: true)]),
                    .phrase(PhraseCarte(texte: "Je ne sais pas : charge n'a pas pu être lu sur ce Mac (etat.json d'un schéma inconnu).", statut: .unknown)),
                ]),
                ColonneCarte(titre: "Serveur", sousTitre: "places réduites · 8 places · 80 en attente · garde mémoire", icone: "server.rack", pieces: [
                    .places(titre: "voie longue et places", places: places),
                    .liste(titre: "file", lignes: lignes, autres: 30, pied: "voie longue : 3 en attente"),
                    .phrase(PhraseCarte(texte: "La file garde 4 fiches d'attendants arrêtés, non comptés.")),
                ]),
            ],
            pied: [.barres(valeurs: [nil, nil, 0, 4, 120, 54, 6, 1, 2, 3, 4, 5, 6, 7], libelles: nil, surlignee: 13, legende: "attente par jour (non mesuré avant le 25/11)"),
                   chiffres, .phrase(PhraseCarte(texte: "Mesures depuis le", accent: "25/11"))],
            ecartees: [EcarteeCarte(zone: "colonne", piece: "graphe", inconnue: true), EcarteeCarte(zone: "pied", piece: "barres", inconnue: false)])
    }

    /// La nuit, avec une file de cinquante lignes écrites et trente de plus (situation 19 du BRIEF).
    static var fileLongue: CartePlugin {
        let n = nuit
        let lignes = (1...50).map { LigneCarte(rang: $0, icone: "terminal.fill", titre: "Projet \($0)", precision: "cargo", duree: "\(60 - $0) min") }
        var colonnes = n.colonnes
        colonnes[1] = ColonneCarte(titre: "Serveur", sousTitre: "en pause · 3 places · 80 en attente", icone: "server.rack",
                                   pieces: [.places(titre: nil, places: libres(3)), .liste(titre: nil, lignes: lignes, autres: 30, pied: nil)])
        return CartePlugin(phrase: n.phrase, frise: n.frise, colonnes: colonnes, pied: n.pied)
    }

    /// Une carte minimale : une phrase seule.
    static var phraseSeule: CartePlugin { CartePlugin(phrase: PhraseCarte(texte: "Tout est libre")) }

    /// Des phrases de colonne qui ne tiennent pas sur une ligne (situation 12 : « …d'un processus arrêté, non co… »),
    /// l'une avec un fragment accentué, l'autre au plus long du contrat (120 caractères), dans les deux largeurs de colonne.
    static var phrasesLongues: CartePlugin {
        let fiches = PieceCarte.phrase(PhraseCarte(texte: "La file garde 1 fiche d'un processus arrêté, non comptée."))
        let garde = PieceCarte.phrase(PhraseCarte(
            texte: "Mémoire critique sur la ferme :", accent: "plus aucun départ",
            suite: ", sauf la place courte, tant que la garde de la mémoire reste au-dessus de son seuil.", statut: .warn))
        let inconnue = PieceCarte.phrase(PhraseCarte(
            texte: "Je ne sais pas : charge n'a pas pu être lu sur ce Mac (etat.json d'un schéma inconnu, écrit après ce Dashboard).",
            statut: .unknown))
        return CartePlugin(
            phrase: PhraseCarte(texte: "2 tâches en cours, 1 en attente, rien d'anormal."),
            colonnes: [
                ColonneCarte(titre: "Mac", sousTitre: "2 places · 1 en attente", icone: "desktopcomputer", pieces: [
                    .places(titre: nil, places: libres(2)), fiches, inconnue]),
                ColonneCarte(titre: "Serveur", sousTitre: "places réduites", icone: "server.rack", pieces: [
                    .places(titre: nil, places: libres(3)), garde, fiches]),
            ])
    }

    /// Les sept jours tels que Tâches lourdes 1.6.0 les écrit : chaque barre porte son détail (17/12).
    static let barresDetaillees: PieceCarte = {
        let jours = ["vendredi 11/12", "samedi 12/12", "dimanche 13/12", "lundi 14/12", "mardi 15/12", "mercredi 16/12", "jeudi 17/12"]
        let valeurs: [Double?] = [nil, 0.6, 2, 40, 1200, 2980, 3615]
        var details: [[DetailCarte]] = []
        for (jour, v) in zip(jours, valeurs) {
            let entete = DetailCarte(libelle: "jour", valeur: jour)
            guard let v else { details.append([entete, DetailCarte(libelle: "mesures", valeur: "non mesuré")]); continue }
            let n = Int(v)
            details.append([entete,
                            DetailCarte(libelle: "tâches faites", valeur: "\(n / 10 + 7)"),
                            DetailCarte(libelle: "attentes", valeur: "\(n / 20)"),
                            DetailCarte(libelle: "attente cumulée", valeur: "\(n / 60) h"),
                            DetailCarte(libelle: "plus longue", valeur: "1 h 23")])
        }
        return .barres(valeurs: valeurs, libelles: ["ven", "sam", "dim", "lun", "mar", "mer", "jeu"], surlignee: 6,
                       legende: "minutes d'attente par jour (serveur)", details: details)
    }()

    /// Les vingt-quatre heures (quand `charge` publie `heures`) : deux heures non mesurées, l'heure en cours surlignée.
    static let barresHeures: PieceCarte = {
        var valeurs: [Double?] = []
        var libelles: [String] = []
        var details: [[DetailCarte]] = []
        for k in 0..<24 {
            let h = (k + 15) % 24
            let n = (k * 7) % 13 * 4
            let mesuree = k != 3 && k != 4
            valeurs.append(mesuree ? Double(n) : nil)
            libelles.append("\(h)h")
            let heure = DetailCarte(libelle: "heure", valeur: "\(h):00 – \((h + 1) % 24):00")
            details.append(mesuree
                ? [heure, DetailCarte(libelle: "tâches faites", valeur: "\(n + 2)"), DetailCarte(libelle: "attente cumulée", valeur: "\(n) min")]
                : [heure, DetailCarte(libelle: "mesures", valeur: "non mesuré")])
        }
        return .barres(valeurs: valeurs, libelles: libelles, surlignee: 23,
                       legende: "minutes d'attente par heure, dernières 24 h", details: details)
    }()

    /// La colonne du serveur TELLE QU'ELLE A ÉTÉ VUE le 17/12 (une place ouverte sur trois, fermées par le disque, la courte au
    /// budget dépassé, la voie longue et sa file, quinze en attente) avec une phrase de colonne de la longueur voulue.
    /// `heures` : le pied avec la rangée des 24 h et le chiffre « sur 24 h ».
    static func serveurReel(phrase: String = "La file garde 2 fiches de processus arrêtés, non comptées.", heures: Bool = true) -> CartePlugin {
        func fermee(_ n: Int) -> PlaceCarte {
            PlaceCarte(cle: "place-serveur-\(n)", etat: .suspendue, titre: "fermée", precision: "disque",
                       details: [DetailCarte(libelle: "pourquoi", valeur: "disque : iowait 53 %"),
                                 DetailCarte(libelle: "disque", valeur: "iowait 53,4 %")])
        }
        let file = (1...15).map { i in
            LigneCarte(rang: i, icone: "hammer.fill", titre: ["Karn", "Relais", "Hub", "Travels", "Baluchon"][i % 5],
                       precision: "cargo", duree: "\(40 - i) min")
        }
        let serveur = ColonneCarte(titre: "Serveur", sousTitre: "1 place sur 3 · 18 en attente", icone: "server.rack", pieces: [
            .places(titre: nil, places: [
                PlaceCarte(etat: .prise, titre: "Un nouveau taff", precision: "docker", duree: "40 min"), fermee(2), fermee(3),
                PlaceCarte(etat: .surveiller, titre: "Atelier mas", precision: "budget dépassé", duree: "1 h", courte: true)]),
            .places(titre: "voie longue", places: [PlaceCarte(etat: .prise, titre: "Economie jetons", precision: "bash", duree: "1 h 30"),
                                                   PlaceCarte(etat: .libre, titre: "longue 2")]),
            .liste(titre: nil, lignes: file, autres: 3, pied: nil),
            .liste(titre: "file de la voie longue", lignes: Array(file.prefix(3)), autres: 0, pied: nil),
            .phrase(PhraseCarte(texte: phrase)),
        ])
        let chiffres = PieceCarte.chiffres([ChiffreCarte(valeur: "340", libelle: "tâches faites aujourd'hui"),
                                            ChiffreCarte(valeur: "2 842", libelle: "sur 7 jours")]
                                           + (heures ? [ChiffreCarte(valeur: "430", libelle: "sur 24 h")]
                                                     : [ChiffreCarte(valeur: "60 h", libelle: "attente cumulée aujourd'hui")]))
        return CartePlugin(
            phrase: PhraseCarte(texte: "Depot attend une place sur la ferme depuis", accent: "41 min", statut: .warn),
            colonnes: [ColonneCarte(titre: "Mac", sousTitre: "1 sur 2 prises", icone: "desktopcomputer", pieces: [
                .places(titre: nil, places: libres(2))]), serveur],
            pied: heures ? [barresDetaillees, barresHeures, chiffres] : [barresDetaillees, chiffres])
    }

    static var toutes: [(nom: String, carte: CartePlugin)] {
        [("nuit", nuit), ("charge", charge), ("file-longue", fileLongue), ("extreme", extreme), ("phrase-seule", phraseSeule),
         ("phrases-longues", phrasesLongues), ("serveur-reel", serveurReel()), ("serveur-reel-sans-24h", serveurReel(heures: false))]
    }
}
