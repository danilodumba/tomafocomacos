import Foundation
import TomafocoApplication

/// Período dos relatórios (RF-10) — o mesmo nas janelas de tarefas e de projetos.
/// `custom` (RF-10.8) = "De … Até …" escolhidos na tela (`ReportCustomRangePicker`).
enum ReportPeriod: String, CaseIterable, Identifiable {
    case today = "Hoje"
    case week = "7 dias"
    case month = "30 dias"
    case all = "Tudo"
    case custom = "Período"

    var id: String { rawValue }

    /// Datas iniciais do período personalizado: do 1º dia do mês corrente até hoje.
    static func defaultCustomRange(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let today = calendar.startOfDay(for: now)
        return (calendar.dateInterval(of: .month, for: today)?.start ?? today, today)
    }

    /// Pontas em ordem — a tela já impede a inversão, mas o intervalo não depende disso.
    static func customRange(start: Date, end: Date) -> ClosedRange<Date> {
        min(start, end)...max(start, end)
    }

    /// Do início de (hoje − N + 1) até agora: "7 dias" = hoje + 6 anteriores completos;
    /// "Hoje" = do início de hoje até agora. `nil` = sem recorte ("Tudo").
    /// `custom`: dias inteiros de `customRange` (`ReportDateRange`); sem datas → sem recorte.
    func interval(now: Date, calendar: Calendar, customRange: ClosedRange<Date>? = nil) -> DateInterval? {
        let days: Int
        switch self {
        case .today: days = 1
        case .week: days = 7
        case .month: days = 30
        case .all: return nil
        case .custom:
            return customRange.map {
                ReportDateRange.interval(from: $0.lowerBound, to: $0.upperBound, calendar: calendar)
            }
        }
        let startOfToday = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: startOfToday) else {
            return nil
        }
        return DateInterval(start: start, end: now)
    }

    /// Texto do período para o PDF ("Últimos 7 dias", "Hoje", "Todo o histórico"; personalizado
    /// vira "1 de nov. de 2026 a 30 de nov. de 2026", ou uma data só quando é o mesmo dia).
    /// Datas em pt-BR fixo, como o resto do PDF.
    func printLabel(customRange: ClosedRange<Date>?, calendar: Calendar) -> String {
        switch self {
        case .today: return "Hoje"
        case .week: return "Últimos 7 dias"
        case .month: return "Últimos 30 dias"
        case .all: return "Todo o histórico"
        case .custom:
            guard let range = customRange else { return "Período personalizado" }
            let first = range.lowerBound.formatted(Self.printDateStyle)
            guard !calendar.isDate(range.lowerBound, inSameDayAs: range.upperBound) else { return first }
            return "\(first) a \(range.upperBound.formatted(Self.printDateStyle))"
        }
    }

    private static let printDateStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)
        .locale(Locale(identifier: "pt_BR"))
}
