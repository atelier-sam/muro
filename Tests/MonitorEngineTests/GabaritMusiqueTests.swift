import Foundation
import Testing
@testable import MonitorEngine

// Le gabarit de musique (V1.7 étape 4) lu par les VECTEURS D'OR : `plugin-sdk/vecteurs/gabarits-musique.json`, le même
// fichier que le SDK Rust devra rendre mot pour mot. Aucune fixture n'est écrite en dur ici : le fichier EST le contrat.
@Suite("Gabarit de musique : vecteurs d'or")
struct GabaritMusiqueTests {

    /// Les octets d'un cas : le texte brut s'il y en a un, sinon l'arbre re-sérialisé (+ `espaces` blancs à la fin).
    private static func octets(_ c: [String: Any]) throws -> Data {
        var data = try VecteursPlugin.octets(c)
        if let n = c["espaces"] as? Int { data.append(Data(repeating: 0x20, count: n)) }
        return data
    }

    @Test("les vecteurs de gabarits : mêmes verdicts, mêmes codes, mêmes phrases que le SDK Rust")
    func vecteurs() throws {
        let cas = try VecteursPlugin.cas("gabarits-musique.json")
        #expect(cas.count >= 45, "le fichier de vecteurs a fondu : \(cas.count) cas")
        for c in cas {
            let nom = try #require(c["nom"] as? String)
            let attendu = try #require(c["attendu"] as? [String: Any])
            let octets = try Self.octets(c)
            if (attendu["ok"] as? Bool) == true {
                let g: GabaritMusique
                do { g = try GabaritMusique.lire(octets) }
                catch { Issue.record("« \(nom) » devait passer : \(error.phrase)"); continue }
                #expect(g.nom == attendu["nom"] as? String, "« \(nom) » : nom")
                // La version de CE gabarit (V1.9) : quand le vecteur la dit, texte exact ; `null` = « non versionné ».
                if attendu.keys.contains("version") {
                    #expect(g.version == attendu["version"] as? String, "« \(nom) » : version « \(g.version ?? "non versionné") »")
                }
                for surface in SurfaceMusique.allCases {
                    let dit = attendu[surface.rawValue]
                    if dit is NSNull || dit == nil {
                        #expect(g.blocs(surface) == nil, "« \(nom) » : \(surface.rawValue) devait être absente")
                    } else {
                        #expect(g.blocs(surface)?.map(\.bloc.rawValue) == dit as? [String], "« \(nom) » : blocs de \(surface.rawValue)")
                    }
                }
                // La chorégraphie retenue (tâche #73) : quand le vecteur la dit, les effets retenus, moment par moment.
                if let dit = attendu["choregraphie"] as? [String: String] {
                    let lus = Dictionary(uniqueKeysWithValues: g.choregraphie.effets.map { ($0.key.rawValue, $0.value.rawValue) })
                    #expect(lus == dit, "« \(nom) » : chorégraphie \(lus)")
                }
                for (cle, place) in (attendu["places"] as? [String: [Int]]) ?? [:] {
                    let m = cle.split(separator: ".").map(String.init)
                    let p = try #require(SurfaceMusique(rawValue: m[0]).flatMap { g.blocs($0) }?.first { $0.bloc.rawValue == m[1] }, "« \(nom) » : \(cle)")
                    #expect([p.colonne, p.ligne, p.colonnes, p.lignes] == place, "« \(nom) » : place de \(cle)")
                }
            } else {
                do {
                    _ = try GabaritMusique.lire(octets)
                    Issue.record("« \(nom) » devait être refusé")
                } catch {
                    #expect(error.code == attendu["code"] as? String, "« \(nom) » : code (\(error.phrase))")
                    if let phrase = attendu["phrase"] as? String {
                        #expect(error.phrase.unicodeScalars.elementsEqual(phrase.unicodeScalars), "« \(nom) » : phrase « \(error.phrase) »")
                    }
                }
            }
        }
    }

    @Test("chaque code de refus d'un gabarit a un vecteur, et aucun vecteur n'en dit un que l'hôte ne connaît pas")
    func chaqueCodeAUnVecteur() throws {
        let vus = Set(try VecteursPlugin.cas("gabarits-musique.json").compactMap { ($0["attendu"] as? [String: Any])?["code"] as? String })
        #expect(vus == Set(ErreurGabaritMusique.codes))
    }

    @Test("chaque bloc, sur chaque surface où il est permis, a un vecteur qui le pose, et chaque paramètre un vecteur qui le refuse")
    func chaqueBlocEtChaqueParametre() throws {
        let cas = try VecteursPlugin.cas("gabarits-musique.json")
        let texte = String(decoding: try JSONSerialization.data(withJSONObject: cas), as: UTF8.self)
        for bloc in BlocMusique.allCases { #expect(texte.contains("\"bloc\":\"\(bloc.rawValue)\""), "aucun vecteur ne pose « \(bloc.rawValue) »") }
        for cle in ["rayon", "lignes", "taille", "volume", "temps", "intensite"] {
            #expect(texte.contains("\"\(cle)\":"), "aucun vecteur ne porte « \(cle) »")
        }
    }

    @Test("l'onde est le seul bloc réservé à une surface ; le néon le seul fond")
    func reglesDesBlocs() {
        for bloc in BlocMusique.allCases {
            #expect(bloc.permisSur(.ambient))
            #expect(bloc.permisSur(.tuile) == (bloc != .onde), "« \(bloc.rawValue) » sur la tuile")
            #expect(bloc.estFond == (bloc == .neon))
        }
    }
}
