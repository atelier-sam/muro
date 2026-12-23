import XCTest
@testable import AtelierDashboard

// Garde du temps écoulé et du passage d'une ligne de paroles, confiés à Core Animation en direct (23/11, chantier
// « Pas de mouvement continu », contre-ordre de la coordination) : chacun garde sa forme SwiftUI pour les captures
// (instant figé) et pour « Réduire les animations ». Lexicale, comme `GardeCpuMurTests` ; le comportement vit dans
// `ChiffresCATests`, `ParolesCATests` et `CouchesCATests`.
@MainActor
final class GardeTextesCATests: XCTestCase {

    private func source(_ relatif: String) throws -> String {
        let sources = try SourceNettoyee.sources()
        let fichier = try XCTUnwrap(sources.first { $0.relatif == relatif }, "\(relatif) a disparu")
        return SourceNettoyee.nettoyer(fichier.contenu)
    }

    func testLeTempsEcouleRouleParCoreAnimationEnDirect() throws {
        let musique = try source("Sources/AtelierDashboard/UI/Widgets/MusicBlock.swift")
        XCTAssertTrue(musique.contains("ChiffresRoulants(texte: now.elapsed"), "le temps écoulé doit rouler par `ChiffresRoulants` (Core Animation)")
        XCTAssertNil(musique.range(of: #"chiffreAnime\(\s*now\.elapsed"#, options: .regularExpression),
                     "le temps écoulé ne doit plus rouler par `numericText` : SwiftUI repasse tout le mur à chaque image de la roulade")
        XCTAssertNil(musique.range(of: "numericText"), "`numericText` brut n'a rien à faire ici (`chiffreAnime` ou Core Animation)")

        let chiffres = try source("Sources/AtelierDashboard/UI/ChiffresCA.swift")
        let corps = try XCTUnwrap(chiffres.range(of: "struct ChiffresRoulants").map { String(chiffres[$0.lowerBound...]) })
        XCTAssertTrue(corps.contains("instantFige != nil || reduit"), "captures et « Réduire » gardent la forme SwiftUI")
        XCTAssertTrue(corps.contains("ChiffresCA("), "en direct, la forme Core Animation")
        XCTAssertTrue(corps.contains("chiffreAnime("), "la forme SwiftUI garde la règle anti-fuite de glyphes (`chiffreAnime`)")
    }

    func testLePassageDUneLigneDeParolesEstJoueParCoreAnimationEnDirect() throws {
        let paroles = try source("Sources/AtelierDashboard/UI/Widgets/LyricsView.swift")
        let vue = try XCTUnwrap(paroles.range(of: "struct LyricsView").map { String(paroles[$0.lowerBound...]) })
        let corps = String(vue[..<(vue.range(of: "struct LyricsLignes")?.lowerBound ?? vue.endIndex)])
        XCTAssertTrue(corps.contains("instantFige != nil || reduit"), "captures et « Réduire » gardent la forme SwiftUI")
        XCTAssertTrue(corps.contains("LyricsLignes(") && corps.contains("ParolesCA("), "les deux formes de la pile")
        XCTAssertTrue(corps.contains("TimelineView(.explicit("), "un seul calendrier, aux débuts de ligne (jamais à cadence)")
        // La forme SwiftUI garde ses deux mouvements (ressort de défilement, fondu court de la ligne), la forme Core
        // Animation n'en pose AUCUN : tout passe par `Mouvement.jouerCA`.
        XCTAssertTrue(paroles.contains(".animationMouvement(.paroles"))
        XCTAssertTrue(paroles.contains(".animationMouvement(.fonduCourt"))
        let ca = try source("Sources/AtelierDashboard/UI/ParolesCA.swift")
        XCTAssertTrue(ca.contains("Mouvement.jouerCA(.paroles") && ca.contains("Mouvement.jouerCA(.fonduCourt"),
                      "la forme Core Animation joue les mêmes jetons que la forme SwiftUI")
        // (`.animation(forKey:)` LIT une animation de couche : seul l'opérateur SwiftUI `.animation(…)` est un mouvement.)
        XCTAssertNil(ca.range(of: #"withAnimation|\.animation\((?!forKey)"#, options: .regularExpression),
                     "aucun mouvement SwiftUI dans la forme Core Animation")
    }

    func testLesFormesCoreAnimationNePhotographientQueSurChangementDeContenu() throws {
        // Une image de texte se photographie une fois (`PhotoVue`), jamais pendant un mouvement : `photographier` n'est
        // appelé que depuis la fabrique d'une couche ou d'un glyphe, jamais depuis `transition` ni `poser` d'un chiffre
        // qui ne change pas.
        for relatif in ["Sources/AtelierDashboard/UI/ParolesCA.swift", "Sources/AtelierDashboard/UI/ChiffresCA.swift"] {
            let texte = try source(relatif)
            XCTAssertFalse(texte.contains("ImageRenderer"), "\(relatif) : `ImageRenderer` ne se pose que dans `PhotoVue`")
        }
        let paroles = try source("Sources/AtelierDashboard/UI/ParolesCA.swift")
        let transition = try XCTUnwrap(paroles.range(of: "private func transition(").map { String(paroles[$0.lowerBound...]) })
        // (Le nettoyeur retire les commentaires : la fin de `transition` se lit à la déclaration qui la suit, pas à un `MARK`.)
        let finTransition = try XCTUnwrap(transition.range(of: "private struct Valeurs")?.lowerBound, "la structure `Valeurs` a bougé : relire la garde")
        let corps = String(transition[..<finTransition])
        XCTAssertNil(corps.range(of: "photographier("), "`transition` ne photographie rien : une ligne qui entre dans la vue passe par `creerCalque`")
    }
}
