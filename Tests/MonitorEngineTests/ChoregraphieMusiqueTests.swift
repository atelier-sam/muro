import Foundation
import Testing
@testable import MonitorEngine

// La chorégraphie de la musique (tâche #73) : le catalogue, la lecture tolérante (vecteurs d'or partagés avec le SDK Rust,
// `plugin-sdk/vecteurs/choregraphies.json`), la résolution plugin > gabarit > thème > défaut, et les trois documents qui
// la portent (un fichier d'avant, sans la clé, se lit exactement comme avant).
@Suite("Chorégraphie de la musique")
struct ChoregraphieMusiqueTests {

    // MARK: Le catalogue

    @Test("la table des effets permis est celle du brief, et le défaut n'y prend que des effets permis")
    func table() {
        #expect(MomentMusique.apparition.effetsPermis == [.fondu, .montee, .balayage, .aucun])
        #expect(MomentMusique.lecture.effetsPermis == [.eveil, .releve, .aucun])
        #expect(MomentMusique.pause.effetsPermis == [.assoupissement, .figer, .effacer])
        #expect(MomentMusique.arret.effetsPermis == [.descente, .fondu, .aucun])
        #expect(MomentMusique.changement.effetsPermis == [.balayage, .fondu, .aucun])
        let d = ChoregraphieMusique.defaut
        // La lecture par défaut est la relève, sans l'anneau (retour du 02/12) ; l'éveil reste au catalogue (ci-dessus).
        #expect(d == ChoregraphieMusique(apparition: .balayage, lecture: .releve, pause: .assoupissement, arret: .descente,
                                         changement: .balayage))
        for m in MomentMusique.allCases { #expect(m.permet(d[m]), "défaut non permis à \(m)") }
        // Chaque effet du catalogue sert à au moins un moment : aucun effet mort.
        for e in EffetDecor.allCases { #expect(MomentMusique.allCases.contains { $0.permet(e) }, "\(e) ne sert à rien") }
    }

    // MARK: Les vecteurs d'or

    @Test("les vecteurs de chorégraphies : mêmes effets, mêmes raisons que le SDK Rust")
    func vecteurs() throws {
        let cas = try VecteursPlugin.cas("choregraphies.json")
        #expect(cas.count >= 12, "le fichier de vecteurs a fondu : \(cas.count) cas")
        for c in cas {
            let nom = try #require(c["nom"] as? String)
            let source = try #require((c["source"] as? String).flatMap(SourceChoregraphie.init(rawValue:)), "« \(nom) » : source")
            let attendu = try #require(c["attendu"] as? [String: Any])
            let ecrit = try JSONSerialization.data(withJSONObject: c["entree"] ?? NSNull(), options: .fragmentsAllowed)
            let brut: Any? = (c["absente"] as? Bool) == true ? nil : try JSONLu.parser(ecrit, tailleMax: ecrit.count)
            let lue = ChoregraphieDeclaree.lire(brut, source: source)
            let effets = Dictionary(uniqueKeysWithValues: lue.effets.map { ($0.key.rawValue, $0.value.rawValue) })
            #expect(effets == (attendu["effets"] as? [String: String]), "« \(nom) » : effets \(effets)")
            let raisons = try #require(attendu["raisons"] as? [String])
            #expect(lue.raisons.count == raisons.count, "« \(nom) » : \(lue.raisons)")
            for (a, b) in zip(lue.raisons, raisons) {
                #expect(a.unicodeScalars.elementsEqual(b.unicodeScalars), "« \(nom) » : « \(a) »")
            }
        }
    }

    // MARK: La résolution

    @Test("résolution moment par moment : plugin, puis gabarit, puis thème, puis défaut")
    func resolution() {
        let theme = ChoregraphieDeclaree(effets: [.apparition: .montee, .pause: .figer, .arret: .fondu])
        let gabarit = ChoregraphieDeclaree(effets: [.pause: .effacer, .changement: .fondu])
        let plugin = ChoregraphieDeclaree(effets: [.pause: .assoupissement, .lecture: .releve])
        let r = ChoregraphieMusique.resoudre(plugin: plugin, gabarit: gabarit, theme: theme)
        #expect(r == ChoregraphieMusique(apparition: .montee, lecture: .releve, pause: .assoupissement, arret: .fondu,
                                         changement: .fondu))
        #expect(ChoregraphieMusique.resoudre() == .defaut)
        #expect(ChoregraphieMusique.resoudre(gabarit: gabarit, theme: theme).pause == .effacer, "le gabarit passe devant le thème")
        #expect(ChoregraphieMusique.resoudre(theme: theme).pause == .figer)
    }

    @Test("un plugin ne peut pas imposer l'arrêt ni l'apparition, même par la résolution")
    func pluginBorne() {
        let plugin = ChoregraphieDeclaree.lire(["arret": "aucun", "apparition": "aucun", "lecture": "aucun"] as ObjetJSON, source: .plugin)
        let r = ChoregraphieMusique.resoudre(plugin: plugin)
        #expect(r.arret == .descente && r.apparition == .balayage && r.lecture == .aucun)
        #expect(plugin.raisons.count == 2)
    }

    // MARK: Codable tolérant

    @Test("Codable : aller-retour exact, et un document abîmé retombe sur le défaut moment par moment")
    func codable() throws {
        let c = ChoregraphieMusique(apparition: .aucun, lecture: .releve, pause: .figer, arret: .fondu, changement: .fondu)
        let data = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(ChoregraphieMusique.self, from: data) == c)
        let abime = Data(#"{"lecture":"figer","pause":"effacer","arret":42,"inconnu":"x"}"#.utf8)
        let lu = try JSONDecoder().decode(ChoregraphieMusique.self, from: abime)
        #expect(lu == ChoregraphieMusique(apparition: .balayage, lecture: .releve, pause: .effacer, arret: .descente,
                                          changement: .balayage))
    }

    // MARK: Les documents

    @Test("thème : sans la clé, rien n'est déclaré ; avec, les effets retenus et les raisons, jamais un refus")
    func theme() throws {
        let atelier = try ThemeJetons.lire(Data(contentsOf: VecteursPlugin.dossier
            .deletingLastPathComponent().appendingPathComponent("exemples/themes/atelier.theme.json")))
        #expect(atelier.choregraphie == .vide)
        #expect(ThemeJetons.atelier.choregraphie == .vide)
    }

    @Test("gabarit : la clé est permise à la racine, un effet hors catalogue ne refuse rien")
    func gabarit() throws {
        let g = try GabaritMusique.lire(Data(#"""
        {"schema":1,"nom":"G","tuile":[{"bloc":"titre","place":[0,0,12,2]}],"choregraphie":{"pause":"figer","lecture":"envol"}}
        """#.utf8))
        #expect(g.choregraphie.effets == [.pause: .figer])
        #expect(g.choregraphie.raisons == ["L'effet « envol » n'existe pas : « lecture » garde le sien."])
        let sans = try GabaritMusique.lire(Data(#"{"schema":1,"nom":"G","tuile":[{"bloc":"titre","place":[0,0,12,2]}]}"#.utf8))
        #expect(sans.choregraphie == .vide)
    }

    @Test("manifeste : schéma 2 lit la chorégraphie de son widget (lecture et pause), schéma 1 l'ignore")
    func manifeste() throws {
        func manifeste(schema: Int, choregraphie: Any?) throws -> ManifestePlugin {
            var o: [String: Any] = [
                "schema": schema, "id": "radio", "nom": "Radio", "version": "1.0.0", "composant": "stat",
                "formes": ["small"], "transport": ["type": "http", "url": "https://radio.exemple.fr/etat"],
            ]
            if let choregraphie { o["choregraphie"] = choregraphie }
            return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
        }
        let m = try manifeste(schema: 2, choregraphie: ["lecture": "releve", "pause": "figer", "arret": "fondu"])
        #expect(m.choregraphie.effets == [.lecture: .releve, .pause: .figer])
        #expect(m.choregraphie.raisons == ["Un plugin ne choisit que la lecture et la pause de son widget : « arret » garde le sien."])
        #expect(try manifeste(schema: 2, choregraphie: nil).choregraphie == .vide)
        #expect(try manifeste(schema: 2, choregraphie: "n'importe quoi").choregraphie.effets.isEmpty, "jamais un refus")
        #expect(try manifeste(schema: 1, choregraphie: ["lecture": "releve"]).choregraphie == .vide)
    }
}
