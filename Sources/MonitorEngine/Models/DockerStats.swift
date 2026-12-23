// DockerStats.swift
//
// Stats temps réel d'un container Docker, fetchées via SSH sur le serveur.
// Lazy-loaded à l'ouverture de l'accordion (pas au démarrage app : SSH
// coûte ~1s par container, on évite × N services au boot).

import Foundation

public struct DockerStats: Sendable, Hashable {
    public let cpuPercent: String       // "0.00%"
    public let memoryUsage: String      // "291.9MiB / 62.09GiB"
    public let netIO: String            // "18.2MB / 670MB"
    public let blockIO: String          // "2.63GB / 21.1MB"

    /// Parse l'output du format `{{.CPUPerc}}|{{.MemUsage}}|{{.NetIO}}|{{.BlockIO}}`.
    /// Retourne nil si le format ne matche pas.
    public static func parse(_ raw: String) -> DockerStats? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 4 else { return nil }
        return DockerStats(
            cpuPercent: parts[0],
            memoryUsage: parts[1],
            netIO: parts[2],
            blockIO: parts[3]
        )
    }
}

/// État de fetch des stats Docker pour une row donnée.
public enum DockerStatsState: Sendable {
    case idle
    case loading
    case loaded(DockerStats)
    case error(String)
}
