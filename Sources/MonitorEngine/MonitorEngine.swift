// MonitorEngine — moteur de surveillance partagé (issu de la surveillance en barre des menus écrite en Swift).
//
// Librairie SwiftPM INTERNE, UI-free (Foundation + AppKit pour les services
// système + Yams pour le YAML ; JAMAIS SwiftUI). Consommée par l'app
// AtelierDashboard, qui porte les deux faces UI (fenêtre murale + MenuBarExtra).
//
// Issu de la fusion watchdog + dashboard (chantier 2026-06-18) : un seul moteur
// de mesure (checks, state machine, alerting Telegram, collecte du serveur)
// alimente l'unique app → fini la duplication et la divergence capteur/afficheur.
// Migration phasée (cf BRIEF/PLAN vault) — P0 = scaffold.

import Foundation

public enum MonitorEngine {
    /// Version du moteur (informatif).
    public static let version = "0.1.0"
}
