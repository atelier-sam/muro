import XCTest
@testable import AtelierDashboard

// La composition du mur par priorité (BRIEF 14/12, §3). Les six situations de la maquette (`maquette.html`) : mêmes entrées,
// mêmes poses que la règle JS (sortie de `composer` relevée le 14/12 avec node, recopiée ici telle quelle).
final class CompositionMurTests: XCTestCase {

    typealias Pose = CompositionMur.Pose

    static let musique = WidgetRef.natif(WidgetKind(id: "spotify"))
    static let rdv = WidgetRef.natif(WidgetKind(id: "rdv"))
    static let taches = WidgetRef.pluginPrincipal("taches-lourdes")
    static let caisse = WidgetRef.natif(WidgetKind(id: "sales"))
    static let services = WidgetRef.natif(WidgetKind(id: "services"))
    static let agents = WidgetRef.natif(WidgetKind(id: "agents"))

    /// Les cartes de la maquette, dans son ordre (L = large, T = tall, W = wide, M = medium, N = colonne, S = small).
    static let cartes: [CarteRangee] = [
        CarteRangee(ref: musique, formes: [.large, .tall, .medium], presence: .toujours, verrou: true),
        CarteRangee(ref: rdv, formes: [.tall, .medium, .colonne, .small], presence: .siADire),
        CarteRangee(ref: taches, formes: [.tall, .wide, .medium], presence: .siADire),
        CarteRangee(ref: caisse, formes: [.tall, .medium, .colonne, .small], presence: .toujours),
        CarteRangee(ref: services, formes: [.tall, .medium, .colonne, .small], presence: .siADire),
        CarteRangee(ref: agents, formes: [.medium, .colonne, .small], presence: .siADire),
    ]

    /// `A_DIRE` et `URGENT` de la maquette, par situation.
    static let situations: [String: (aDire: Set<WidgetRef>, urgentes: [WidgetRef])] = [
        "maintenant": ([musique, caisse, rdv, taches], []),
        "musique": ([musique, caisse], []),
        "rdv": ([musique, caisse, rdv], [rdv]),
        "service": ([musique, caisse, rdv, services], [services]),
        "agent": ([musique, caisse, rdv, taches, agents], [agents]),
        "calme": ([caisse], []),
    ]

    private func composer(_ situation: String, cartes: [CarteRangee] = cartes) -> CompositionMur.Resultat {
        let s = Self.situations[situation]!
        return CompositionMur.composer(cartes, aDire: s.aDire, urgentes: s.urgentes)
    }

    private func assertPoses(_ r: CompositionMur.Resultat, _ attendues: [Pose], attendent: [WidgetRef],
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.poses, attendues, file: file, line: line)
        XCTAssertEqual(r.attendent, attendent, file: file, line: line)
    }

    // MARK: Les six situations de la maquette

    func testMaintenant() {
        assertPoses(composer("maintenant"), [
            Pose(ref: Self.musique, forme: .large, colonne: 0, ligne: 0),
            Pose(ref: Self.rdv, forme: .small, colonne: 3, ligne: 0),
            Pose(ref: Self.caisse, forme: .small, colonne: 4, ligne: 0),
            Pose(ref: Self.taches, forme: .medium, colonne: 3, ligne: 1),
        ], attendent: [])
    }

    func testMusique() {
        assertPoses(composer("musique"), [
            Pose(ref: Self.musique, forme: .large, colonne: 0, ligne: 0),
            Pose(ref: Self.caisse, forme: .tall, colonne: 3, ligne: 0),
        ], attendent: [])
    }

    func testRdvDans30Minutes() {
        let r = composer("rdv")
        assertPoses(r, [
            // 15/12 : le RDV en alerte garde 2 × 2 (lisible), puis la caisse se montre : la musique passe à 2 × 2 pour elle.
            Pose(ref: Self.rdv, forme: .tall, colonne: 0, ligne: 0),
            Pose(ref: Self.musique, forme: .tall, colonne: 2, ligne: 0),
            Pose(ref: Self.caisse, forme: .colonne, colonne: 4, ligne: 0),
        ], attendent: [])
        XCTAssertEqual(r.urgentes, [Self.rdv])
    }

    func testServiceTombe() {
        assertPoses(composer("service"), [
            // 15/12 : les pannes gardent 2 × 2 pour être nommées, puis RDV et caisse se montrent à côté d'une musique en 2 × 2.
            Pose(ref: Self.services, forme: .tall, colonne: 0, ligne: 0),
            Pose(ref: Self.musique, forme: .tall, colonne: 2, ligne: 0),
            Pose(ref: Self.rdv, forme: .small, colonne: 4, ligne: 0),
            Pose(ref: Self.caisse, forme: .small, colonne: 4, ligne: 1),
        ], attendent: [])
    }

    func testAgentAttend() {
        assertPoses(composer("agent"), [
            // 15/12 : les tâches lourdes se montrent, la musique passe de 3 × 2 à 2 × 2 pour leur faire place.
            Pose(ref: Self.agents, forme: .medium, colonne: 0, ligne: 0),
            Pose(ref: Self.rdv, forme: .small, colonne: 2, ligne: 0),
            Pose(ref: Self.taches, forme: .medium, colonne: 0, ligne: 1),
            Pose(ref: Self.caisse, forme: .small, colonne: 2, ligne: 1),
            Pose(ref: Self.musique, forme: .tall, colonne: 3, ligne: 0),
        ], attendent: [])
    }

    func testSoirCalme() {
        assertPoses(composer("calme"), [
            Pose(ref: Self.musique, forme: .large, colonne: 0, ligne: 0),
            Pose(ref: Self.caisse, forme: .tall, colonne: 3, ligne: 0),
        ], attendent: [])
    }

    // MARK: Le verrou

    /// Une verrouillée rétrécit pour qu'une carte de plus SE MONTRE (retour du 15/12 : « que la musique prenne une taille
    /// beaucoup plus petite pour afficher d'autres widgets s'il y a des problèmes ou des choses en cours »), autant qu'il le
    /// faut et pas plus : elle reprend sa grande taille dès que les autres tiennent à côté.
    func testUneVerrouilleeCedeDeLaPlacePourMontrerLesAutres() {
        let verrouillee = CarteRangee(ref: Self.musique, formes: [.large, .tall, .medium], presence: .toujours, verrou: true)
        func avec(_ n: Int) -> CompositionMur.Resultat {
            let petites = (1...n).map { CarteRangee(ref: .pluginPrincipal("p\($0)"), formes: [.small], presence: .toujours) }
            return CompositionMur.composer([verrouillee] + petites, aDire: [])
        }
        XCTAssertEqual(avec(4).pose(Self.musique)?.forme, .large, "4 petites tiennent à côté de la grande : elle la garde")
        XCTAssertEqual(avec(5).pose(Self.musique)?.forme, .tall)
        XCTAssertEqual(avec(5).attendent, [])
        XCTAssertEqual(avec(7).pose(Self.musique)?.forme, .medium, "7 petites : la musique passe à 2 × 1 pour toutes les montrer")
        XCTAssertEqual(avec(7).attendent, [])
        // Témoin : 9 petites ne tiennent pas, même avec la musique au plus petit ; la dernière attend, la musique reste.
        XCTAssertEqual(avec(9).pose(Self.musique)?.forme, .medium)
        XCTAssertEqual(avec(9).attendent, [.pluginPrincipal("p9")])
    }

    /// Une alerte est toujours montrée, mais elle grandit dans ce qui reste à côté d'une verrouillée (retour du 14/12 : la
    /// musique ne doit pas trop rétrécir). Elle ne fait rétrécir la verrouillée que si elle ne tiendrait pas sinon.
    func testUneAlerteGrandAutourDUneVerrouillee() {
        let verrouillee = CarteRangee(ref: Self.musique, formes: [.large, .tall, .medium], presence: .toujours, verrou: true)
        let grandeAlerte = CarteRangee(ref: Self.services, formes: [.large, .tall], presence: .siADire)
        let r = CompositionMur.composer([verrouillee, grandeAlerte], aDire: [Self.services], urgentes: [Self.services])
        XCTAssertEqual(r.pose(Self.services), Pose(ref: Self.services, forme: .tall, colonne: 0, ligne: 0))
        XCTAssertEqual(r.pose(Self.musique), Pose(ref: Self.musique, forme: .large, colonne: 2, ligne: 0))

        // Une alerte qui n'existe qu'en 3 × 2 : elle passe quand même, et la verrouillée rétrécit pour lui faire place.
        let seulementGrande = CarteRangee(ref: Self.services, formes: [.large], presence: .siADire)
        let t = CompositionMur.composer([verrouillee, seulementGrande], aDire: [Self.services], urgentes: [Self.services])
        XCTAssertEqual(t.pose(Self.services)?.forme, .large)
        XCTAssertEqual(t.pose(Self.musique)?.forme, .tall)
    }

    /// Une alerte reste LISIBLE (2 × 2) avant que les autres se montrent (captures du 15/12 : six pannes tombaient en 1 × 1,
    /// « 6 en panne » sans aucun nom, pour laisser une caisse indisponible se montrer). La musique cède, elle, en bande.
    func testUneAlerteResteLisibleAvantDeMontrerLesAutres() {
        let musique = CarteRangee(ref: Self.musique, formes: [.large, .wide, .medium], presence: .toujours, verrou: true)
        let pannes = CarteRangee(ref: Self.services, formes: [.large, .tall, .medium, .colonne, .small], presence: .siADire)
        let caisse = CarteRangee(ref: Self.caisse, formes: [.large, .tall, .medium, .colonne, .small], presence: .toujours)
        let taches = CarteRangee(ref: Self.taches, formes: [.full, .large, .tall, .wide, .medium], presence: .siADire)
        let r = CompositionMur.composer([musique, caisse, pannes, taches], aDire: [Self.services, Self.taches],
                                        urgentes: [Self.services])
        XCTAssertEqual(r.pose(Self.services)?.forme, .tall)
        XCTAssertEqual(r.pose(Self.musique)?.forme, .wide, "la musique passe en bande pour que tout se montre")
        XCTAssertEqual(r.attendent, [])

        // Les Agents n'ont pas de 2 × 2 : leur taille lisible est la moyenne, jamais leur 3 × 2 (qui faisait attendre les tâches).
        let agents = CarteRangee(ref: Self.agents, formes: [.large, .medium, .colonne, .small], presence: .siADire)
        let a = CompositionMur.composer([musique, caisse, agents, taches], aDire: [Self.agents, Self.taches],
                                        urgentes: [Self.agents])
        XCTAssertEqual(a.pose(Self.agents)?.forme, .medium)
        XCTAssertEqual(a.attendent, [])

        // Deux alertes à la fois : la musique rétrécit, elle ne disparaît jamais.
        let rdv = CarteRangee(ref: Self.rdv, formes: [.large, .tall, .medium, .colonne, .small], presence: .siADire)
        let deux = CompositionMur.composer([musique, caisse, rdv, pannes, taches], aDire: [Self.rdv, Self.services, Self.taches],
                                           urgentes: [Self.services, Self.rdv])
        XCTAssertNotNil(deux.pose(Self.musique))
        XCTAssertEqual(deux.pose(Self.services)?.forme, .tall, "la plus forte des deux alertes reste nommée en 2 × 2")
    }

    // MARK: Présence et attente

    func testPresence() {
        let cartes = [
            CarteRangee(ref: Self.caisse, formes: [.small], presence: .toujours),
            CarteRangee(ref: Self.rdv, formes: [.small], presence: .siADire),
            CarteRangee(ref: Self.agents, formes: [.small], presence: .jamais),
        ]
        XCTAssertEqual(CompositionMur.composer(cartes, aDire: []).visibles, [Self.caisse])
        XCTAssertEqual(CompositionMur.composer(cartes, aDire: [Self.rdv, Self.agents]).visibles, [Self.caisse, Self.rdv])
        // Une alerte a à dire par définition ; `jamais` reste dehors, même en alerte.
        let r = CompositionMur.composer(cartes, aDire: [], urgentes: [Self.rdv, Self.agents])
        XCTAssertEqual(r.visibles, [Self.caisse, Self.rdv])
        XCTAssertEqual(r.urgentes, [Self.rdv])
        XCTAssertEqual(r.pose(Self.rdv)?.colonne, 0, "l'alerte passe en tête")
    }

    func testUneCarteQuiNeTientPasAttend() {
        let grandes = (1...3).map { CarteRangee(ref: .pluginPrincipal("g\($0)"), formes: [.large], presence: .toujours) }
        let r = CompositionMur.composer(grandes, aDire: [])
        XCTAssertEqual(r.poses.map(\.ref), [.pluginPrincipal("g1")])
        XCTAssertEqual(r.attendent, [.pluginPrincipal("g2"), .pluginPrincipal("g3")])
    }

    /// La colonne 1 × 2 comble la colonne seule qu'une grande carte laisse : aucun trou.
    func testAucunTrouQuandUneColonneSuffit() {
        let cartes = [
            CarteRangee(ref: Self.musique, formes: [.large], presence: .toujours, verrou: true),
            CarteRangee(ref: Self.caisse, formes: [.colonne, .small], presence: .toujours),
            CarteRangee(ref: Self.rdv, formes: [.colonne, .small], presence: .toujours),
        ]
        let r = CompositionMur.composer(cartes, aDire: [])
        XCTAssertEqual(r.poses.map(\.forme), [.large, .colonne, .colonne])
        XCTAssertEqual(casesCouvertes(r.poses), 10)
        // Témoin : sans la colonne, deux cases restent vides.
        let sans = cartes.map { c in var c = c; c.formes.removeAll { $0 == .colonne }; return c }
        XCTAssertEqual(casesCouvertes(CompositionMur.composer(sans, aDire: []).poses), 8)
    }

    // MARK: Invariants et équivalence de l'élagage

    /// L'élagage rend EXACTEMENT ce que rend la recherche complète de la maquette, sur des rangements tirés au hasard.
    func testElagageIdentiqueALaRechercheComplete() {
        var alea = AleaComposition(graine: 14_12)
        for _ in 0..<300 {
            let cartes = rangementAuHasard(&alea, n: Int.random(in: 1...5, using: &alea))
            let nbUrgentes = Int.random(in: 0...min(2, cartes.count), using: &alea)
            let complete = CompositionMur.Recherche(ordre: cartes, nbUrgentes: nbUrgentes, geometrie: .mur, elaguer: false).meilleure()
            let elaguee = CompositionMur.Recherche(ordre: cartes, nbUrgentes: nbUrgentes, geometrie: .mur).meilleure()
            XCTAssertEqual(elaguee, complete, "\(cartes.map { ($0.formes.map(\.rawValue), $0.verrou) })")
        }
    }

    func testInvariants() {
        var alea = AleaComposition(graine: 7)
        for _ in 0..<300 {
            let cartes = rangementAuHasard(&alea, n: Int.random(in: 1...8, using: &alea))
            let r = CompositionMur.composer(cartes, aDire: Set(cartes.map(\.ref)))
            var occupees = Set<Int>()
            for p in r.poses {
                XCTAssertTrue(Grille.tient(p.forme, colonne: p.colonne, ligne: p.ligne), "\(p)")
                XCTAssertTrue(cartes.first { $0.ref == p.ref }!.formes.contains(p.forme), "forme non permise : \(p)")
                for c in p.colonne..<(p.colonne + p.forme.cases.colonnes) {
                    for l in p.ligne..<(p.ligne + p.forme.cases.lignes) {
                        XCTAssertTrue(occupees.insert(l * 5 + c).inserted, "chevauchement : \(p)")
                    }
                }
            }
            XCTAssertEqual(Set(r.poses.map(\.ref)).union(r.attendent), Set(r.visibles))
            // Sans verrou, la première carte est toujours montrée (une seule carte tient toujours). Une verrouillée est montrée
            // avant les autres (critère 1 bis : la musique ne disparaît jamais) et peut faire attendre une carte plus haute
            // qui ne tiendrait pas avec elle.
            if let premiere = cartes.first, !cartes.contains(where: \.verrou) { XCTAssertNotNil(r.pose(premiere.ref)) }
            // Une verrouillée seule tient toujours : la première verrouillée est toujours montrée.
            if let verrouillee = cartes.first(where: \.verrou) { XCTAssertNotNil(r.pose(verrouillee.ref)) }
        }
    }

    /// Borne de performance (exigence du lot) : moins de 5 ms pour 8 cartes, même quand chacune accepte toutes les formes.
    func testPerformanceHuitCartes() {
        let typiques = Self.cartes + [
            CarteRangee(ref: .pluginPrincipal("a"), formes: [.tall, .medium, .small], presence: .toujours),
            CarteRangee(ref: .pluginPrincipal("b"), formes: [.wide, .medium, .colonne, .small], presence: .toujours),
        ]
        let toutes = (0..<8).map { CarteRangee(ref: .pluginPrincipal("t\($0)"), formes: CompositionMur.ordreDesFormes,
                                                presence: .toujours, verrou: $0 == 2) }
        for (nom, cartes) in [("typiques", typiques), ("toutes les formes", toutes)] {
            let aDire = Set(cartes.map(\.ref))
            _ = CompositionMur.composer(cartes, aDire: aDire)   // chauffe
            let debut = Date()
            let tours = 20
            for i in 0..<tours { _ = CompositionMur.composer(cartes, aDire: aDire, urgentes: i % 2 == 0 ? [cartes[5].ref] : []) }
            let ms = Date().timeIntervalSince(debut) * 1000 / Double(tours)
            XCTAssertLessThan(ms, 5, "\(nom) : \(ms) ms par composition")
        }
    }

    // MARK: Outils

    private func casesCouvertes(_ poses: [Pose]) -> Int { poses.reduce(0) { $0 + $1.forme.aire } }

    private func rangementAuHasard(_ alea: inout AleaComposition, n: Int) -> [CarteRangee] {
        (0..<n).map { i in
            var formes = CompositionMur.ordreDesFormes.filter { _ in Int.random(in: 0..<3, using: &alea) == 0 }
            if formes.isEmpty { formes = [CompositionMur.ordreDesFormes.randomElement(using: &alea)!] }
            return CarteRangee(ref: .pluginPrincipal("c\(i)"), formes: formes, presence: .toujours,
                               verrou: Int.random(in: 0..<4, using: &alea) == 0)
        }
    }
}

/// Un générateur déterministe (les tirages se rejouent à l'identique).
struct AleaComposition: RandomNumberGenerator {
    private var etat: UInt64
    init(graine: UInt64) { etat = graine &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        etat &+= 0x9E37_79B9_7F4A_7C15
        var z = etat
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
