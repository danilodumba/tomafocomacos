import SwiftUI

/// "De … Até …" do período personalizado (RF-10.8), usado nos relatórios de tarefas e de
/// projetos. Cada data limita a outra, então o intervalo nunca fica invertido; o recorte é por
/// dias inteiros (`ReportDateRange`).
struct ReportCustomRangePicker: View {
    @Binding var start: Date
    @Binding var end: Date

    var body: some View {
        HStack(spacing: 16) {
            DatePicker("De", selection: $start, in: ...end, displayedComponents: .date)
            DatePicker("Até", selection: $end, in: start..., displayedComponents: .date)
            Spacer()
        }
        .datePickerStyle(.field)
        .fixedSize(horizontal: false, vertical: true)
    }
}
