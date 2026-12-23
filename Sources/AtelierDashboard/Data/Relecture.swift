import Foundation

// Cadence de relecture d'une source distante (agenda, sources des unités) — PUR, testable.
//
// Pourquoi : `AppModel.refresh` tourne toutes les 10 s (horloge, services, serveur). L'agenda iCal
// entier y était re-téléchargé et re-parsé, et Square interrogé deux fois, à chaque tick, pour des
// données qui bougent à l'échelle de la minute. Chaque source garde sa dernière valeur et ne se
// relit qu'à son rythme ; le tri et le retrait des RDV terminés, eux, restent faits à chaque tick.
/// `package` depuis P2c : une unité d'un module séparé (la caisse, les rendez-vous de l'atelier) relit sa source à son rythme
/// et déclare sa cadence chez elle (`extension Relecture`), jamais au cœur.
public struct Relecture: Equatable, Sendable {
    /// Délai entre deux relectures après un succès.
    let periode: TimeInterval
    /// Délai avant un nouvel essai après un échec (plus court : on veut revenir vite).
    let reessai: TimeInterval
    /// Au-delà de ce délai sans succès, la dernière valeur n'est plus montrée.
    let oubli: TimeInterval

    private(set) var derniereTentative: Date?
    private(set) var dernierSucces: Date?
    private(set) var derniereReussie = false
    /// Empreinte de ce qui désigne la source (URL, jeton). Elle change → relecture immédiate.
    private(set) var cle: Int?

    public init(periode: TimeInterval, reessai: TimeInterval, oubli: TimeInterval) {
        self.periode = periode; self.reessai = reessai; self.oubli = oubli
    }

    /// - Un changement de JOUR relit aussitôt : les libellés « Auj. »/« Demain » et le CA du jour sont
    ///   calculés à la lecture, une liste d'hier les garderait faux après minuit.
    public func doitRelire(maintenant: Date, cle: Int?, calendrier: Calendar = .current) -> Bool {
        guard let derniereTentative else { return true }
        if cle != self.cle { return true }
        if !calendrier.isDate(derniereTentative, inSameDayAs: maintenant) { return true }
        let attente = derniereReussie ? periode : reessai
        return maintenant.timeIntervalSince(derniereTentative) >= attente
    }

    public mutating func noter(succes: Bool, maintenant: Date, cle: Int?) {
        if cle != self.cle { dernierSucces = nil }   // une autre source : l'ancien succès ne compte plus
        self.cle = cle
        derniereTentative = maintenant
        derniereReussie = succes
        if succes { dernierSucces = maintenant }
    }

    /// Vrai quand la dernière valeur gardée ne doit plus être montrée (jamais lue, source changée
    /// sans succès depuis, ou trop vieille).
    public func estPerimee(maintenant: Date) -> Bool {
        guard let dernierSucces else { return true }
        return maintenant.timeIntervalSince(dernierSucces) > oubli
    }

    /// Pour le résumé du réveil : nil = jamais tentée, true = une liste valable est gardée,
    /// false = tentée sans liste valable (échecs, ou dernier succès trop vieux).
    public func lectureConnue(maintenant: Date) -> Bool? {
        guard derniereTentative != nil else { return nil }
        return !estPerimee(maintenant: maintenant)
    }

    static let agenda = Relecture(periode: 5 * 60, reessai: 30, oubli: 30 * 60)

    /// Les conditions « current » d’Open-Meteo sont au quart d’heure : 10 min suffisent (la météo
    /// affichée n’expire pas, comme avant : un échec garde la dernière).
    static let meteo = Relecture(periode: 10 * 60, reessai: 60, oubli: .infinity)

    /// Empreinte d'un secret pour `cle` : jamais le secret lui-même dans un champ de plus.
    /// `Hasher` est salé par processus : l'empreinte ne vaut que dans cette exécution, et c'est voulu.
    public static func empreinte(_ parties: String?...) -> Int? {
        guard parties.allSatisfy({ $0 != nil }) else { return nil }
        var h = Hasher()
        for p in parties { h.combine(p) }
        return h.finalize()
    }
}

// Assemblage des RDV affichés — PUR, testable (relu à chaque tick et à chaque lecture arrivée).
//
// Règles (revue du 06/11) :
// - une source CONNUE (lue au moins une fois, pas périmée) donne sa liste, même vide : « aucun RDV »
//   est une réponse ;
// - une source jamais lue, sans secret, ou périmée (trop d'échecs) ne dit rien ;
// - si AUCUNE source ne dit rien, l'affichage courant reste (on ne prétend pas « aucun RDV » faute
//   d'avoir pu lire : au réveil le Wi-Fi n'est souvent pas encore là) ;
// - dans tous les cas, les RDV terminés sortent, et le prochain qui démarre dans moins de 15 min
//   passe devant celui en cours.
enum AssemblageRdv {
    static func assembler(sources: [[Appointment]?], actuel: [Appointment], maintenant: Date) -> [Appointment] {
        let connues = sources.compactMap { $0 }
        return ordonner(connues.isEmpty ? actuel : connues.flatMap { $0 }, maintenant: maintenant)
    }

    static func ordonner(_ rdv: [Appointment], maintenant now: Date) -> [Appointment] {
        // 1) On écarte les RDV TERMINÉS (now >= fin). Un RDV EN COURS est donc gardé.
        var upcoming = rdv.filter { !$0.ended(now) }.sorted { $0.start < $1.start }
        // 2) Mise en avant : on RESTE sur le RDV en cours (1er par défaut), SAUF si
        //    le prochain démarre dans < 15 min → on le passe devant pour s'y préparer.
        if let progIdx = upcoming.firstIndex(where: { $0.inProgress(now) }),
           let nextIdx = upcoming.firstIndex(where: { $0.start > now }),
           upcoming[nextIdx].start.timeIntervalSince(now) < 15 * 60 {
            let next = upcoming.remove(at: nextIdx)
            upcoming.insert(next, at: progIdx)
        }
        return upcoming
    }
}
