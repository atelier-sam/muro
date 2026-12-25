import Foundation
import MonitorEngine

// Chercher une ville sans rien envoyer : la liste de GeoNames est dans l'app (`Resources/villes.bin`, faite par
// `Scripts/villes.py`, qui en décrit le format). Une dizaine de Mo une fois ouverte : elle est relâchée peu après la recherche,
// le mur tourne des semaines et on choisit sa ville une fois.

/// La liste ouverte, prête à être fouillée.
struct ListeVilles: Sendable {
    private struct Entete: Decodable {
        let version: Int
        let villes: Int
        let fuseaux: [String]
        let pays: [String]
        let regions_fr: [String]
        let regions_en: [String]
        let plis: [String: String]
        let colonnes: [Colonne]
        struct Colonne: Decodable {
            let nom: String, longueur: Int
            init(from d: Decoder) throws {
                var c = try d.unkeyedContainer()
                nom = try c.decode(String.self); longueur = try c.decode(Int.self)
            }
        }
    }

    /// Un nom et la ville qu'il désigne : le nom d'usage, puis le français et l'anglais quand ils diffèrent.
    private struct Noms: Sendable {
        /// Les noms tels qu'ils s'écrivent, bout à bout, et où chacun commence (plus la fin).
        var ecrits: [UInt8] = []
        var debuts: [Int32] = [0]
        /// Les mêmes, pliés pour la recherche (`plier`), une espace avant et un saut de ligne après chacun.
        var plies: [UInt8] = []
        var debutsPlies: [Int32] = []
        var villes: [Int32] = []

        func ecrit(_ i: Int) -> String { String(decoding: ecrits[Int(debuts[i])..<Int(debuts[i + 1])], as: UTF8.self) }
    }

    let nombre: Int
    private let noms: Noms
    /// Le rang d'un nom français ou anglais, par ville.
    private let francais: [Int32: Int32]
    private let anglais: [Int32: Int32]
    private let plis: [UInt32: [UInt8]]
    private let entete: Entete
    private let regions: [UInt16], zones: [UInt16], latitudes: [Int16], longitudes: [Int16], populations: [UInt8]

    /// nil : le fichier manque, est abîmé ou vient d'une autre version de l'app.
    init?(compresse: Data) {
        guard let brut = try? (compresse as NSData).decompressed(using: .lzma) as Data,
              let finEntete = brut.firstIndex(of: UInt8(ascii: "\n")),
              let entete = try? JSONDecoder().decode(Entete.self, from: brut[..<finEntete]), entete.version == 1 else { return nil }
        var colonnes: [String: Data] = [:]
        var debut = finEntete + 1
        for c in entete.colonnes {
            guard debut + c.longueur <= brut.endIndex else { return nil }
            colonnes[c.nom] = brut[debut..<debut + c.longueur]
            debut += c.longueur
        }
        let n = entete.villes
        // Les octets faibles, puis les octets forts.
        func mots(_ nom: String) -> [UInt16]? {
            guard let c = colonnes[nom].map([UInt8].init), c.count == 2 * n else { return nil }
            return (0..<n).map { UInt16(c[$0]) | UInt16(c[$0 + n]) << 8 }
        }
        func rangs(_ nom: String) -> [Int32]? {
            colonnes[nom].map { d in
                let o = [UInt8](d)
                return stride(from: 0, to: o.count - 3, by: 4).map {
                    Int32(o[$0]) | Int32(o[$0 + 1]) << 8 | Int32(o[$0 + 2]) << 16 | Int32(o[$0 + 3]) << 24
                }
            }
        }
        guard let regions = mots("regions"), let zones = mots("zones"), let lat = mots("lat"), let lon = mots("lon"),
              let populations = colonnes["pop"], populations.count == n, let usage = colonnes["noms"],
              let rangsFR = rangs("rangs_fr"), let nomsFR = colonnes["noms_fr"],
              let rangsEN = rangs("rangs_en"), let nomsEN = colonnes["noms_en"] else { return nil }

        nombre = n
        self.entete = entete
        self.regions = regions; self.zones = zones; self.populations = [UInt8](populations)
        latitudes = lat.map { Int16(bitPattern: $0) }
        longitudes = lon.map { Int16(bitPattern: $0) }
        plis = Dictionary(entete.plis.compactMap { cle, v in cle.unicodeScalars.first.map { ($0.value, [UInt8](v.utf8)) } },
                          uniquingKeysWith: { a, _ in a })
        var noms = Noms()
        Self.ajouter([UInt8](usage), villes: (0..<Int32(n)).map { $0 }, a: &noms, plis: plis)
        let premierFR = Int32(noms.villes.count)
        Self.ajouter([UInt8](nomsFR), villes: rangsFR, a: &noms, plis: plis)
        let premierEN = Int32(noms.villes.count)
        Self.ajouter([UInt8](nomsEN), villes: rangsEN, a: &noms, plis: plis)
        guard noms.villes.count == noms.debutsPlies.count, noms.villes.count == n + rangsFR.count + rangsEN.count else { return nil }
        self.noms = noms
        francais = Dictionary(rangsFR.enumerated().map { ($1, premierFR + Int32($0)) }, uniquingKeysWith: { a, _ in a })
        anglais = Dictionary(rangsEN.enumerated().map { ($1, premierEN + Int32($0)) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Plier

    /// Ajoute les noms d'une colonne (un par ligne), tels quels et pliés : minuscules sans accent, tout autre signe devient UNE
    /// espace. Écrit à la main, octet par octet : `String.folding` met une demi-seconde sur toute la liste.
    private static func ajouter(_ colonne: [UInt8], villes: [Int32], a noms: inout Noms, plis: [UInt32: [UInt8]]) {
        guard !villes.isEmpty else { return }
        noms.ecrits.reserveCapacity(noms.ecrits.count + colonne.count)
        noms.plies.reserveCapacity(noms.plies.count + colonne.count + 2 * villes.count)
        noms.villes += villes
        func commencer() { noms.debutsPlies.append(Int32(noms.plies.count)); noms.plies.append(espace) }
        func finir() {
            if noms.plies.last == espace { noms.plies.removeLast() }
            noms.plies.append(saut)
            noms.debuts.append(Int32(noms.ecrits.count))
        }
        commencer()
        colonne.withUnsafeBufferPointer { o in
            var i = 0
            while i < o.count {
                if o[i] == saut { finir(); commencer(); i += 1; continue }
                let longueur = o[i] < 0x80 ? 1 : o[i] < 0xE0 ? 2 : o[i] < 0xF0 ? 3 : 4
                plier(o, i, longueur, plis, dans: &noms.plies)
                for k in i..<min(i + longueur, o.count) { noms.ecrits.append(o[k]) }
                i += longueur
            }
        }
        finir()
    }

    private static let espace = UInt8(ascii: " "), saut = UInt8(ascii: "\n")

    @inline(__always)
    private static func plier(_ o: UnsafeBufferPointer<UInt8>, _ i: Int, _ longueur: Int, _ plis: [UInt32: [UInt8]],
                              dans sortie: inout [UInt8]) {
        func poser(_ c: UInt8) { if c != espace || sortie.last != espace { sortie.append(c) } }
        if longueur == 1 {
            switch o[i] {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): sortie.append(o[i])
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): sortie.append(o[i] + 32)
            default: poser(espace)
            }
            return
        }
        guard i + longueur <= o.count else { return }
        var v = UInt32(o[i]) & (longueur == 2 ? 0x1F : longueur == 3 ? 0x0F : 0x07)
        for k in 1..<longueur { v = v << 6 | UInt32(o[i + k]) & 0x3F }
        if let pli = plis[v] { pli.forEach(poser) } else { for k in 0..<longueur { sortie.append(o[i + k]) } }
    }

    /// La saisie, pliée comme les noms. Une lettre qu'aucun nom ne porte passe par le système.
    func plier(_ saisie: String) -> [UInt8] {
        var sortie: [UInt8] = []
        let compose = saisie.precomposedStringWithCanonicalMapping
        for s in compose.unicodeScalars {
            let connue = s.isASCII || plis[s.value] != nil
            let texte = connue ? String(s) : String(s).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            let octets = [UInt8](texte.utf8)
            octets.withUnsafeBufferPointer { o in
                var i = 0
                while i < o.count {
                    let longueur = o[i] < 0x80 ? 1 : o[i] < 0xE0 ? 2 : o[i] < 0xF0 ? 3 : 4
                    Self.plier(o, i, longueur, plis, dans: &sortie)
                    i += longueur
                }
            }
        }
        if sortie.first == Self.espace { sortie.removeFirst() }
        if sortie.last == Self.espace { sortie.removeLast() }
        return sortie
    }

    // MARK: Chercher

    /// Le nom entier d'abord, puis un début de mot, puis le milieu d'un mot ; à égalité, la plus peuplée.
    private struct Trouvaille { let ville: Int32; let rang: Int; let population: UInt8 }

    func chercher(_ saisie: String, nombre limite: Int, langue: Langue = Traduction.langue) -> [GeocodageMeteo.LieuTrouve] {
        let cherche = plier(saisie)
        guard cherche.count >= 2 else { return [] }
        var meilleures: [Trouvaille] = []
        func retenir(_ t: Trouvaille) {
            if let deja = meilleures.firstIndex(where: { $0.ville == t.ville }) {
                guard t.rang < meilleures[deja].rang else { return }
                meilleures.remove(at: deja)
            }
            let place = meilleures.firstIndex { (t.rang, $0.population, t.ville) < ($0.rang, t.population, $0.ville) } ?? meilleures.count
            guard place < limite else { return }
            meilleures.insert(t, at: place)
            if meilleures.count > limite { meilleures.removeLast() }
        }
        noms.plies.withUnsafeBufferPointer { o in
            cherche.withUnsafeBufferPointer { q in
                let base = o.baseAddress!, fin = base + o.count
                var ici = base
                while ici < fin, let p = memmem(ici, fin - ici, q.baseAddress!, q.count) {
                    let trouve = UnsafePointer(p.assumingMemoryBound(to: UInt8.self))
                    let position = trouve - base
                    let i = nomQuiContient(position)
                    let debutDeMot = o[position - 1] == Self.espace
                    let entier = debutDeMot && position - 1 == Int(noms.debutsPlies[i]) && o[position + q.count] == Self.saut
                    let v = noms.villes[i]
                    retenir(Trouvaille(ville: v, rang: entier ? 0 : debutDeMot ? 1 : 2, population: populations[Int(v)]))
                    // Un début de mot ne peut plus s'améliorer dans ce nom ; le milieu d'un mot, si (« Neustadt an der Aisch »).
                    ici = debutDeMot && i + 1 < noms.debutsPlies.count ? base + Int(noms.debutsPlies[i + 1]) : trouve + 1
                }
            }
        }
        return meilleures.map { lieu(Int($0.ville), langue) }
    }

    /// Le nom plié auquel appartient l'octet `position` (recherche par moitiés).
    private func nomQuiContient(_ position: Int) -> Int {
        var bas = 0, haut = noms.debutsPlies.count
        while haut - bas > 1 {
            let milieu = (bas + haut) / 2
            if Int(noms.debutsPlies[milieu]) <= position { bas = milieu } else { haut = milieu }
        }
        return bas
    }

    private func lieu(_ v: Int, _ langue: Langue) -> GeocodageMeteo.LieuTrouve {
        let rang = (langue == .francais ? francais : anglais)[Int32(v)].map(Int.init) ?? v
        let r = Int(regions[v])
        let region = (langue == .francais ? entete.regions_fr : entete.regions_en)[r]
        let pays = langue.locale().localizedString(forRegionCode: entete.pays[r]) ?? entete.pays[r]
        return .init(id: String(v),
                     lieu: LieuMeteo(nom: noms.ecrit(rang), latitude: Double(latitudes[v]) / 100, longitude: Double(longitudes[v]) / 100,
                                     fuseau: entete.fuseaux[Int(zones[v])]),
                     precision: [region, pays].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// Ouvre la liste à la première recherche, et la relâche après.
actor VillesEmbarquees {
    static let partage = VillesEmbarquees()
    static let relache: Duration = .seconds(120)

    private var liste: ListeVilles?
    private var oubli: Task<Void, Never>?

    static func ressource() -> URL? { Fonts.bundleRessources()?.url(forResource: "villes", withExtension: "bin") }

    func chercher(_ texte: String, nombre: Int) -> [GeocodageMeteo.LieuTrouve]? {
        if liste == nil { liste = Self.ressource().flatMap { try? Data(contentsOf: $0) }.flatMap(ListeVilles.init(compresse:)) }
        oubli?.cancel()
        oubli = Task { [weak self] in
            try? await Task.sleep(for: Self.relache)
            if !Task.isCancelled { await self?.oublier() }
        }
        return liste?.chercher(texte, nombre: nombre)
    }

    private func oublier() { liste = nil }
}

extension GeocodageMeteo {
    /// La liste embarquée : huit réponses, dès la frappe, sans rien envoyer.
    public static let villesEmbarquees = GeocodageMeteo(
        nombre: 8, attente: .milliseconds(60), aide: L("Le nom d'une ville. La liste est dans l'app : rien ne part."),
        phraseAucun: L("Pas de ville à ce nom. Essaie la plus proche, ou Ma position.")) { texte in
            guard let lieux = await VillesEmbarquees.partage.chercher(texte, nombre: 8) else {
                return .echec(L("La liste des villes n'a pas pu être lue."))
            }
            return lieux.isEmpty ? .aucun : .lieux(lieux)
        }
}
