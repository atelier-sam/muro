import Foundation

// Secrets gardés EN MÉMOIRE après leur première lecture (chantier CPU du 06/11).
//
// Pourquoi : une source de secrets inscrite peut être LENTE (un outil externe lancé à chaque lecture),
// et `SecretStore.value` la relançait à CHAQUE appel. Le rafraîchissement de 10 s en faisait cinq sur
// le fil principal, ~2 s chacun : la boucle ne dormait jamais et l'interface figeait. Une valeur se
// garde 15 min ; une absence 60 s (un secret jamais posé ne relance pas la source à chaque tick, et
// se voit vite une fois posé).
//
// Règles :
// - Une seule résolution À LA FOIS par clé : les autres appelants de la même clé attendent son
//   résultat (jamais deux lectures de la source pour la même valeur). Des clés différentes se
//   résolvent en parallèle : la résolution se fait HORS verrou.
// - Une invalidation pendant une résolution en vol gagne : la valeur ramenée (lue avant
//   l'écriture) n'est PAS gardée. Compteur de génération par clé + un global.
// - Un ÉCHEC (délai dépassé, lancement raté) n'est PAS une absence : il se garde 5 s seulement, et
//   une valeur déjà connue continue d'être servie (sinon un hoquet de la source donnait 60 s de faux
//   « service déconnecté », de faux « jeton manquant » et des alertes perdues).
// - Une ABSENCE isolée n'efface pas une valeur connue (revue du 06/11) : une source peut répondre
//   « absent » aussi bien pour un champ qui manque que pour un déchiffrement qui échoue (fichier en
//   cours de réécriture, fork refusé). La première absence après une valeur est traitée comme un
//   échec ; la seconde, 5 s plus tard au moins, l'efface pour de bon.
// - La source signale un changement (`SourceSecrets` : une date de modification, relue au plus
//   toutes les 5 s) : tout se relit, sans oublier les valeurs de secours (une écriture en cours peut
//   faire échouer la lecture). Sans ceci, une clé tournée ailleurs restait servie 15 min.
// - Rien sur disque, rien dans un journal : le cache ne vit que dans ce processus.
/// Ce qu'une lecture a rapporté : la différence entre « pas posé » et « pas pu lire » compte.
public enum ResolutionSecret: Sendable, Equatable {
    case valeur(String)
    /// Lecture faite, rien de posé (aucune source n'a ce champ, ou la source n'est pas installée sur ce Mac).
    case absent
    /// Lecture ratée (délai, lancement) : on ne sait pas.
    case echec
}

public final class CacheSecrets: @unchecked Sendable {

    private struct Entree { let etat: ResolutionSecret; let expire: Date }

    private let condition = NSCondition()
    private var entrees: [SecretKey: Entree] = [:]
    /// Dernière valeur LUE de chaque clé, servie pendant un échec. Oubliée par une invalidation
    /// ou une absence constatée.
    private var connues: [SecretKey: String] = [:]
    private var enVol: Set<SecretKey> = []
    /// Une file de résolution par clé (cf `valeurSansBloquer`), créées à la demande.
    private var files: [SecretKey: DispatchQueue] = [:]
    private var generations: [SecretKey: Int] = [:]
    private var generationGlobale = 0
    /// Absences constatées de suite sur une clé dont une valeur est connue (cf règles).
    private var absencesDeSuite: [SecretKey: Int] = [:]
    /// Surveillance de la source : sa dernière date vue, et quand on l'a relue.
    private var sourceVue: Date??
    private var dernierControleSource: Date?

    private let dureeValeur: TimeInterval
    private let dureeAbsence: TimeInterval
    private let dureeEchec: TimeInterval
    /// Borne d'une attente derrière une résolution en vol : une source est elle-même bornée, ceci n'est
    /// qu'un garde-fou contre une attente sans fin si un résolveur ne revenait jamais.
    private let attenteMax: TimeInterval
    private let horloge: @Sendable () -> Date
    private let resoudre: @Sendable (SecretKey) -> ResolutionSecret
    /// Date de modification de la source des secrets (nil = pas de fichier). Absente = pas de surveillance.
    private let dateSource: (@Sendable () -> Date?)?
    private let intervalleSource: TimeInterval

    public init(dureeValeur: TimeInterval = 15 * 60,
                dureeAbsence: TimeInterval = 60,
                dureeEchec: TimeInterval = 5,
                attenteMax: TimeInterval = 20,
                horloge: @escaping @Sendable () -> Date = { Date() },
                dateSource: (@Sendable () -> Date?)? = nil,
                intervalleSource: TimeInterval = 5,
                resoudre: @escaping @Sendable (SecretKey) -> ResolutionSecret) {
        self.dureeValeur = dureeValeur
        self.dureeAbsence = dureeAbsence
        self.dureeEchec = dureeEchec
        self.attenteMax = attenteMax
        self.horloge = horloge
        self.resoudre = resoudre
        self.dateSource = dateSource
        self.intervalleSource = intervalleSource
    }

    /// Ce qu'on servirait sans résoudre : `.some(v)` (v peut être nil = absence connue), ou `nil` =
    /// rien de frais, il faut résoudre. Ne bloque jamais.
    public func enCache(_ cle: SecretKey) -> String?? {
        condition.lock(); defer { condition.unlock() }
        controlerSource()
        guard let e = entrees[cle], horloge() < e.expire else { return nil }
        return .some(servi(e.etat, cle))
    }

    /// Valeur du secret ; résout (et bloque l'appelant) seulement si le cache n'a rien de frais.
    public func valeur(_ cle: SecretKey) -> String? {
        condition.lock()
        controlerSource()
        let limite = Date().addingTimeInterval(attenteMax)
        var chef = true
        while true {
            if let e = entrees[cle], horloge() < e.expire {
                let v = servi(e.etat, cle)
                condition.unlock()
                return v
            }
            if !enVol.contains(cle) { break }
            // Une autre résolution de la même clé est en cours : attendre son résultat.
            if !condition.wait(until: limite) {
                // Garde-fou dépassé : on résout nous-même, SANS toucher au marqueur du chef.
                chef = false
                break
            }
        }
        if chef { enVol.insert(cle) }
        let generation = (generations[cle] ?? 0, generationGlobale)
        condition.unlock()

        var etat = resoudre(cle)

        condition.lock()
        if chef { enVol.remove(cle) }
        let aJour = (generations[cle] ?? 0, generationGlobale) == generation
        if aJour {
            switch etat {
            case .valeur(let v):
                connues[cle] = v
                absencesDeSuite[cle] = nil
            case .absent:
                let n = (absencesDeSuite[cle] ?? 0) + 1
                if connues[cle] != nil && n < 2 {
                    absencesDeSuite[cle] = n      // première absence après une valeur : on doute
                    etat = .echec
                } else {
                    connues[cle] = nil
                    absencesDeSuite[cle] = nil
                }
            case .echec: break
            }
            let duree: TimeInterval
            switch etat {
            case .valeur: duree = dureeValeur
            case .absent: duree = dureeAbsence
            case .echec: duree = dureeEchec
            }
            entrees[cle] = Entree(etat: etat, expire: horloge().addingTimeInterval(duree))
        }
        let v: String?
        if case .valeur(let x) = etat { v = x } else if aJour { v = servi(etat, cle) } else { v = nil }
        condition.broadcast()
        condition.unlock()
        return v
    }

    /// La file de résolution de cette clé : série, créée à la première demande, gardée ensuite.
    /// Sous verrou. Le nombre de files est celui des clés (finies : celles du cœur et des modules liés, cf
    /// `RegistreSecrets` ; aucune clé ne se fabrique à l'exécution).
    private func fileDeResolution(_ cle: SecretKey) -> DispatchQueue {
        condition.lock(); defer { condition.unlock() }
        if let f = files[cle] { return f }
        let f = DispatchQueue(label: "cache-secrets.resolution.\(cle.rawValue)", qos: .userInitiated)
        files[cle] = f
        return f
    }

    /// `valeur` pour un appelant ASYNCHRONE : la résolution (qui peut bloquer : une source jusqu'à son délai, Keychain) se
    /// fait sur la file de CETTE CLÉ, jamais sur le fil de l'appelant. Ne regarde pas le cache avant : l'appelant le
    /// fait par `enCache` (rapide, sans bloquer), ceci ne sert que quand il n'y a rien de frais.
    ///
    /// Jamais `DispatchQueue.global()` : une résolution BLOQUE son fil, et cette file est partagée par toute l'app
    /// (mesuré le 26/11 : quand des appels bloquants y tiennent tous les fils, un bloc posé dessus attend ; une file
    /// créée par `DispatchQueue(label:)` cible la racine surengagée, qui donne toujours un fil).
    ///
    /// BORNE du nombre de fils : UNE file série par clé, donc au plus un fil par clé EN COURS de résolution, soit au
    /// plus le nombre de clés du produit (`RegistreSecrets.produit`, une vingtaine au plus) quel que soit le nombre d'appelants. Les appelants suivants d'une même clé
    /// attendent dans la file (un bloc en attente ne coûte aucun fil), puis trouvent le cache rempli par le premier :
    /// la résolution reste unique (`enVol`), et chacun relit `valeur` à son tour, donc une invalidation arrivée entre
    /// temps est vue. Des clés différentes ont des files différentes : elles se résolvent en parallèle.
    public func valeurSansBloquer(_ cle: SecretKey) async -> String? {
        let file = fileDeResolution(cle)
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            file.async { c.resume(returning: self.valeur(cle)) }
        }
    }

    /// Résout à l'avance (au lancement), `parallelisme` lectures à la fois : sans ceci, une dizaine
    /// de clés manquent ensemble au premier tick et autant de lectures partent en même temps. Les
    /// appelants qui arrivent pendant ce temps attendent la résolution en vol (pas de doublon).
    ///
    /// Un fil À LUI par lot, jamais `DispatchQueue.global()` : un lot enchaîne des lectures qui BLOQUENT (jusqu'à
    /// 10 s chacune), et sur la file globale, partagée, il y affamait les autres blocs et n'y démarrait lui-même qu'à
    /// son tour. BORNE : au plus `parallelisme` fils (2 par défaut) par appel, chacun mourant avec son lot (les clés ne
    /// sont lues qu'une fois). L'app n'appelle qu'une fois, au lancement (`SecretStore.prechauffer`) ; rappelée,
    /// chaque lecture déjà en vol ou déjà en cache n'ajoute aucune résolution.
    public func prechauffer(_ cles: [SecretKey], parallelisme: Int = 2) {
        let n = max(1, parallelisme)
        for i in 0..<n {
            let lot = cles.enumerated().filter { $0.offset % n == i }.map(\.element)
            guard !lot.isEmpty else { continue }
            let fil = Thread { [self] in
                for k in lot { _ = valeur(k) }
            }
            fil.name = "cache-secrets.prechauffage.\(i)"
            fil.qualityOfService = .utility
            fil.start()
        }
    }

    /// Oublie une clé (Réglages viennent de l'écrire au Keychain).
    public func invalider(_ cle: SecretKey) {
        condition.lock()
        entrees[cle] = nil
        connues[cle] = nil
        absencesDeSuite[cle] = nil
        generations[cle, default: 0] += 1
        condition.broadcast()
        condition.unlock()
    }

    /// Oublie tout (une écriture dans une source : plusieurs clés peuvent pointer le même champ).
    public func invaliderTout() {
        condition.lock()
        entrees.removeAll()
        connues.removeAll()
        absencesDeSuite.removeAll()
        generationGlobale += 1
        condition.broadcast()
        condition.unlock()
    }

    /// Sous verrou. La source a changé depuis la dernière fois → tout se relit (valeurs de secours
    /// gardées). Le premier contrôle ne fait que noter la date.
    private func controlerSource() {
        guard let dateSource else { return }
        let maintenant = horloge()
        if let d = dernierControleSource, maintenant.timeIntervalSince(d) < intervalleSource { return }
        dernierControleSource = maintenant
        let date = dateSource()
        defer { sourceVue = .some(date) }
        guard let vue = sourceVue, vue != date else { return }
        entrees.removeAll()
        generationGlobale += 1
        condition.broadcast()
    }

    /// Sous verrou. Un échec sert la dernière valeur connue, s'il y en a une.
    private func servi(_ etat: ResolutionSecret, _ cle: SecretKey) -> String? {
        switch etat {
        case .valeur(let v): v
        case .absent: nil
        case .echec: connues[cle]
        }
    }
}
