// ModulesEnregistres.swift
//
// La liste des unités de l'exécutable PUBLIC (P4, décision « unités en modules » du 30/11) : les unités publiques
// seulement, celles qui vivent dans le cœur. Ce produit ne lie AUCUN module privé (ni unité privée, ni moteur du produit
// privé, ni source de secrets privée) : le compilateur le prouve (importer une unité privée ici ne compile pas, la cible
// n'en dépend pas), et la
// garde sur le binaire construit (`Scripts/garde-binaire-public.sh`) vérifie qu'aucun littéral de l'atelier n'y entre.
//
// Ce qu'il ne déclare PAS, exprès, et ce que le cœur fait alors :
//  - aucune extension du moteur (`ExtensionsDuProduit`) : moteur public, `services.yaml` LOCAL (dans son dossier d'état),
//    cooldown en mémoire, aucun type de sonde de l'atelier ;
//  - aucune source de secrets : le trousseau seul (sous son propre identifiant de paquet) ;
//  - aucun lieu météo de départ (`LieuMeteoDuProduit`) : la tuile dit « Choisis un lieu dans les Réglages » ;
//  - aucun nom de démonstration (`DemoDuProduit`) : la démo neutre du cœur.
//
// L'ORDRE est celui de l'exécutable privé, moins les unités de l'atelier : le mur par défaut et les écrans des Réglages
// gardent le même ordre relatif.

import AtelierDashboard
import MonitorEngine

enum ModulesEnregistres {
    public static let unites: [InscriptionUnite] = [
        .musique,
        .services,
        .rdv,
        .meteo,
        .horloge,
        .raccourcis,
        .maison,
    ]
}

extension ProduitDashboard: ListeDesUnites {
    public static var unites: [InscriptionUnite] { ModulesEnregistres.unites }
}

extension ProduitDashboard: LanguesDuProduit {
    public static var langues: [Langue] { [.francais, .anglais] }
}
