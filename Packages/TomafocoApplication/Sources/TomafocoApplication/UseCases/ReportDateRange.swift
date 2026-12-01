import Foundation

/// Período personalizado dos relatórios (RF-10.8): dois **dias** escolhidos pelo usuário viram o
/// intervalo usado pelo `ReportBuilder`. Puro — `calendar` injetado.
public enum ReportDateRange {

    /// Do início do dia `from` até o fim do dia `to` (inclusivo nos dois lados). Hora dos `Date`
    /// recebidos é ignorada; datas invertidas são trocadas, então nunca devolve intervalo vazio.
    ///
    /// O fim é o instante logo antes da meia-noite seguinte: `DateInterval.contains` inclui o
    /// `end`, e uma sessão começando exatamente às 00:00 do dia seguinte não pode entrar.
    public static func interval(from: Date, to: Date, calendar: Calendar) -> DateInterval {
        let first = calendar.startOfDay(for: min(from, to))
        let last = calendar.startOfDay(for: max(from, to))
        let afterLast = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
        return DateInterval(start: first, end: afterLast.addingTimeInterval(-0.001))
    }
}
