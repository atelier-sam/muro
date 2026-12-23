// SystemInfo.swift
//
// Bloc "system" de services.json : état du back Python (poll interval,
// stable cycles, age config). Affiché en footer du popover.

import Foundation

public struct SystemInfo: Decodable, Hashable, Sendable {
    public let pollIntervalSeconds: Int
    public let flapThreshold: Int
    public let stableCycles: Int
    public let configAgeSeconds: Int?
    public let totalServices: Int
    public let macAsleep: Bool

    enum CodingKeys: String, CodingKey {
        case pollIntervalSeconds = "poll_interval_seconds"
        case flapThreshold = "flap_threshold"
        case stableCycles = "stable_cycles"
        case configAgeSeconds = "config_age_seconds"
        case totalServices = "total_services"
        case macAsleep = "mac_asleep"
    }

    /// Formatage humain pour le footer.
    public var summaryLine: String {
        var bits: [String] = []
        bits.append("Poll \(pollIntervalSeconds)s")
        bits.append("Stables ×\(stableCycles)")
        if let age = configAgeSeconds {
            let minutes = age / 60
            if minutes < 60 {
                bits.append("Config \(minutes)min")
            } else {
                bits.append("Config \(minutes / 60)h")
            }
        }
        if macAsleep {
            bits.append("Mac dort")
        }
        return bits.joined(separator: " · ")
    }
}

/// Top-level shape de services.json (system + services).
public struct ServicesMetaPayload: Decodable, Sendable {
    public let system: SystemInfo?
    public let services: [String: ServiceMeta]
}
