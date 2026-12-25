// ArchiveVente.swift
//
// Ce que la vente garde sur ce Mac, en DEUX exemplaires : un fichier d'Application Support et le trousseau. Effacer ou modifier
// l'un ne remet pas l'essai à zéro, et la panne de l'un ne ferme rien. Pour la licence, l'activation ou le retrait le plus récent
// des deux gagne (une licence libérée ne revient pas par l'exemplaire qu'on n'a pas pu réécrire) ; pour l'essai, le compte le
// plus avancé.
//
// La licence n'est pas un secret de compte : elle ne vaut que sur ce Mac et ne contient ni la clé entière ni la personne. Le
// fichier n'est quand même lisible que par elle.

import Foundation
import MonitorEngine

struct DossierVente: Codable, Equatable, Sendable {
    /// Le compteur s'arrête là. S'il la dépassait, un exemplaire modifié à la main rendrait les deux illisibles à l'écriture
    /// suivante, et un essai neuf commencerait.
    static let revisionMax = 1_000_000_000

    var revision = 1
    var essai: CompteEssai
    var licence: String?
    var activeeLe: Date?
    /// La dernière question posée au service, réussie ou non : une par mois au plus.
    var verifieeLe: Date?
    /// Le service a dit que la licence ne valait plus.
    var retiree: Bool?
    /// Quand la licence est arrivée ou partie. `nil` : jamais, ou dossier d'une version qui ne le notait pas.
    var licenceChangeeLe: Date?
    /// « Libérer » est parti sans réponse : la place est peut-être déjà rendue.
    var liberationEnAttente: Bool?
    /// Où la pause des alertes a déjà été dite (`CanalDAlerte.id`) : une seule fois par fin d'essai.
    var pauseDite: [String]?

    static func lire(_ texte: String) -> DossierVente? {
        guard let d = try? JSONDecoder().decode(DossierVente.self, from: Data(texte.utf8)),
              d.essai.plausible, (1...revisionMax).contains(d.revision) else { return nil }
        return d
    }

    var texte: String? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Pose une licence ou la retire (`nil`), et date le changement. Toujours après le précédent : une horloge corrigée entre les
    /// deux ne doit pas faire gagner l'ancien.
    mutating func changerLicence(_ jeton: String?, le maintenant: Date) {
        licence = jeton
        activeeLe = jeton == nil ? nil : maintenant
        liberationEnAttente = nil
        licenceChangeeLe = max(maintenant, licenceChangeeLe?.addingTimeInterval(1) ?? .distantPast)
    }

    /// La licence se juge à sa date, pas à la révision : entrée pendant que le trousseau refusait la lecture, elle n'est que dans un
    /// fichier neuf, de petite révision. Sans date, ou à dates égales, la plus haute révision fait foi.
    ///
    /// Le compte vient en bloc de l'exemplaire qui a le plus de jours : ses dates vont avec son nombre. Prix accepté : un jour
    /// rendu après un saut d'horloge peut se reperdre si un exemplaire n'a pas pu être réécrit.
    static func fusionner(_ exemplaires: [DossierVente]) -> DossierVente? {
        func rang(_ d: DossierVente) -> (Date, Int) { (d.licenceChangeeLe ?? .distantPast, d.revision) }
        guard var base = exemplaires.max(by: { rang($0) < rang($1) }),
              let compte = exemplaires.max(by: { ($0.essai.utilises, $0.revision) < ($1.essai.utilises, $1.revision) })?.essai,
              let revision = exemplaires.map(\.revision).max()
        else { return nil }
        base.essai = compte
        base.revision = revision
        return base
    }
}

/// Un endroit où garder le dossier.
struct SupportVente: Sendable {
    typealias Lecture = TrousseauDuProduit.Lecture

    var lire: @Sendable () -> Lecture
    var ecrire: @Sendable (String) -> Void

    static func trousseau(compte: String) -> SupportVente {
        SupportVente(lire: { TrousseauDuProduit.lire(compte) }, ecrire: { TrousseauDuProduit.ecrire($0, compte: compte) })
    }

    static func fichier(_ url: URL) -> SupportVente {
        SupportVente(lire: {
            do { return .texte(String(decoding: try Data(contentsOf: url), as: UTF8.self)) }
            catch CocoaError.fileReadNoSuchFile { return .absent }
            catch { return .refusee }
        }, ecrire: { texte in
            let gestion = FileManager.default
            try? gestion.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? Data(texte.utf8).write(to: url, options: .atomic)) != nil else { return }
            try? gestion.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        })
    }
}

/// UN exemplaire, lu et écrit hors du fil principal. Un acteur chacun : pendant que le trousseau attend une réponse de la personne,
/// le fichier se lit et s'écrit.
actor ExemplaireVente {
    private let support: SupportVente
    private var ecrite = 0

    init(_ support: SupportVente) { self.support = support }

    func lire() -> SupportVente.Lecture { support.lire() }

    /// Une écriture partie avant une plus récente ne passe jamais après elle.
    func ecrire(_ d: DossierVente) {
        guard d.revision >= ecrite, let texte = d.texte else { return }
        ecrite = d.revision
        support.ecrire(texte)
    }
}
