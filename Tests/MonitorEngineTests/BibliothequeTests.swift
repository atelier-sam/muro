import Foundation
import Testing
@testable import MonitorEngine

// Les retraits appliqués aux plugins de ce Mac, et la recherche. (L'index et les liens : `CatalogueTests`, par les vecteurs.)

@Suite("Bibliothèque : une version retirée s'arrête et ne repart jamais seule")
struct RetraitsInstallesTests {
    private func index(_ retraits: [[String: Any]], genere: Int = 100) throws -> IndexCatalogue {
        try IndexCatalogue.depuis(json: try OutilsCatalogue.index([], genere: genere, retraits: retraits))
    }

    private func arret(_ version: String = "1.0.0", vu: Int = 100) -> ArretPlugin {
        ArretPlugin(version: version, raison: TextesPublies(fr: "Lisait un autre site.", en: "Read another site."), le: 1, vu: vu)
    }

    @Test("seule la version visée s'arrête ; la même note n'est pas réécrite à chaque lecture")
    func calcul() throws {
        let i = try index([OutilsCatalogue.retrait(versions: ["1.0.0"])])
        #expect(ChangementsRetraits.calculer(index: i, installes: ["flux": "1.0.0", "autre": "1.0.0"], notes: [:]).arrets == ["flux": arret()])
        #expect(ChangementsRetraits.calculer(index: i, installes: ["flux": "1.0.1"], notes: [:]).estVide)
        #expect(ChangementsRetraits.calculer(index: i, installes: ["flux": "1.0.0"], notes: ["flux": arret()]).estVide)
        #expect(ChangementsRetraits.calculer(index: i, installes: [:], notes: [:]).estVide, "un plugin que la bibliothèque n'a pas posé")
    }

    @Test("un retrait n'est levé que par un index plus récent que celui qui l'a dit")
    func levee() throws {
        let notes = ["flux": arret()], ici = ["flux": "1.0.0"]
        #expect(ChangementsRetraits.calculer(index: try index([], genere: 100), installes: ici, notes: notes).estVide)
        #expect(ChangementsRetraits.calculer(index: try index([], genere: 101), installes: ici, notes: notes).leves == ["flux"])
    }

    @Test("une note restée pour un plugin que la personne a posé elle-même se lève, sans attendre un index plus récent")
    func sansMarque() throws {
        let i = try index([OutilsCatalogue.retrait()])
        let c = ChangementsRetraits.calculer(index: i, installes: [:], sansMarque: ["flux", "mien"], notes: ["flux": arret(), "absent": arret()])
        #expect(c == ChangementsRetraits(leves: ["flux"]))
    }

    @Test("arrêté : plus lançable ni approuvable, raison dite, dossier intact ; levé : éteint, jamais relancé seul")
    func registre() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
        let a = arret()
        try p.registre.appliquer(ChangementsRetraits(arrets: [p.id: a]))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.retire(a))))
        #expect(p.registre.etat(de: p.decouvert).etat == .retire(a))
        #expect(a.phrase.contains(a.raison.enService))
        #expect(throws: ErreurApprobation.versionRetiree(a)) { try p.approuver() }
        // Ni l'interrupteur ni l'oubli n'y changent rien, et un autre registre (l'app relancée) relit la note.
        try p.registre.regler(id: p.id, actif: true)
        try p.registre.oublier(id: p.id)
        let relu = ApprobationsPlugins(url: p.banc.racine.appendingPathComponent("registre/approbations.json"),
                                       racineInstantanes: p.racineInstantanes)
        #expect(relu.arrets() == [p.id: a])
        #expect(relu.autoriser(p.decouvert, home: "/").isFailure(.etat(.retire(a))))
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("run.sh").path))

        try p.registre.appliquer(ChangementsRetraits(leves: [p.id]))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.nonApprouve)))
        try p.approuver()
        try p.registre.appliquer(ChangementsRetraits(arrets: [p.id: a]))
        try p.registre.appliquer(ChangementsRetraits(leves: [p.id]))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.desactive)), "levé, il attend la personne")
    }

    @Test("une autre version que celle retirée suit la règle ordinaire ; un refus reste un refus")
    func autreVersion() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.registre.appliquer(ChangementsRetraits(arrets: [p.id: arret("0.9.0")]))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.nonApprouve)))
        let e = EmpreintePlugin(manifeste: "m")
        let refus = EnregistrementPlugin(decision: .refuse, empreinte: e, leEpoch: 1, actif: false)
        #expect(EvaluationApprobation.evaluer(refus, courante: e, version: "1.0.0", arret: arret()) == .refuse)
    }

    @Test("lever une note n'éteint que la version qu'elle visait, pas celle que la personne a approuvée depuis")
    func leveeApresUnAutreAccord() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        for (version, etat) in [("1.1.0", EtatApprobation.approuve), ("1.0.0", .desactive), (nil, .desactive)] as [(String?, EtatApprobation)] {
            let courante = try #require(p.registre.etat(de: p.decouvert).empreinte)
            try p.registre.approuver(id: p.id, empreinte: courante, leEpoch: 1, version: version)
            // La note vise la 1.0.0, comme celle qu'un plugin supprimé depuis a laissée.
            try p.registre.appliquer(ChangementsRetraits(arrets: [p.id: arret()]))
            try p.registre.appliquer(ChangementsRetraits(leves: [p.id]))
            #expect(p.registre.arrets().isEmpty)
            #expect(p.registre.etat(de: p.decouvert).etat == etat, "\(version ?? "version non notée")")
            try p.registre.oublier(id: p.id)
        }
    }

    @Test("une publication notée dans un autre format ne rend pas le registre illisible : elle vaut « non notée »")
    func publicationDUnAutreFormat() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        let m = try #require(p.decouvert.manifeste), courante = try #require(p.registre.etat(de: p.decouvert).empreinte)
        try p.registre.approuver(id: p.id, empreinte: courante, leEpoch: 1, version: "1.0.0", capacites: CapacitesPlugin(manifeste: m),
                                 publication: PublicationApprouvee(auteur: "alice", source: "https://a.invalid", manifeste: m))
        let url = p.banc.racine.appendingPathComponent("registre/approbations.json")
        func relire() -> EnregistrementPlugin? { ApprobationsPlugins(url: url, racineInstantanes: p.racineInstantanes).enregistrement(p.id) }
        #expect(relire()?.publication?.auteur == "alice")
        let texte = try String(contentsOf: url, encoding: .utf8)
        #expect(texte.contains(#""saisies""#))
        try Data(texte.replacingOccurrences(of: #""saisies""#, with: #""reglagesTexte""#).utf8).write(to: url)
        let relu = try #require(relire(), "l'accord tient")
        #expect(relu.decision == .approuve && relu.publication == nil)
    }

    private func modulePose() throws -> (PluginInstalle, String) {
        let p = try PluginInstalle(id: "autre-nom", transport: ["type": "wasm", "module": "plugin.wasm", "hotes": ["a.invalid"]], schema: 2)
        let octets = Data("\0asm-module-dangereux".utf8)
        try octets.write(to: p.dossier.appendingPathComponent("plugin.wasm"))
        return (p, EmpreintesPlugin.sha256(octets))
    }

    @Test("un module retiré s'arrête sous un autre nom, tient sans l'index, et libéré reste éteint")
    func moduleRetire() throws {
        let (p, sha) = try modulePose(); defer { p.nettoyer() }
        try p.approuver()
        try p.registre.autoriserModule(p.decouvert).get().nettoyer()
        let autre = String(repeating: "a", count: 64)
        func lire(_ retraits: [[String: Any]], _ genere: Int, _ r: ApprobationsPlugins) throws -> ChangementsRetraits {
            ChangementsRetraits.calculer(index: try index(retraits, genere: genere), installes: [:], notes: r.arrets(), modules: r.modulesRetires())
        }
        let deux = [OutilsCatalogue.retrait(versions: ["9.0.0"], modules: [autre, sha]), OutilsCatalogue.retrait("zeta", modules: [autre])]
        let c = try lire(deux, 100, p.registre)
        #expect(c.arrets.isEmpty && c.modules != nil)
        try p.registre.appliquer(c)
        #expect(try lire(deux, 101, p.registre).estVide, "rien à réécrire à chaque lecture")
        #expect(try lire([], 99, p.registre).estVide, "un index plus ancien ne libère rien")

        let relu = ApprobationsPlugins(url: p.banc.racine.appendingPathComponent("registre/approbations.json"), racineInstantanes: p.racineInstantanes)
        guard case .failure(.etat(.retire(let a))) = relu.autoriserModule(p.decouvert) else { Issue.record("il tourne encore"); return }
        #expect(a.parModule == true && a.phrase.contains(a.raison.enService) && !a.phrase.contains("1.0.0"))
        #expect(p.instantanesPresents.isEmpty)
        let courante = try #require(relu.etat(de: p.decouvert).empreinte)
        #expect(throws: ErreurApprobation.versionRetiree(a)) {
            try relu.approuver(id: p.id, empreinte: courante, leEpoch: 1, version: "1.0.0", capacites: CapacitesPlugin(manifeste: p.decouvert.manifeste!))
        }
        try relu.oublier(id: p.id)
        #expect(relu.etat(de: p.decouvert).etat == .retire(a), "l'oubli n'y change rien")

        // Levée partielle : un autre retrait cite encore `autre`, plus personne ne cite `sha`.
        try p.registre.appliquer(try lire([OutilsCatalogue.retrait("zeta", modules: [autre])], 200, p.registre))
        #expect(p.registre.modulesRetires()?.par.keys.sorted() == [autre])
        #expect(p.registre.etat(de: p.decouvert).etat == .desactive, "libéré, il attend la personne")
    }

    @Test("un programme exec n'est jamais un module, même à empreinte égale")
    func execJamaisConcerne() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        let courante = try #require(p.registre.etat(de: p.decouvert).empreinte), sha = try #require(courante.fichiers.values.first)
        func appliquer(_ modules: [String], _ genere: Int) throws {
            let i = try index(modules.isEmpty ? [] : [OutilsCatalogue.retrait(modules: modules)], genere: genere)
            try p.registre.appliquer(.calculer(index: i, installes: [:], notes: [:], modules: p.registre.modulesRetires()))
        }
        try appliquer([sha], 100)
        try p.registre.approuver(id: p.id, empreinte: courante, leEpoch: 1, version: "1.0.0", capacites: CapacitesPlugin(manifeste: p.decouvert.manifeste!))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
        try appliquer([], 200)
        #expect(p.registre.etat(de: p.decouvert).etat == .approuve)
    }

    @Test("un retrait porte mille empreintes au plus, et la même peut être citée par deux retraits")
    func borneDesModules() throws {
        let l = (0...1000).map { String(format: "%064x", $0) }
        #expect(try index([OutilsCatalogue.retrait(modules: Array(l.prefix(1000)))]).retraits.first?.modules.count == 1000)
        #expect(throws: ErreurCatalogue.self) { _ = try index([OutilsCatalogue.retrait(modules: l)]) }
        #expect(try index([OutilsCatalogue.retrait(modules: [l[0]]), OutilsCatalogue.retrait("zeta", modules: [l[0]])]).retraits.count == 2)
    }

    @Test("un registre d'avant les retraits se lit toujours")
    func ancienRegistre() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let url = p.banc.racine.appendingPathComponent("registre/approbations.json")
        #expect(!String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("retraits"))
        let relu = ApprobationsPlugins(url: url, racineInstantanes: p.racineInstantanes)
        #expect(relu.autoriser(p.decouvert, home: "/").isSuccess)
    }
}

@Suite("Bibliothèque : recherche sur le Mac")
struct RecherchePluginsTests {
    private let plugins = [
        PluginCherchable(id: "maison", nom: "Maison", auteur: "Élodie Noël", descriptions: ["Tes lumières et tes volets.", "Your lights and blinds."],
                         motsCles: ["domotique", "volets", "smart home"], installe: false, publie: true),
        PluginCherchable(id: "flux", nom: "Flux RSS", auteur: "Exemple", descriptions: ["Les titres d'un site.", "Headlines from a site."],
                         motsCles: ["actualités", "news"], installe: false, publie: true),
        PluginCherchable(id: "coeur", nom: "Cœur de ville", descriptions: ["Le marché, la maison des associations.", "Town market."],
                         motsCles: ["agenda", "events"], installe: true, publie: true),
        PluginCherchable(id: "mien", nom: "Mon atelier", installe: true, publie: false),
    ]
    private func ids(_ q: String) -> [String] { RecherchePlugins.chercher(q, dans: plugins).map(\.id) }

    @Test("nom, description, mots clés, auteur, dans les deux langues, sans accent ni casse")
    func champs() {
        #expect(ids("ACTUALITES") == ["flux"])
        #expect(ids("news") == ["flux"] && ids("headlines") == ["flux"] && ids("lumieres") == ["maison"])
        #expect(ids("elodie noel") == ["maison"])
        #expect(ids("coeur") == ["coeur"] && ids("CŒUR") == ["coeur"])
        #expect(ids("atelier") == ["mien"], "un plugin de ce Mac qui n'est pas publié")
    }

    @Test("le nom passe devant la description ; tous les mots sont demandés ; un début suffit")
    func ordre() {
        #expect(ids("maison") == ["maison", "coeur"])
        #expect(ids("maison volets") == ["maison"])
        #expect(ids("maison bourse").isEmpty)
        #expect(ids("dom") == ["maison"])
    }

    @Test("une faute légère passe, un mot court ou trop abîmé non")
    func fautes() {
        for q in ["domotiqe", "domtoique", "domottique", "domotiq", "actualitse", "voletz"] { #expect(!ids(q).isEmpty, "\(q)") }
        #expect(ids("rsz").isEmpty, "trois lettres : pas de faute permise")
        #expect(ids("cinematique").isEmpty)
    }

    @Test("vide : tout, par nom ; l'ordre d'arrivée ne change rien ; une question démesurée est bornée")
    func stable() {
        #expect(ids("  ") == ["coeur", "flux", "maison", "mien"])
        for q in ["", "maison", "e", "le"] {
            #expect(RecherchePlugins.chercher(q, dans: plugins.reversed()).map(\.id) == ids(q))
        }
        #expect(ids(String(repeating: "maison ", count: 5000)) == ["maison", "coeur"])
    }

    @Test("l'index et ce Mac se réunissent sans doublon")
    func reunion() throws {
        let m = OutilsCatalogue.manifeste()
        let i = try IndexCatalogue.depuis(json: try OutilsCatalogue.index([try OutilsCatalogue.fiche(OutilsCatalogue.module(m), manifeste: m)]))
        let tous = PluginCherchable.reunir(index: i, installes: ["flux": "Mon flux", "mien": "Mon atelier"])
        #expect(Set(tous.map(\.id)) == ["flux", "mien"] && tous.count == 2)
        #expect(RecherchePlugins.chercher("news", dans: tous).first == PluginCherchable(
            id: "flux", nom: "Mon flux", autresNoms: ["Flux", "Feed"], auteur: "Exemple",
            descriptions: ["Les titres d'un site.", "Headlines from a site."],
            motsCles: ["actualités", "journal", "rss", "news", "headlines", "rss"], installe: true, publie: true))
        #expect(RecherchePlugins.chercher("feed", dans: tous).map(\.id) == ["flux"], "le nom de l'autre langue")
        #expect(PluginCherchable.reunir(index: nil, installes: ["mien": "Mon atelier"]).map(\.publie) == [false])
    }
}
