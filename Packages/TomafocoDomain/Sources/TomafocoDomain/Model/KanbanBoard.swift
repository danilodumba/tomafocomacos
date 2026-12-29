import Foundation

/// Quadro Kanban (FEAT-005): raias + configuração do quadro, gravados juntos. Desde a FEAT-008
/// há vários quadros, cada um com `id`, nome, raias, prazo da Done e escopo próprios.
///
/// Invariantes garantidas por `init`/decode e preservadas pelos mutadores: **exatamente uma**
/// raia Done, sempre a última, e pelo menos uma raia aberta antes dela; nome nunca vazio.
/// Arquivo editado à mão ou corrompido é reparado em vez de derrubar o quadro.
public struct KanbanBoard: Equatable, Codable, Sendable, Identifiable {
    public static let defaultDoneRetentionDays = 7
    public static let doneRetentionRange = 1...90
    public static let defaultName = "Kanban"

    public let id: UUID
    public private(set) var name: String
    public private(set) var lanes: [KanbanLane]
    /// Por quantos dias de calendário uma tarefa concluída continua visível na raia Done
    /// (1 = só as concluídas hoje). Sempre dentro de `doneRetentionRange`.
    public var doneRetentionDays: Int {
        didSet { doneRetentionDays = Self.clampRetention(doneRetentionDays) }
    }
    /// Recorte por tag (FEAT-005).
    public var taskScope: TaskScope
    /// Recorte por projeto (FEAT-008), combinado com `taskScope` por E.
    public var projectScope: ProjectFilter

    /// `makeID` gera o `id` quando ele não vem e as raias que faltarem no reparo. Injetado como
    /// todo ID do projeto; o default existe para o decode, que não tem Composition Root.
    public init(
        id: UUID? = nil,
        name: String = KanbanBoard.defaultName,
        lanes: [KanbanLane],
        doneRetentionDays: Int = KanbanBoard.defaultDoneRetentionDays,
        taskScope: TaskScope = .all,
        projectScope: ProjectFilter = .all,
        makeID: () -> UUID = { UUID() }
    ) {
        self.id = id ?? makeID()
        self.name = (try? Self.validName(name)) ?? Self.defaultName
        self.lanes = Self.repaired(lanes, makeID: makeID)
        self.doneRetentionDays = Self.clampRetention(doneRetentionDays)
        self.taskScope = taskScope
        self.projectScope = projectScope
    }

    /// Quadro inicial: A fazer · Em andamento · Concluído.
    public static func makeDefault(name: String = KanbanBoard.defaultName, makeID: () -> UUID) -> KanbanBoard {
        let id = makeID()
        return KanbanBoard(id: id, name: name, lanes: [
            KanbanLane(id: makeID(), title: "A fazer"),
            KanbanLane(id: makeID(), title: "Em andamento"),
            KanbanLane(id: makeID(), title: "Concluído", isDone: true),
        ])
    }

    /// Renomeia o quadro (trim). Unicidade entre quadros é regra do use case.
    public mutating func rename(to name: String) throws {
        self.name = try Self.validName(name)
    }

    /// Nome limpo (trim); vazio lança `emptyBoardName`.
    public static func validName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyBoardName }
        return trimmed
    }

    public var openLanes: [KanbanLane] { lanes.filter { !$0.isDone } }
    // As invariantes garantem que existem; `lanes` nunca fica vazio.
    public var doneLane: KanbanLane { lanes[lanes.count - 1] }
    public var firstOpenLane: KanbanLane { lanes[0] }

    public func lane(id: UUID) -> KanbanLane? { lanes.first { $0.id == id } }

    // MARK: - Onde a tarefa aparece

    /// Raia derivada da tarefa — a conclusão manda, não o `laneID`:
    /// concluída → Done; aberta com `laneID` de raia aberta → ela; senão → primeira raia.
    /// Assim lista e quadro nunca divergem.
    public func lane(for task: FocusTask) -> KanbanLane {
        if task.isCompleted { return doneLane }
        for laneID in task.laneIDs {
            if let lane = lane(id: laneID), !lane.isDone { return lane }
        }
        return firstOpenLane
    }

    /// Tarefa entra neste quadro: escopo por tag **e** escopo por projeto. A subtarefa tem sempre
    /// o projeto do pai (FEAT-006).
    /// **Tag sem herança (2026-11-30):** cada cartão é julgado pelas **próprias** tags — subtarefa
    /// sem uma das tags marcadas fica fora do quadro mesmo com o pai dentro. (Até então a filha
    /// herdava o escopo do pai; o seletor do foco continua herdando — `TaskScope.includes(_:in:)`.)
    public func includes(_ task: FocusTask) -> Bool {
        projectScope.matches(task) && taskScope.includes(task)
    }

    /// Concluída dentro do prazo da raia Done, contado em dias de calendário:
    /// `completedAt >= início de hoje − (N − 1) dias`.
    public func showsInDone(_ task: FocusTask, now: Date, calendar: Calendar) -> Bool {
        guard let completedAt = task.completedAt else { return false }
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(doneRetentionDays - 1), to: today) ?? today
        return completedAt >= start
    }

    /// Colunas do quadro, na ordem das raias: aplica o escopo (tag + projeto) e o prazo da Done.
    /// A ordem das tarefas dentro de cada coluna é da UI (critério da lista ou, no Manual,
    /// `KanbanLane.ordered(_:)`).
    /// Subtarefa é julgada pelas próprias tags, como qualquer cartão (`includes(_:)`).
    public func columns(for tasks: [FocusTask], now: Date, calendar: Calendar) -> [KanbanColumn] {
        var byLane: [UUID: [FocusTask]] = [:]
        for task in tasks where includes(task) {
            if task.isCompleted && !showsInDone(task, now: now, calendar: calendar) { continue }
            byLane[lane(for: task).id, default: []].append(task)
        }
        return lanes.map { KanbanColumn(lane: $0, tasks: byLane[$0.id] ?? []) }
    }

    // MARK: - Ordem manual dos cartões (FEAT-010)

    /// Põe o cartão na posição pedida da raia aberta e o tira da ordem das outras. `tasks` são
    /// todas as tarefas: a ordem gravada passa a ter exatamente os cartões abertos da raia,
    /// inclusive os que um filtro esconde. Raia inexistente ou Done é no-op.
    public mutating func placeCard(_ id: UUID, at placement: CardPlacement, inLane laneID: UUID,
                                   among tasks: [FocusTask]) {
        guard let idx = lanes.firstIndex(where: { $0.id == laneID && !$0.isDone }) else { return }
        let cards = tasks.filter { !$0.isCompleted && includes($0) && lane(for: $0).id == laneID }
        let current = lanes[idx].ordered(cards).map(\.id)
        forgetCard(id, exceptInLane: laneID)
        lanes[idx].cardOrder = placement.inserting(id, into: current)
    }

    /// Tira o cartão da ordem das raias, menos a indicada: ao voltar para uma delas ele entra no
    /// topo, e não num lugar antigo.
    public mutating func forgetCard(_ id: UUID, exceptInLane laneID: UUID) {
        for idx in lanes.indices where lanes[idx].id != laneID {
            lanes[idx].cardOrder.removeAll { $0 == id }
        }
    }

    /// Grava a ordem inteira de uma raia aberta (ponto de partida do Manual).
    public mutating func setCardOrder(_ ids: [UUID], inLane laneID: UUID) {
        guard let idx = lanes.firstIndex(where: { $0.id == laneID && !$0.isDone }) else { return }
        lanes[idx].cardOrder = ids
    }

    // MARK: - Raias

    /// Nova raia aberta, logo antes da Done.
    @discardableResult
    public mutating func addLane(id: UUID, title: String) throws -> KanbanLane {
        let lane = KanbanLane(id: id, title: try Self.validTitle(title))
        lanes.insert(lane, at: lanes.count - 1)
        return lane
    }

    /// Renomeia qualquer raia, inclusive a Done. Raia inexistente é no-op.
    public mutating func renameLane(id: UUID, title: String) throws {
        let valid = try Self.validTitle(title)
        guard let idx = lanes.firstIndex(where: { $0.id == id }) else { return }
        lanes[idx].title = valid
    }

    /// Reposiciona uma raia aberta entre as abertas (índice limitado à faixa). A Done não se move.
    public mutating func moveOpenLane(id: UUID, to index: Int) {
        var open = openLanes
        guard let from = open.firstIndex(where: { $0.id == id }) else { return }
        let lane = open.remove(at: from)
        open.insert(lane, at: min(max(index, 0), open.count))
        lanes = open + [doneLane]
    }

    /// Remove uma raia aberta e a devolve. A Done e a última aberta não saem.
    /// Raia inexistente devolve `nil`.
    @discardableResult
    public mutating func removeLane(id: UUID) throws -> KanbanLane? {
        guard let lane = lane(id: id) else { return nil }
        if lane.isDone { throw DomainError.cannotDeleteDoneLane }
        guard openLanes.count > 1 else { throw DomainError.cannotDeleteLastOpenLane }
        lanes.removeAll { $0.id == id }
        return lane
    }

    // MARK: - Invariantes

    private static func validTitle(_ title: String) throws -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainError.emptyLaneTitle }
        return trimmed
    }

    private static func clampRetention(_ days: Int) -> Int {
        min(max(days, doneRetentionRange.lowerBound), doneRetentionRange.upperBound)
    }

    /// Repara uma lista de raias qualquer: título vazio ganha nome, Done extra vira aberta
    /// (mesmo `id`, então tarefas que apontavam para ela continuam lá), falta de aberta ou de
    /// Done cria a raia que falta, e a Done vai para o fim.
    private static func repaired(_ lanes: [KanbanLane], makeID: () -> UUID) -> [KanbanLane] {
        var open: [KanbanLane] = []
        var done: KanbanLane?
        for lane in lanes {
            let title = lane.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if lane.isDone && done == nil {
                done = KanbanLane(id: lane.id, title: title.isEmpty ? "Concluído" : title, isDone: true)
            } else {
                open.append(KanbanLane(id: lane.id, title: title.isEmpty ? "Sem nome" : title,
                                       cardOrder: lane.cardOrder))
            }
        }
        if open.isEmpty { open.append(KanbanLane(id: makeID(), title: "A fazer")) }
        return open + [done ?? KanbanLane(id: makeID(), title: "Concluído", isDone: true)]
    }

    // Decode manual: arquivo de versão anterior sem a config do quadro abre com os padrões, e
    // valor fora da faixa é limitado em vez de lançar (lançar descartaria o quadro inteiro).
    // Raia malformada (ex.: `id` inválido num arquivo editado à mão) é descartada sozinha —
    // `repaired` completa o que faltar; o resto do arquivo sobrevive.
    // Quadro gravado antes da FEAT-008 não tem `id`, `name` nem `projectScope`: ganha id novo,
    // nome "Kanban" e escopo "todos os projetos".
    private enum CodingKeys: String, CodingKey {
        case id, name, lanes, doneRetentionDays, taskScope, projectScope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lanes = try c.decodeIfPresent([LenientLane].self, forKey: .lanes) ?? []
        self.init(
            id: try? c.decodeIfPresent(UUID.self, forKey: .id),
            name: (try? c.decodeIfPresent(String.self, forKey: .name)) ?? Self.defaultName,
            lanes: lanes.compactMap(\.lane),
            doneRetentionDays: try c.decodeIfPresent(Int.self, forKey: .doneRetentionDays)
                ?? Self.defaultDoneRetentionDays,
            taskScope: try c.decodeIfPresent(TaskScope.self, forKey: .taskScope) ?? .all,
            projectScope: try c.decodeIfPresent(ProjectFilter.self, forKey: .projectScope) ?? .all
        )
    }
}

/// Raia que decodifica como `nil` em vez de lançar — uma entrada quebrada não derruba o quadro.
private struct LenientLane: Decodable {
    let lane: KanbanLane?
    init(from decoder: Decoder) throws {
        lane = try? KanbanLane(from: decoder)
    }
}

// MARK: - Posição da tarefa nos quadros (FEAT-008)

extension FocusTask {
    /// Raia gravada na tarefa para este quadro (aberta ou Done), se houver.
    public func storedLaneID(in board: KanbanBoard) -> UUID? {
        laneIDs.first { board.lane(id: $0) != nil }
    }

    /// Põe a tarefa na raia `laneID` deste quadro: tira as raias deste quadro e acrescenta a
    /// nova. As posições nos outros quadros ficam intactas.
    public mutating func place(inLane laneID: UUID, of board: KanbanBoard) {
        removeLanes(of: board)
        laneIDs.append(laneID)
    }

    /// Tira da tarefa as raias deste quadro (quadro apagado) — volta à 1ª raia se ele voltar.
    public mutating func removeLanes(of board: KanbanBoard) {
        laneIDs.removeAll { board.lane(id: $0) != nil }
    }
}

/// Uma coluna pronta para exibir: a raia e as tarefas que caem nela.
public struct KanbanColumn: Equatable, Sendable, Identifiable {
    public let lane: KanbanLane
    public let tasks: [FocusTask]

    public var id: UUID { lane.id }

    public init(lane: KanbanLane, tasks: [FocusTask]) {
        self.lane = lane
        self.tasks = tasks
    }
}
