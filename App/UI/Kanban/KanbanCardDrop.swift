import SwiftUI
import UniformTypeIdentifiers
import TomafocoDomain

/// Lugar apontado pelo arraste no quadro (FEAT-010). `placement` nulo = só a raia conta (Done, ou
/// critério de ordenação em que a posição não vale): destaca a coluna, sem linha de inserção.
struct KanbanDropTarget: Equatable {
    let laneID: UUID
    let placement: CardPlacement?
}

/// Estado do arraste que não precisa redesenhar a tela: posição dos cartões na coluna e o cartão
/// arrastado. Classe comum (não observável) de propósito — as posições mudam a cada quadro de
/// rolagem, e em `@State` redesenhariam o Kanban inteiro.
@MainActor
final class KanbanDragTracker {
    var draggedTaskID: UUID?
    /// Há um arraste sobre o quadro. O SwiftUI ainda chama `dropUpdated` **depois** do
    /// `performDrop`, sem `dropExited` em seguida: sem esta trava o destaque reacendia ao soltar
    /// e ficava preso na tela.
    var isTracking = false
    private var frames: [UUID: [UUID: CGRect]] = [:]

    func setFrames(_ laneFrames: [UUID: CGRect], lane laneID: UUID) {
        frames[laneID] = laneFrames
    }

    /// Antes do primeiro cartão cujo meio está abaixo do ponteiro; passou de todos, fim da raia.
    /// Metade de cima = antes, metade de baixo = depois — inclusive nos vãos e no cabeçalho.
    func placement(atY y: CGFloat, lane laneID: UUID) -> CardPlacement {
        let below = (frames[laneID] ?? [:]).filter { $0.value.midY > y }
        guard let next = below.min(by: { $0.value.midY < $1.value.midY }) else { return .end }
        return .before(next.key)
    }
}

/// Posição dos cartões da coluna. A `LazyVStack` só publica os que estão montados, então cartão
/// fora da tela não deixa posição velha para trás.
struct KanbanCardFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Alvo de soltura de uma coluna. `DropDelegate` em vez de `dropDestination`: só ele informa a
/// posição do ponteiro **durante** o arraste, necessária para a linha de inserção.
struct KanbanLaneDropDelegate: DropDelegate {
    static let types: [UTType] = [.utf8PlainText]

    let lane: KanbanLane
    let viewModel: KanbanViewModel
    let tracker: KanbanDragTracker
    @Binding var target: KanbanDropTarget?

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Self.types) }

    func dropEntered(info: DropInfo) {
        tracker.isTracking = true
        updateTarget(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updateTarget(info)
        return nil
    }

    // Ao passar de uma coluna para outra, a nova pode avisar a entrada antes de a antiga avisar a
    // saída — só limpa se o destaque ainda é o desta.
    func dropExited(info: DropInfo) {
        if target?.laneID == lane.id { target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let placement = tracker.placement(atY: info.location.y, lane: lane.id)
        tracker.isTracking = false
        tracker.draggedTaskID = nil
        target = nil
        guard !viewModel.isMutatingTask,
              let provider = info.itemProviders(for: Self.types).first else { return false }
        let lane = lane
        let viewModel = viewModel
        _ = provider.loadObject(ofClass: String.self) { payload, _ in
            guard let payload else { return }
            Task { @MainActor in viewModel.handleDrop(payload, on: lane, at: placement) }
        }
        return true
    }

    private func updateTarget(_ info: DropInfo) {
        guard tracker.isTracking else { return }
        let usesPosition = viewModel.dropUsesPosition(taskID: tracker.draggedTaskID, on: lane)
        let next = KanbanDropTarget(
            laneID: lane.id,
            placement: usesPosition ? tracker.placement(atY: info.location.y, lane: lane.id) : nil)
        if next != target { target = next }
    }
}

/// Linha que mostra onde o cartão vai entrar.
struct KanbanInsertionLine: View {
    var body: some View {
        Capsule()
            .fill(Brand.cyan)
            .frame(height: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
