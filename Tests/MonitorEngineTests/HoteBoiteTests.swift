// HoteBoiteTests.swift
//
// `HoteBoite` face à un FAUX `dashboard-plugin-hote` (script shell, mêmes lignes JSON que l'hôte Rust). Le faux hôte
// choisit son comportement d'après le NOM du module demandé (« lit », « lent », « crash »…) ou d'après son mode de
// lancement (« meurt », « muet », « autre-wit »). Chaque ligne reçue est notée dans un journal : on vérifie ce qui est
// PARTI vers l'hôte, pas seulement ce qui est revenu.
//
// Le vrai hôte (Pulley, bornes, WIT) est éprouvé côté Rust (`plugin-sdk/crates/dashboard-plugin-hote/tests`) ; ici on
// éprouve la conduite de l'application : démarrage, relais des lectures, échéances, pannes, mise au repos.

import Foundation
import Testing
@testable import MonitorEngine

private let script = #"""
#!/bin/sh
# $1 = mode (normal | meurt | muet | autre-wit | illisible-au-lancement), $2 = journal des lignes reçues
mode="$1"; journal="$2"
case "$mode" in
  meurt) echo "hôte en panne" >&2; exit 3 ;;
  muet) exec sleep 30 ;;
  autre-wit) echo '{"type":"pret","version":"9.0.0","wit":"dashboard:plugin@3.0.0","moteur":"faux"}'; exec cat > /dev/null ;;
  illisible-au-lancement) echo "Hôte 9 — nouveau format"; exec cat > /dev/null ;;
esac
echo '{"type":"pret","version":"0.1.0-faux","wit":"dashboard:plugin@2.0.0","moteur":"faux"}'
while IFS= read -r ligne; do
  echo "$ligne" >> "$journal"
  id=$(printf '%s' "$ligne" | sed -E 's/.*"id":([0-9]+).*/\1/')
  case "$ligne" in
    *'"op":"quitter"'*) exit 0 ;;
    *'"op":"annuler"'*) continue ;;
    *'"op":"http"'*)
      t=$(printf '%s' "$ligne" | sed -E 's/.*"type":"([a-z-]+)".*/\1/')
      s=$(printf '%s' "$ligne" | sed -nE 's/.*"statut":([0-9]+).*/\1/p')
      echo "{\"type\":\"fin\",\"id\":$id,\"resultat\":{\"type\":\"reponse\",\"texte\":\"lu:$t:$s\"},\"calcul_ms\":1,\"duree_ms\":2,\"lectures\":1}"
      continue ;;
  esac
  module=$(printf '%s' "$ligne" | sed -E 's/.*"module":"([^"]*)".*/\1/')
  case "$module" in
    *lent*) continue ;;
    *crash*) echo "segfault simulé" >&2; exit 5 ;;
    *illisible*) echo "ceci n'est pas du json"; continue ;;
    *lit*) echo "{\"type\":\"http\",\"id\":$id,\"lecture\":0,\"url\":\"https://nas.local/etat\",\"entetes\":[\"authorization\"]}"; continue ;;
    *erreur*) echo "{\"type\":\"fin\",\"id\":$id,\"resultat\":{\"type\":\"erreur\",\"cote\":\"service\",\"message\":\"le service dort\"}}"; continue ;;
    *echec*) echo "{\"type\":\"fin\",\"id\":$id,\"resultat\":{\"type\":\"echec\",\"cause\":\"memoire\",\"detail\":\"32 Mo\"}}"; continue ;;
  esac
  echo "{\"type\":\"journal\",\"id\":$id,\"message\":\"bonjour\"}"
  echo "{\"type\":\"inconnu\"}"
  echo "{\"type\":\"fin\",\"id\":$id,\"resultat\":{\"type\":\"reponse\",\"texte\":\"rendu:$id\"},\"calcul_ms\":3,\"duree_ms\":4,\"lectures\":0,\"journal\":\"bonjour\"}"
done
exit 0
"""#

private struct BancHote {
    let dossier: URL
    let executable: URL
    let journal: URL

    init() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("hote-boite-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        executable = dossier.appendingPathComponent("dashboard-plugin-hote")
        journal = dossier.appendingPathComponent("journal.txt")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func hote(_ mode: String = "normal", echeanceLancement: TimeInterval = 5, inactiviteMax: TimeInterval = 60,
              maxEchecs: Int = 3, echeanceRendu: TimeInterval = 10, pauseHorsService: TimeInterval = 600) -> HoteBoite {
        HoteBoite(executable: executable, arguments: [mode, journal.path], echeanceLancement: echeanceLancement,
                  inactiviteMax: inactiviteMax, maxEchecs: maxEchecs, echeanceRendu: echeanceRendu,
                  pauseHorsService: pauseHorsService)
    }

    func recues() -> [String] {
        ((try? String(contentsOf: journal, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier) }
}

private func demande(_ module: String) -> DemandeRendu {
    DemandeRendu(module: "/prive/\(module).wasm", sha256: String(repeating: "a", count: 64), config: "{}",
                 fuseau: TableFuseau(debutS: 1_763_000_000, finS: 1_832_000_000, decalageDebutMin: 60, changements: []))
}

/// Un lecteur qui ne doit jamais être appelé.
private let aucuneLecture: LecteurBoite = { _, _ in
    Issue.record("lecture inattendue")
    return .refusee("inattendue")
}

private func raison(_ i: IssueBoite) -> String? {
    if case .indisponible(let r) = i { return r }
    return nil
}

/// Attend qu'une condition tienne (au plus `secondes`), sans dormir plus que nécessaire.
private func attendre(_ secondes: Double, _ condition: @Sendable () async -> Bool) async -> Bool {
    let fin = Date().addingTimeInterval(secondes)
    while Date() < fin {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

@Suite("Boîte : l'hôte face à un faux hôte", .serialized)
struct HoteBoiteTests {

    @Test("un rendu : la ligne envoyée, la réponse, les mesures et le journal")
    func rendu() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let issue = await h.rendre(demande("horloge"), lire: aucuneLecture)
        #expect(issue == .fini(.reponse("rendu:1"), MesuresBoite(calculMs: 3, dureeMs: 4, lectures: 0, journal: "bonjour")))
        let recues = b.recues()
        #expect(recues.count == 1)
        #expect(recues.first?.contains(#""op":"rendre""#) == true)
        #expect(recues.first?.contains(#""module":"/prive/horloge.wasm""#) == true)
        #expect(recues.first?.contains(#""fuseau":{"changements":[],"debut_s":1763000000,"decalage_debut_min":60,"fin_s":1832000000}"#) == true)
        await h.arreter()
    }

    @Test("le même hôte sert plusieurs rendus, chacun son identifiant")
    func plusieurs() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let premier = await h.rendre(demande("a"), lire: aucuneLecture)
        let pid = await h.pid
        let second = await h.rendre(demande("b"), lire: aucuneLecture)
        guard case .fini(.reponse("rendu:1"), _) = premier, case .fini(.reponse("rendu:2"), _) = second else {
            Issue.record("attendu : rendu:1 puis rendu:2, reçu \(premier) puis \(second)"); return
        }
        #expect(await h.pid == pid, "un seul hôte pour deux rendus")
        await h.arreter()
    }

    @Test("une lecture demandée par le module passe par le lecteur, sa réponse revient à l'hôte")
    func lecture() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let vues = Vus()
        let issue = await h.rendre(demande("lit")) { url, noms in
            await vues.noter(url, noms)
            return .reponse(statut: 200, entetes: [("content-type", "application/json")], corps: Data("{}".utf8))
        }
        guard case .fini(.reponse("lu:reponse:200"), _) = issue else { Issue.record("reçu \(issue)"); return }
        #expect(await vues.tout == [["https://nas.local/etat", "authorization"]])
        let reponse = try #require(b.recues().first { $0.contains(#""op":"http""#) })
        #expect(reponse.contains(#""corps_b64":"e30=""#))
        #expect(reponse.contains(#""lecture":0"#))
        await h.arreter()
    }

    @Test("une lecture refusée par l'application revient refusée à l'hôte (le module en juge)")
    func lectureRefusee() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let issue = await h.rendre(demande("lit")) { _, _ in .refusee("site non déclaré") }
        guard case .fini(.reponse("lu:refusee:"), _) = issue else { Issue.record("reçu \(issue)"); return }
        await h.arreter()
    }

    @Test("erreur et échec du plugin remontent tels quels")
    func erreurEtEchec() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        guard case .fini(.erreur(cote: "service", message: "le service dort"), _) = await h.rendre(demande("erreur"), lire: aucuneLecture),
              case .fini(.echec(cause: "memoire", detail: "32 Mo"), _) = await h.rendre(demande("echec"), lire: aucuneLecture) else {
            Issue.record("erreur puis échec attendus"); return
        }
        await h.arreter()
    }

    @Test("annuler la tâche : .annule, et la ligne « annuler » part vers l'hôte")
    func annulation() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let t = Task { await h.rendre(demande("lent"), lire: aucuneLecture) }
        #expect(await attendre(5) { await h.enCours == 1 })
        t.cancel()
        #expect(await t.value == .annule)
        #expect(await attendre(5) { b.recues().contains { $0.contains(#""op":"annuler""#) } })
        #expect(await h.enCours == 0)
        await h.arreter()
    }

    @Test("un hôte qui ne rend pas à l'échéance est tué ; le suivant en relance un neuf")
    func echeanceRendu() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote(echeanceRendu: 0.5)
        let issue = await h.rendre(demande("lent"), lire: aucuneLecture)
        #expect(raison(issue)?.contains("n'a pas rendu le plugin") == true)
        #expect(await h.pid == nil)
        guard case .fini(.reponse, _) = await h.rendre(demande("horloge"), lire: aucuneLecture) else {
            Issue.record("un hôte neuf devait rendre"); return
        }
        await h.arreter()
    }

    @Test("un hôte qui s'arrête pendant un rendu : la raison porte le code et stderr")
    func crash() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let issue = await h.rendre(demande("crash"), lire: aucuneLecture)
        let r = try #require(raison(issue))
        #expect(r.contains("code 5"))
        #expect(r.contains("segfault simulé"))
        await h.arreter()
    }

    @Test("une ligne illisible pendant un rendu tue l'hôte, avec sa version dans la raison")
    func illisible() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let r = try #require(raison(await h.rendre(demande("illisible"), lire: aucuneLecture)))
        #expect(r.contains("réponse illisible de l'hôte 0.1.0-faux"))
        await h.arreter()
    }

    @Test("trois lancements ratés de suite : hors service, sans relancer avant la pause")
    func horsService() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote("meurt", maxEchecs: 3)
        for _ in 0..<3 {
            #expect(raison(await h.rendre(demande("x"), lire: aucuneLecture))?.contains("code 3") == true)
        }
        let quatrieme = try #require(raison(await h.rendre(demande("x"), lire: aucuneLecture)))
        #expect(quatrieme.contains("3 fois de suite"))
        #expect(await h.pid == nil, "hors service : rien n'est relancé")
    }

    @Test("hors service : la pause passée, un nouvel essai a lieu")
    func repriseApresPause() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote("meurt", maxEchecs: 1, pauseHorsService: 0.2)
        _ = await h.rendre(demande("x"), lire: aucuneLecture)
        try await Task.sleep(for: .milliseconds(300))
        let r = try #require(raison(await h.rendre(demande("x"), lire: aucuneLecture)))
        #expect(r.contains("code 3"), "un vrai essai, pas la raison gardée : \(r)")
    }

    @Test("un hôte qui ne dit jamais « prêt » : échéance de lancement")
    func muet() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote("muet", echeanceLancement: 0.5)
        let r = try #require(raison(await h.rendre(demande("x"), lire: aucuneLecture)))
        #expect(r.contains("n'a pas dit « prêt »"))
        #expect(await h.pid == nil)
    }

    @Test("un hôte d'un autre contrat : hors service définitif, nommé")
    func autreContrat() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote("autre-wit", maxEchecs: 3, pauseHorsService: 0)
        let r = try #require(raison(await h.rendre(demande("x"), lire: aucuneLecture)))
        #expect(r.contains("dashboard:plugin@3.0.0"))
        #expect(r.contains(ContratBoite.paquet))
        try await Task.sleep(for: .milliseconds(50))
        #expect(raison(await h.rendre(demande("x"), lire: aucuneLecture)) == r, "définitif : pas de relance")
    }

    @Test("une bannière avant « prêt » : lancement raté, raison dite")
    func banniere() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote("illisible-au-lancement")
        let r = try #require(raison(await h.rendre(demande("x"), lire: aucuneLecture)))
        #expect(r.contains("réponse illisible"))
        #expect(await h.pid == nil)
    }

    @Test("sans exécutable : indisponible, définitif, nommé")
    func sansExecutable() async {
        let h = HoteBoite(executable: nil)
        let r = raison(await h.rendre(demande("x"), lire: aucuneLecture))
        #expect(r == "l'hôte « dashboard-plugin-hote » manque dans l'application")
    }

    @Test("sans rendu pendant l'inactivité permise, l'hôte s'arrête (« quitter » envoyé)")
    func repos() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote(inactiviteMax: 0.3)
        guard case .fini = await h.rendre(demande("horloge"), lire: aucuneLecture) else { Issue.record("rendu attendu"); return }
        #expect(await h.pid != nil)
        #expect(await attendre(5) { await h.pid == nil })
        // `arreter` lâche le processus avant d'attendre ses écritures : la ligne arrive un instant après.
        #expect(await attendre(5) { b.recues().last?.contains(#""op":"quitter""#) == true })
    }

    @Test("arrêter pendant un rendu : le rendu reçoit .annule")
    func arreterPendant() async throws {
        let b = try BancHote(); defer { b.nettoyer() }
        let h = b.hote()
        let t = Task { await h.rendre(demande("lent"), lire: aucuneLecture) }
        #expect(await attendre(5) { await h.enCours == 1 })
        await h.arreter()
        #expect(await t.value == .annule)
        #expect(await h.pid == nil)
    }
}

/// Les lectures vues par un lecteur d'essai.
private actor Vus {
    private(set) var tout: [[String]] = []
    func noter(_ url: String, _ noms: [String]) { tout.append([url] + noms) }
}
