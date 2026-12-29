import Foundation

/// Raia (coluna) do quadro Kanban (FEAT-005). Exatamente uma raia do quadro é a Done
/// (`isDone`): soltar uma tarefa nela conclui a tarefa.
public struct KanbanLane: Equatable, Codable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public let isDone: Bool
    /// Ordem manual dos cartões (FEAT-010), por id de tarefa. Pode ter ids de tarefas que já
    /// saíram da raia (são ignorados e somem na próxima reordenação) e não ter os das que
    /// chegaram depois (`ordered(_:)` as põe no topo). Vazia na Done, que segue a conclusão.
    public internal(set) var cardOrder: [UUID]

    public init(id: UUID, title: String, isDone: Bool = false, cardOrder: [UUID] = []) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.cardOrder = cardOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, isDone, cardOrder
    }

    // Decode manual: quadro gravado antes da FEAT-010 não tem `cardOrder`. Lançar aqui faria o
    // quadro descartar a raia, então ordem ausente ou ilegível vira "sem ordem manual".
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            title: try c.decode(String.self, forKey: .title),
            isDone: try c.decode(Bool.self, forKey: .isDone),
            cardOrder: (try? c.decodeIfPresent([UUID].self, forKey: .cardOrder)) ?? []
        )
    }

    /// Tarefas na ordem manual da raia. As que ainda não têm posição (novas, duplicadas, clone da
    /// diária, vindas de outra raia sem posição) ficam no topo, mais recentes primeiro.
    public func ordered(_ tasks: [FocusTask]) -> [FocusTask] {
        let position = Dictionary(cardOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return tasks.sorted { a, b in
            switch (position[a.id], position[b.id]) {
            case let (x?, y?): return x < y
            case (nil, _?): return true
            case (_?, nil): return false
            case (nil, nil): return a.createdAt > b.createdAt
            }
        }
    }
}
