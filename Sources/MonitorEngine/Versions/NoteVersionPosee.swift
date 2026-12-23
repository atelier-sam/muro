// NoteVersionPosee.swift
//
// La NOTE « version posée » que `mur.json` (une par place) et `exemplaires.json` (une par exemplaire) portent à côté de
// ce qu'elles rangent (PLAN §1.9, D-V4) : la version de l'unité (widget natif, plugin) installée quand la personne a rangé
// la place ou écrit les réglages. Elle sert à UNE chose : ne pas défaire, sans le dire, ce qu'une version PLUS RÉCENTE
// avait écrit. Un Dashboard ou un plugin qu'on a redescendu relit alors une place ou des réglages qu'il ne connaît pas
// forcément ; il ne les devine pas, ne les réécrit pas, et une phrase dit les deux numéros.
//
// Une règle, pure et testée ici, pour les deux fichiers :
//   - la note ne BAISSE jamais : une écriture faite par une version plus ancienne que la note la laisse telle quelle ;
//   - elle ne MONTE que par un geste sur CETTE place (ou CET exemplaire) : réécrire le fichier pour une autre raison ne
//     renouvelle pas les notes des autres ;
//   - une place sans note (fichier d'un Dashboard d'avant la V1.9) n'en reçoit PAS en passant : on ne sait pas qui l'a
//     écrite, et lui donner la version installée la ferait croire plus récente qu'elle n'est (un retour à la version qui
//     l'avait vraiment écrite la fermerait à tort). Elle reçoit sa note au premier geste sur elle ;
//   - une note qui n'est pas du SemVer (retouchée à la main) n'est ni lue ni corrigée en silence : elle est gardée telle
//     quelle, et dite ; seul un geste sur la place la remplace.
//
// ⚠ Limite : un Dashboard d'avant la V1.9 ne connaît pas la note et la perd à sa première écriture : ce que cette version
// relit ensuite est sans note, donc jamais jugé « plus récent » (on ne devine pas).

import Foundation

public enum NoteVersionPosee {

    /// Ce que la note dit de la place, face à ce qui est installé.
    public enum Verdict: Equatable, Sendable {
        /// Aucune note : un fichier d'avant la V1.9, ou une place neuve.
        case absente
        /// La note n'est pas du SemVer : ni lue ni corrigée, dite.
        case illisible(texte: String)
        /// On ne sait pas ce qui est installé (plugin absent, registre illisible) : rien à comparer.
        case installeeInconnue
        /// La note est celle de la version installée, ou d'une plus ancienne : rien à dire.
        case courante
        /// Écrite par une version PLUS RÉCENTE que l'installée : lue telle quelle, jamais réécrite ni baissée.
        case plusRecente(posee: String, installee: String)

        public var estPlusRecente: Bool {
            if case .plusRecente = self { return true }
            return false
        }
    }

    /// Juge la note de `note` contre la version `installee`. Une version installée qui n'est pas du SemVer est « inconnue » :
    /// la note n'est jamais comparée à un numéro douteux.
    public static func verdict(note: String?, installee: String?) -> Verdict {
        guard let note else { return .absente }
        guard let posee = VersionSemVer.lireOuNil(note) else { return .illisible(texte: note) }
        guard let installee, let courante = VersionSemVer.lireOuNil(installee) else { return .installeeInconnue }
        return posee.ordre(avec: courante) == .apres
            ? .plusRecente(posee: posee.texte, installee: courante.texte)
            : .courante
    }

    /// La note à écrire pour une place, au moment d'écrire le fichier. `geste` : la personne vient d'agir sur CETTE place.
    ///
    /// - version installée inconnue : la note ne bouge pas (on n'invente pas un numéro) ;
    /// - pas de note : la version installée avec un geste, rien sans (on ne devine pas qui l'a écrite) ;
    /// - note illisible : gardée, sauf un geste, qui la remplace ;
    /// - note lisible : sans geste, gardée ; avec un geste, la plus récente des deux (jamais abaissée).
    public static func prochaine(ancienne: String?, installee: String?, geste: Bool) -> String? {
        guard let installee, let courante = VersionSemVer.lireOuNil(installee) else { return ancienne }
        guard let ancienne else { return geste ? courante.texte : nil }
        guard let posee = VersionSemVer.lireOuNil(ancienne) else { return geste ? courante.texte : ancienne }
        guard geste else { return ancienne }
        return courante.ordre(avec: posee) == .apres ? courante.texte : ancienne
    }
}
