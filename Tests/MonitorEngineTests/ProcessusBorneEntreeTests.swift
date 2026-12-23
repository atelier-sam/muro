import Foundation
import Testing
@testable import MonitorEngine

// L'entrée standard d'un fils (`entree`) : la voie d'un secret. Elle arrive entière, elle se FERME, et un fils qui ne la lit
// pas ne bloque ni ne tue l'app.
@Suite struct ProcessusBorneEntreeTests {
    private let env = ProcessusBorne.environnementFixe(home: NSTemporaryDirectory())
    private func sh(_ corps: String, _ entree: Data?, delai: TimeInterval = 15) -> Result<SortieProcessus, Error> {
        ProcessusBorne.executerBloquant(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", corps],
                                        environnement: env, delai: delai, entree: entree)
    }

    @Test func lEntreeArriveEntiereEtSeFerme() async throws {
        // Plus d'un tube (64 Ko) : `cat` ne finit que si l'entrée se ferme.
        let octets = Data((0..<300_000).map { UInt8($0 % 251) })
        let s = try await HorsPool.executer { sh("cat", octets) }.get()
        #expect(s.statut == 0)
        #expect(s.stdout == octets)
    }

    @Test func sansEntreeLeFilsLitLaFin() async throws {
        let s = try await HorsPool.executer { sh("wc -c | tr -d ' '", nil) }.get()
        #expect(s.texteStdout == "0\n")
    }

    /// Un million d'octets vers un fils qui sort sans lire : une erreur d'écriture, pas un SIGPIPE.
    @Test func unFilsQuiNeLitPasNeTueNiNeBloque() async throws {
        let s = try await HorsPool.executer { sh("exit 7", Data(count: 1_000_000)) }.get()
        #expect(s.statut == 7)
    }

    @Test func leLancementRateRendLErreur() async throws {
        let r = await HorsPool.executer {
            ProcessusBorne.executerBloquant(executable: URL(fileURLWithPath: "/absent/outil"), arguments: [],
                                            environnement: [:], delai: 5, entree: Data("x".utf8))
        }
        #expect(throws: ErreurProcessus.self) { try r.get() }
    }
}
