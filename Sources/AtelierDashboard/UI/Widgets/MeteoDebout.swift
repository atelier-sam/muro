import SwiftUI
import MonitorEngine

// La carte météo ouverte sur un écran EN HAUTEUR (23/12, `docs/mockups/muro-formats.html`) : la température en grand, la
// courbe et la pluie sur le même dessin, les jours dessous. On glisse le doigt sur les heures : la grande température et la
// phrase suivent. La largeur est celle du canevas, sans réduction : le texte garde sa taille.

struct MeteoDebout: View {
    let p: Palette
    let w: WeatherInfo

    /// La tranche que le doigt a choisie ; 0 = maintenant.
    @State private var choix = 0

    static let hauteurRail: CGFloat = 250
    /// Sept jours à 50 pt débordaient de l'écran : le dernier était rogné par le bas.
    static let hauteurJour: CGFloat = 46

    private var tranches: [HourPoint] { ResumeMeteo.tranches(w) }
    private var rang: Int { min(max(0, choix), max(0, tranches.count - 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            entete
            if !tranches.isEmpty { rail }
            if !w.daily.isEmpty { jours }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: La température en grand

    private var entete: some View {
        let h = tranches.indices.contains(rang) ? tranches[rang] : nil
        let maintenant = rang == 0 || h == nil
        let temperature = maintenant ? w.temp : "\(h?.temp ?? 0)°"
        let quand = maintenant ? L("Maintenant · \(w.place)") : L("\(ResumeMeteo.heure(h!)) · \(w.place)")
        let dit = maintenant ? ResumeMeteo.phrase(w) : ResumeMeteo.conseil(h!)
        return HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(temperature).font(Typo.number(96)).foregroundStyle(p.text).lineLimit(1).chiffreAnime(temperature)
                Text(quand).font(Typo.sans(22, weight: .semibold)).foregroundStyle(p.text).lineLimit(1).minimumScaleFactor(0.9)
                // La ligne garde sa place quand il n'y a rien à dire : le reste de la page ne saute pas sous le doigt.
                Text(dit.isEmpty ? " " : dit).font(Typo.sans(22, weight: .semibold)).foregroundStyle(p.textMuted)
                    .lineLimit(1).minimumScaleFactor(0.9)
            }
            Spacer(minLength: 0)
            IconeMeteo(p: p, nom: maintenant ? w.icon : h!.icon, corps: 84)
        }
    }

    // MARK: Les heures : la courbe et la pluie sur le même dessin

    private var rail: some View {
        let t = tranches
        let bas = t.map(\.temp).min() ?? 0
        let amplitude = CGFloat(max(1, (t.map(\.temp).max() ?? 1) - bas))
        // Douze colonnes d'une quarantaine de points : « 0,3 mm » en remplit une à lui seul, les voisins se touchaient. L'unité
        // s'écrit donc une fois, sur la première heure pluvieuse ; un pourcentage s'écrit collé (« 100% »).
        let premierePluie = t.firstIndex { $0.pluie.seVoit }
        return GeometryReader { geo in
            let pas = geo.size.width / CGFloat(t.count)
            // La courbe tient entre les icônes (haut) et la pluie (bas).
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: pas * (CGFloat(i) + 0.5), y: 160 - CGFloat(t[i].temp - bas) / amplitude * 56)
            }
            return ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14).fill(p.accent.opacity(0.15))
                    .frame(width: pas, height: geo.size.height)
                    .offset(x: pas * CGFloat(rang))
                Path { chemin in
                    for i in t.indices {
                        if i == 0 { chemin.move(to: point(0)); continue }
                        let avant = point(i - 1), ici = point(i), milieu = (avant.x + ici.x) / 2
                        chemin.addCurve(to: ici, control1: CGPoint(x: milieu, y: avant.y), control2: CGPoint(x: milieu, y: ici.y))
                    }
                }
                .stroke(p.gold, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                ForEach(Array(t.enumerated()), id: \.offset) { i, h in
                    Text("\(h.temp)°").font(Typo.number(16)).foregroundStyle(p.text)
                        .position(x: point(i).x, y: point(i).y - 16)
                    VStack(spacing: 6) {
                        Text(ResumeMeteo.heure(h)).font(Typo.sans(14)).foregroundStyle(i == rang ? p.text : p.textMuted)
                            .lineLimit(1).minimumScaleFactor(0.9)
                        IconeMeteo(p: p, nom: h.icon, corps: 18).frame(height: 24)
                        Spacer(minLength: 0)
                        // Sous 5 % ou 0,05 mm, rien ne tombe : ni barre ni chiffre.
                        if h.pluie.seVoit {
                            RoundedRectangle(cornerRadius: 5).fill(IconeMeteo.eau.opacity(0.55))
                                .frame(width: pas * 0.5, height: h.pluie.hauteurDeBarre)
                        }
                        Text(h.pluie.seVoit ? h.pluie.texte(colle: true, unite: i == premierePluie) : " ").font(Typo.number(14))
                            .foregroundStyle(IconeMeteo.eau).lineLimit(1).fixedSize()
                    }
                    .padding(.vertical, 6)
                    .frame(width: pas, height: geo.size.height)
                    .offset(x: pas * CGFloat(i))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let i = min(t.count - 1, max(0, Int(g.location.x / pas)))
                if i != rang { Mouvement.changer(.petit) { choix = i } }
            })
        }
        .frame(height: Self.hauteurRail)
        .padding(.horizontal, 12).padding(.vertical, 12)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    // MARK: Les jours

    private var jours: some View {
        let bas = w.daily.map(\.lo).min() ?? 0
        let amplitude = CGFloat(max(1, (w.daily.map(\.hi).max() ?? 1) - bas))
        return VStack(spacing: 0) {
            ForEach(w.daily.prefix(7)) { j in
                HStack(spacing: 10) {
                    Text(j.day).font(Typo.sans(20, weight: .semibold)).foregroundStyle(p.text)
                        .lineLimit(1).minimumScaleFactor(0.9).frame(width: 96, alignment: .leading)
                    IconeMeteo(p: p, nom: j.icon, corps: 22).frame(width: 32)
                    Text(j.pluie.seVoit ? j.pluie.texte() : "").font(Typo.number(14)).foregroundStyle(IconeMeteo.eau)
                        .lineLimit(1).frame(width: j.pluie.largeurDuTexte(48), alignment: .leading)
                    Text("\(j.lo)°").font(Typo.number(18)).foregroundStyle(p.textMuted).frame(width: 40, alignment: .trailing)
                    GeometryReader { geo in
                        let debut = CGFloat(j.lo - bas) / amplitude * geo.size.width
                        let fin = CGFloat(j.hi - bas) / amplitude * geo.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.surfaceDeep).frame(height: 9)
                            Capsule().fill(LinearGradient(colors: [IconeMeteo.eau, p.gold], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(9, fin - debut), height: 9).offset(x: debut)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    Text("\(j.hi)°").font(Typo.number(18)).foregroundStyle(p.text).frame(width: 40, alignment: .trailing)
                }
                .frame(height: Self.hauteurJour)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 24))
    }
}
