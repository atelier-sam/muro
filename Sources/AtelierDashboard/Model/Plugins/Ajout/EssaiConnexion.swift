import Foundation
import MonitorEngine

// MARK: - Ce que l'essai d'une adresse et d'une clé a donné (pur, testé)
//
// L'essai est une vraie lecture du plugin (`ModelePlugins.essayer`). Ce fichier la met en mots. Deux sources, et l'app croit la sienne :
//  - les CONSTATS (`TemoinLectures`) : ce que l'app a elle-même reçu du serveur pour chaque lecture demandée ;
//  - la réponse du plugin. Ses textes ne sont jamais cités : l'app compte ce qu'elle contient, et écrit elle-même la phrase.
// Un plugin qui répond « tout va bien » alors qu'aucune de ses lectures n'a abouti n'a rien trouvé.
//
// Aucune phrase d'ici ne porte une clé, une adresse ni un texte venu du serveur.

enum IssueEssai: Equatable, Sendable {
    case trouve(Trouvaille)
    /// La raison et le geste à faire, en une phrase.
    case echec(RaisonEssai)
    case pasDeReponse

    var trouvaille: Trouvaille? { if case .trouve(let t) = self { t } else { nil } }

    var phrase: String {
        switch self {
        case .trouve(let t): t.titre
        case .echec(let r): r.phrase
        case .pasDeReponse: L("Pas de réponse. Vérifie l'adresse, et que l'appareil est allumé et sur le même réseau que ce Mac.")
        }
    }
}

struct Trouvaille: Equatable, Sendable {
    /// « 14 appareils trouvés ».
    let titre: String
    /// « 5 lampes », « 2 prises »… Vide quand il n'y a rien à détailler.
    let details: [String]
    /// Pour redessiner la carte avec les vraies données.
    let reponse: ReponsePlugin
}

enum RaisonEssai: Equatable, Sendable {
    case cleRefusee, cleSansDroit
    /// Le serveur demande une clé, et ce plugin n'en envoie aucune.
    case cleDemandee
    case adresseSansReponseUtile
    case redirection, certificat, chiffrementExige
    case serveurEnPanne
    case trop
    /// Le serveur répond, le plugin n'y comprend rien.
    case pasCeServeur
    /// La boîte des plugins, ou ce Mac : l'adresse n'y est pour rien.
    case pluginEnPanne, macSature
    /// La requête n'est pas partie : la saisie ne la forme pas.
    case saisie

    var phrase: String {
        switch self {
        case .cleRefusee: L("L'adresse répond, mais elle refuse ta clé : crée-en une neuve, puis colle-la ici.")
        case .cleSansDroit: L("L'adresse répond, mais ta clé n'a pas le droit de lire : donne-lui ce droit, ou colle une autre clé.")
        case .cleDemandee: L("Cette adresse demande une clé que ce plugin n'envoie pas : vérifie que c'est la bonne adresse.")
        case .adresseSansReponseUtile: L("L'adresse répond, mais pas à cet endroit : vérifie que c'est la bonne adresse.")
        case .redirection: L("Cette adresse renvoie vers une autre : écris celle que ton navigateur affiche à la fin, avec https:// si elle en a un.")
        case .certificat: L("Le certificat de cette adresse n'est pas reconnu par ton Mac : écris l'adresse qui figure sur le certificat, ou fais-le accepter par ton Mac.")
        case .chiffrementExige: L("Ton Mac refuse http:// pour ce site : écris https:// devant l'adresse.")
        case .serveurEnPanne: L("L'adresse répond qu'elle est en panne : attends un peu, puis réessaie.")
        case .trop: L("L'adresse répond, mais beaucoup trop : vérifie que c'est la bonne adresse.")
        case .pasCeServeur: L("L'adresse répond, mais pas comme ce plugin l'attend : vérifie que c'est la bonne adresse.")
        case .pluginEnPanne: L("Le plugin n'a pas pu tourner : réessaie, et préviens son auteur si ça recommence.")
        case .macSature: L("Ton Mac ne peut plus ouvrir de connexion : ferme des applications, puis réessaie.")
        case .saisie: L("Rien n'est parti : relis l'adresse et la clé, puis réessaie.")
        }
    }
}

enum JugementEssai {
    static func juger(_ resultat: Result<ReponsePlugin, EchecLecturePlugin>, constats: [TemoinLectures.Constat], manifeste m: ManifestePlugin) -> IssueEssai {
        let abouties = constats.contains { if case .statut(200...299) = $0 { true } else { false } }
        let refusDeCle = constats.contains(.statut(401)) || constats.contains(.statut(403))
        switch resultat {
        case .success(let r):
            if !constats.isEmpty, !abouties { return pire(constats, m) }
            // Un module qui a un site à lire et n'a rien demandé n'a pas essayé l'adresse, quoi qu'il réponde. Les autres transports
            // lisent sans témoin : leur réponse EST la lecture.
            if constats.isEmpty, case .wasm(_, let hotes) = m.transport, !hotes.isEmpty || m.reglages.contains(where: { $0.type == .adresse }) {
                return .echec(.saisie)
            }
            // Le plugin dit lui-même que ça ne va pas : l'app dit pourquoi si elle l'a vu.
            if r.statut == .fail { return refusDeCle ? pire(constats, m) : .echec(.pasCeServeur) }
            return .trouve(compter(r))
        case .failure(let e):
            if !constats.isEmpty, !abouties || refusDeCle { return pire(constats, m) }
            if abouties, case .boite(.erreurPlugin) = e { return .echec(.pasCeServeur) }
            return issue(e, m)
        }
    }

    /// La raison la plus parlante : celle où la personne peut agir passe devant un simple silence.
    private static func pire(_ constats: [TemoinLectures.Constat], _ m: ManifestePlugin) -> IssueEssai {
        let issues = constats.map { issue($0, m) }
        return issues.min { rang($0) < rang($1) } ?? .pasDeReponse
    }

    private static func rang(_ i: IssueEssai) -> Int {
        switch i {
        case .echec(.cleRefusee), .echec(.cleSansDroit), .echec(.cleDemandee): 0
        case .echec(.certificat), .echec(.chiffrementExige), .echec(.redirection): 1
        case .echec(.serveurEnPanne): 2
        case .echec(.adresseSansReponseUtile), .echec(.trop): 3
        case .pasDeReponse: 4
        case .echec: 5
        case .trouve: 6
        }
    }

    private static func issue(_ c: TemoinLectures.Constat, _ m: ManifestePlugin) -> IssueEssai {
        switch c {
        case .statut(let s): .echec(statut(s, m))
        case .redirection: .echec(.redirection)
        case .certificat: .echec(.certificat)
        case .httpInterdit: .echec(.chiffrementExige)
        case .injoignable, .delaiDepasse: .pasDeReponse
        case .tropGrosse: .echec(.trop)
        case .refusee: .echec(.saisie)
        }
    }

    private static func statut(_ s: Int, _ m: ManifestePlugin) -> RaisonEssai {
        switch s {
        case 401: m.secretsDeLecture.isEmpty ? .cleDemandee : .cleRefusee
        case 403: m.secretsDeLecture.isEmpty ? .cleDemandee : .cleSansDroit
        case 300...399: .redirection
        case 500...599: .serveurEnPanne
        default: .adresseSansReponseUtile
        }
    }

    private static func issue(_ e: EchecLecturePlugin, _ m: ManifestePlugin) -> IssueEssai {
        switch e {
        case .httpStatut(let s): .echec(statut(s, m))
        case .httpReseau(LecteurPlugin.raisonCertificat): .echec(.certificat)
        case .httpReseau(LecteurPlugin.raisonHttpInterdit): .echec(.chiffrementExige)
        case .httpReseau, .httpDelaiDepasse, .annule: .pasDeReponse
        case .httpTropGros: .echec(.trop)
        case .contrat, .sortieVide: .echec(.pasCeServeur)
        case .defautDeSonde: .echec(.macSature)
        case .nonLancable, .boite(.erreurPlugin(cote: "configuration", message: _)): .echec(.saisie)
        case .boite, .processus, .fichierIntrouvable, .fichierIllisible, .fichierPasOrdinaire, .fichierTropGros: .echec(.pluginEnPanne)
        }
    }

    // MARK: Compter

    /// Des nombres, calculés ici : aucun texte de la réponse n'y entre.
    static func compter(_ r: ReponsePlugin) -> Trouvaille {
        // Un appareil montré deux fois ne compte qu'une fois.
        let appareils = Set(r.commandesRiches.compactMap(\.entite))
        if !appareils.isEmpty {
            var parFamille: [String: Int] = [:]
            for a in appareils { parFamille[String(a.prefix { $0 != "." }), default: 0] += 1 }
            var details = familles.compactMap { f in parFamille.removeValue(forKey: f.cle).map { $0 == 1 ? f.un : f.plusieurs($0) } }
            let autres = parFamille.values.reduce(0, +)
            if autres > 0 { details.append(autres == 1 ? L("1 autre") : L("\(autres) autres")) }
            return Trouvaille(titre: appareils.count == 1 ? L("1 appareil trouvé") : L("\(appareils.count) appareils trouvés"), details: details, reponse: r)
        }
        let n = r.commandesRiches.count
        if n > 0 { return Trouvaille(titre: n == 1 ? L("1 élément trouvé") : L("\(n) éléments trouvés"), details: [], reponse: r) }
        guard case .list(let l) = r.donnees else { return Trouvaille(titre: L("Ça répond : 1 valeur reçue"), details: [], reponse: r) }
        let titre = switch l.lignes.count {
        case 0: L("Ça répond, mais il n'y a rien à montrer pour l'instant")
        case 1: L("1 ligne trouvée")
        default: L("\(l.lignes.count) lignes trouvées")
        }
        return Trouvaille(titre: titre, details: [], reponse: r)
    }

    private struct Famille { let cle: String; let un: String; let plusieurs: (Int) -> String }

    /// Dans l'ordre où l'écran les dit. Une famille absente d'ici compte dans « autres ».
    private static var familles: [Famille] {
        [
            Famille(cle: "light", un: L("1 lampe")) { L("\($0) lampes") },
            Famille(cle: "switch", un: L("1 prise")) { L("\($0) prises") },
            Famille(cle: "sensor", un: L("1 capteur")) { L("\($0) capteurs") },
            Famille(cle: "cover", un: L("1 volet ou portail")) { L("\($0) volets ou portails") },
            Famille(cle: "lock", un: L("1 serrure")) { L("\($0) serrures") },
            Famille(cle: "climate", un: L("1 chauffage")) { L("\($0) chauffages") },
            Famille(cle: "fan", un: L("1 ventilateur")) { L("\($0) ventilateurs") },
            Famille(cle: "media_player", un: L("1 lecteur")) { L("\($0) lecteurs") },
            Famille(cle: "scene", un: L("1 ambiance")) { L("\($0) ambiances") },
            Famille(cle: "vacuum", un: L("1 aspirateur")) { L("\($0) aspirateurs") },
        ]
    }
}
