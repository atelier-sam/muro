import SwiftUI
import MonitorEngine

// La carte météo du mur (23/12), d'après `docs/mockups/muro-3d/demo.src.html` : la température en grand, la phrase qui aide à
// décider, puis les heures. Une seule température à l'écran : la pastille de l'en-tête s'efface quand la carte est là
// (`DashboardScene`).

struct WeatherView: View {
    let p: Palette
    let w: WeatherInfo
    var forme: Forme = .medium

    var body: some View {
        if w.lieuManquant {
            // Aucun lieu choisi (P3) : la carte le dit et propose le geste, jamais une météo inventée.
            Group {
                if forme == .small || forme == .colonne {
                    FormePetite {
                        TitrePetiteForme(L("Météo"), p)
                        MotPetiteForme(L("Aucun lieu choisi"), p.textMuted)
                    }
                } else {
                    InvitationABrancher(p: p, texte: .meteo, cible: .page(.meteo))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            switch forme {
            case .small: petite
            case .colonne: colonne
            case .tall: haute
            default: moyenne
            }
        }
    }

    private var phrase: String { ResumeMeteo.phrase(w) }

    // MARK: Moyenne (2 × 1)

    private var moyenne: some View {
        VStack(alignment: .leading, spacing: 0) {
            tete
            Spacer(minLength: 8)
            rangeeHeures
        }
    }

    private var tete: some View {
        HStack(alignment: .center, spacing: 12) {
            icone(w.icon, corps: 38)
            temperature(46)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(w.place).font(Typo.sans(16, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
                if !phrase.isEmpty {
                    // L'heure d'une météo qui date est ce qui compte : elle passe à la ligne au lieu d'être coupée.
                    Text(phrase).font(Typo.sans(14)).foregroundStyle(p.textMuted).lineLimit(w.avis.isEmpty ? 1 : 2)
                        .minimumScaleFactor(0.85).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    @ViewBuilder private var rangeeHeures: some View {
        let heures = ResumeMeteo.heures(w, nombre: 5)
        if !heures.isEmpty {
            HStack(spacing: 0) {
                ForEach(heures) { h in
                    VStack(spacing: 4) {
                        Text(ResumeMeteo.heure(h)).font(Typo.sans(13)).foregroundStyle(p.textMuted).lineLimit(1)
                        icone(h.icon, corps: 18).frame(height: 22)
                        Text("\(h.temp)°").font(Typo.number(16)).foregroundStyle(p.text)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: Haute (2 × 2) : les heures, puis les jours

    private var haute: some View {
        VStack(alignment: .leading, spacing: 18) {
            tete
            rangeeHeures
            VStack(spacing: 0) {
                ForEach(w.daily.dropFirst().prefix(4)) { j in
                    HStack(spacing: 12) {
                        Text(j.day).font(Typo.sans(16)).foregroundStyle(p.text).frame(width: 52, alignment: .leading)
                        icone(j.icon, corps: 18).frame(width: 28)
                        Spacer(minLength: 0)
                        Text("\(j.lo)°").font(Typo.number(16)).foregroundStyle(p.textMuted).frame(width: 40, alignment: .trailing)
                        Text("\(j.hi)°").font(Typo.number(16)).foregroundStyle(p.text).frame(width: 40, alignment: .trailing)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: Petite (1 × 1) et colonne (1 × 2)

    private var petite: some View {
        FormePetite {
            icone(w.icon, corps: 26).frame(height: 30)
            temperature(44)
            MotPetiteForme(phrase.isEmpty ? w.place : phrase, p.textMuted)
        }
    }

    private var colonne: some View {
        VStack(alignment: .leading, spacing: 0) {
            icone(w.icon, corps: 34).frame(height: 40)
            temperature(48)
            Text(phrase.isEmpty ? w.place : phrase).font(Typo.sans(15)).foregroundStyle(p.textMuted).lineLimit(2)
            ForEach(ResumeMeteo.heures(w, nombre: 4)) { h in
                HStack(spacing: 8) {
                    Text(ResumeMeteo.heure(h)).font(Typo.sans(15)).foregroundStyle(p.textMuted).lineLimit(1)
                    Spacer(minLength: 0)
                    icone(h.icon, corps: 17)
                    Text("\(h.temp)°").font(Typo.number(16)).foregroundStyle(p.text).frame(width: 36, alignment: .trailing)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: Briques

    private func temperature(_ corps: CGFloat) -> some View {
        ChiffresRuban(w.temp, police: Typo.number(corps)).foregroundStyle(p.text)
    }

    private func icone(_ nom: String, corps: CGFloat) -> some View { IconeMeteo(p: p, nom: nom, corps: corps) }
}

/// Le ciel en une icône. Le soleil et l'orage gardent la couleur dorée du thème, les nuages un gris, l'eau un bleu : les
/// couleurs du système (`.multicolor`) dessinent un nuage blanc, invisible sur la carte claire.
struct IconeMeteo: View {
    let p: Palette
    let nom: String
    let corps: CGFloat

    static let eau = Color(red: 0.36, green: 0.58, blue: 0.80)

    var body: some View {
        if nom.contains("sun.rain") || nom.contains("moon.rain") {
            // Trois couches : le nuage, l'astre, l'eau.
            Image(systemName: nom).font(.system(size: corps)).symbolRenderingMode(.palette).foregroundStyle(p.textDim, p.gold, Self.eau)
        } else {
            let (premiere, seconde) = teintes
            Image(systemName: nom).font(.system(size: corps)).symbolRenderingMode(.palette).foregroundStyle(premiere, seconde)
        }
    }

    private var teintes: (Color, Color) {
        let nuage = p.textDim
        if ["rain", "snow", "sleet", "drizzle"].contains(where: nom.contains) { return (nuage, Self.eau) }
        if nom.contains("cloud.sun") || nom.contains("cloud.moon") || nom.contains("bolt") { return (nuage, p.gold) }
        if nom.contains("cloud") { return (nuage, nuage) }
        return (p.gold, p.gold)
    }
}
