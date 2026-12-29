import Foundation
import TomafocoDomain
import TomafocoApplication

/// ViewModel de UMA janela Kanban (FEAT-005; uma por quadro desde a FEAT-008): colunas
/// filtradas/ordenadas, movimentação entre raias, criação rápida e troca/criação de quadro.
/// Configuração do quadro (raias, dias no Done, escopo) fica nas Configurações › Kanban
/// (`KanbanSettingsViewModel`).
@MainActor
final class KanbanViewModel: ObservableObject, TaskRowActionRunning, ProjectsHosting, MinuteClockHosting {

    /// Quadro desta janela. `nil` só até a primeira leitura de uma janela aberta sem valor.
    @Published private(set) var boardID: UUID?
    @Published private(set) var board: KanbanBoard?
    /// Todos os quadros — seletor da barra.
    @Published private(set) var boards: [KanbanBoard] = []
    /// Alerta "Novo quadro…" — `nil` = fechado.
    @Published var newBoardName: String?
    @Published private(set) var tasks: [FocusTask] = []
    @Published private(set) var knownTags: [String] = []

    // Filtros da barra — recorte da sessão, independentes dos da lista (não persistidos).
    @Published var searchText = ""
    @Published var tagFilter: String?
    @Published var dueFilter: TaskDueFilter = .all
    /// Recorte por projeto (FEAT-006). Com um projeto filtrado, a tarefa criada aqui nasce nele.
    @Published var projectFilter: ProjectFilter = .all
    /// Projetos da tela (FEAT-006) — ver `ProjectsHosting`.
    @Published var projectCatalog = ProjectCatalog()
    /// Sheet de cadastro de projetos (FEAT-006) — `nil` = fechado.
    @Published var projectsSheet: ProjectsViewModel?
    /// Persistida, separada da ordenação da lista.
    @Published var sortOrder: TaskSortOrder = .createdAt {
        didSet { defaults.set(sortOrder.rawValue, forKey: Self.sortOrderKey) }
    }

    @Published var newTitle = ""
    /// Tag da nova tarefa. Com escopo por tag, já vem com a 1ª tag do escopo — senão a tarefa
    /// nasceria fora do quadro e sumiria ao criar.
    @Published var newTag: String?

    @Published var editor: TaskEditorViewModel?
    @Published var feedback: String?
    @Published var busyTaskIDs: Set<UUID> = []
    /// "Agora" do quadro (FEAT-006, H3): mesmo papel do `TasksViewModel.now`.
    @Published var now = Date()
    let clock = MinuteClock()

    private let useCase: ManageKanbanUseCase
    private let manageTasks: ManageTasksUseCase
    let manageProjects: ManageProjectsUseCase
    /// Documentos dos projetos (FEAT-009) — para o cadastro de projetos aberto daqui.
    let manageProjectDocuments: ManageProjectDocumentsUseCase
    private let defaults: UserDefaults
    /// Avisa que as tarefas mudaram por aqui — a lista e o seletor do timer recarregam.
    private let onTasksChanged: () -> Void
    private static let sortOrderKey = "kanbanSortOrder"

    init(boardID: UUID?, useCase: ManageKanbanUseCase, manageTasks: ManageTasksUseCase,
         manageProjects: ManageProjectsUseCase, manageProjectDocuments: ManageProjectDocumentsUseCase,
         defaults: UserDefaults = .standard, onTasksChanged: @escaping () -> Void) {
        self.boardID = boardID
        self.useCase = useCase
        self.manageTasks = manageTasks
        self.manageProjects = manageProjects
        self.manageProjectDocuments = manageProjectDocuments
        self.defaults = defaults
        self.onTasksChanged = onTasksChanged
        sortOrder = TaskSortOrder.stored(in: defaults, key: Self.sortOrderKey)
        // Sem `refresh()` aqui: a primeira leitura fica para o `onAppear` (`didAppear`).
    }

    /// A janela está na tela. Fora dela o relay não manda `refresh()` (leitura de disco à toa
    /// a cada mudança na lista); ao reaparecer, relê tudo.
    private(set) var isPresented = false

    func didAppear() {
        isPresented = true
        refresh()
        if let boardID { KanbanLastBoard.save(boardID, defaults: defaults) }
        startMinuteClock()
    }

    func didDisappear() {
        isPresented = false
        stopMinuteClock()
    }

    /// Só relê (quadros, tarefas, tags). Chamado pelas outras janelas quando a mudança veio delas.
    /// Quadro desta janela apagado em outro lugar → mostra o último usado (ou o primeiro) e avisa.
    func refresh() {
        resetNow()
        do {
            boards = try useCase.boards()
            if let current = boards.first(where: { $0.id == boardID }) {
                board = current
            } else {
                let fallback = boards.first { $0.id == KanbanLastBoard.load(defaults: defaults) } ?? boards.first
                if boardID != nil, let fallback {
                    feedback = "O quadro desta janela foi apagado — mostrando \"\(fallback.name)\"."
                }
                board = fallback
                boardID = fallback?.id
            }
        } catch {
            feedback = "Não foi possível abrir o quadro: \(error.localizedDescription)"
        }
        tasks = (try? manageTasks.allTasks()) ?? []
        knownTags = (try? manageTasks.allTags()) ?? []
        reloadProjects()

        let options = tagFilterOptions
        if let tag = tagFilter, !options.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            tagFilter = nil
        }
        if let tag = newTag, !options.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            newTag = nil
        }
        if newTag == nil, case .tags(let selected)? = board?.taskScope { newTag = selected.first }
        // Quadro com escopo de projeto (FEAT-008): o filtro da barra não se aplica — contradizer o
        // escopo esvaziaria o quadro, e a tarefa criada nasceria fora dele.
        if let scope = board?.projectScope, scope != .all, projectFilter != .all {
            projectFilter = .all
        }
        if let editor, !tasks.contains(where: { $0.id == editor.task.id }) { self.editor = nil }
    }

    /// Relê e avisa as outras telas — depois de toda mudança feita aqui.
    func reload() {
        refresh()
        onTasksChanged()
    }

    // MARK: - Quadros (FEAT-008)

    /// Troca o quadro desta janela. Filtros da barra continuam, menos os que não fazem sentido
    /// no quadro novo (o `refresh` limpa tag fora do escopo).
    func selectBoard(_ id: UUID) {
        guard id != boardID else { return }
        feedback = nil
        boardID = id
        newTag = nil
        KanbanLastBoard.save(id, defaults: defaults)
        refresh()
    }

    func beginCreatingBoard() {
        feedback = nil
        newBoardName = ""
    }

    /// Cria o quadro e já o mostra nesta janela.
    func createBoard() {
        guard let name = newBoardName else { return }
        newBoardName = nil
        do {
            let created = try useCase.createBoard(name: name)
            boardID = created.id
            newTag = nil
            KanbanLastBoard.save(created.id, defaults: defaults)
            reload()
        } catch DomainError.emptyBoardName {
            feedback = "Informe um nome para o quadro."
        } catch DomainError.duplicateBoardName(let name) {
            feedback = "Já existe um quadro chamado \"\(name)\"."
        } catch {
            feedback = "Não foi possível criar o quadro: \(error.localizedDescription)"
        }
    }

    /// Projeto do escopo do quadro, para o título e o aviso de quadro vazio.
    var scopeProject: Project? {
        guard case .project(let id)? = board?.projectScope else { return nil }
        return projects.first { $0.id == id }
    }

    // MARK: - Exibição

    /// Colunas na ordem das raias: escopo + prazo da Done (Domain), filtros da barra e ordenação.
    /// Na Done, concluídas mais recentes primeiro (vencimento/prioridade não dizem nada ali).
    var columns: [KanbanColumn] {
        guard let board else { return [] }
        let filter = TaskFilter(searchText: searchText, tag: tagFilter, due: dueFilter, project: projectFilter)
        // Subtarefa (FEAT-003) passa na busca/prioridade se ela ou o pai passa; a tag é só a dela.
        let visible = tasks.filter {
            filter.matchesCard($0, parent: TaskTree.parent(of: $0, in: tasks), now: now, calendar: .current)
        }
        return board.columns(for: visible, now: now, calendar: .current).map { column in
            let sorted = column.lane.isDone
                ? column.tasks.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
                : arranged(column)
            return KanbanColumn(lane: column.lane, tasks: sorted)
        }
    }

    /// Cartões de uma raia aberta no critério atual.
    private func arranged(_ column: KanbanColumn) -> [FocusTask] {
        sortOrder == .manual
            ? column.lane.ordered(column.tasks)
            : column.tasks.sorted(by: sortOrder.areInIncreasingOrder)
    }

    /// Tags oferecidas no filtro e na criação: as do escopo, ou todas no modo "todas as tarefas".
    var tagFilterOptions: [String] {
        guard case .tags(let selected)? = board?.taskScope else { return knownTags }
        return selected
    }

    /// Filtro de projeto da barra só faz sentido em quadro de todos os projetos (FEAT-008).
    var showsProjectFilter: Bool { board?.projectScope == .all }

    var scopeIsByTag: Bool {
        if case .tags? = board?.taskScope { return true }
        return false
    }

    /// Escopo por tag sem nenhuma tag marcada — quadro vazio de propósito, a UI explica.
    var scopeHasNoTags: Bool { board?.taskScope == .tags([]) }

    var hasActiveFilters: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty || tagFilter != nil || dueFilter != .all
            || projectFilter != .all
    }

    // MARK: - Subtarefas (FEAT-003)

    /// Título do pai para o chip "↳ Pai" no cartão da subtarefa.
    func parentTitle(of task: FocusTask) -> String? {
        TaskTree.parent(of: task, in: tasks)?.title
    }

    func subtaskProgress(of task: FocusTask) -> (done: Int, total: Int) {
        TaskTree.progress(of: task.id, in: tasks)
    }

    // MARK: - Movimentação

    /// Move pelo menu "Mover para" ou pelo arraste. Mesma raia é no-op (sem histórico).
    /// `placement` só vem do arraste no critério Manual (FEAT-010).
    func move(_ task: FocusTask, to lane: KanbanLane, at placement: CardPlacement? = nil) {
        guard let board, board.lane(for: task).id != lane.id else { return }
        runRowAction(task.id) {
            let outcome = try await self.useCase.moveTask(id: task.id, toLane: lane.id, in: board.id,
                                                          at: placement)
            self.reload()
            // Diária (FEAT-004): o cartão vai para a Done e um clone aparece na 1ª raia. O aviso
            // que existia aqui foi removido a pedido do usuário (2026-10-27) — o clone na 1ª raia
            // já é visível por si.
            if outcome == .failed {
                self.feedback = "Tarefa movida aqui, mas não foi possível refletir no Lembretes"
                    + " (lembrete apagado ou acesso negado em Ajustes › Privacidade › Lembretes)."
            }
        } onError: { error in
            "Não foi possível mover: \(error.localizedDescription)"
        }
    }

    /// Soltar na coluna. O payload é texto: o arraste pode vir de fora do app, então só um
    /// UUID de tarefa existente conta — o resto é ignorado. Com outra movimentação em curso (ou
    /// no cooldown) o drop não faz nada.
    ///
    /// Na mesma raia, reordena (FEAT-010) — e passa para o critério Manual. Em outra, move; a
    /// posição só vale no Manual, porque nos outros critérios o cartão iria para o lugar dele.
    func handleDrop(_ payload: String, on lane: KanbanLane, at placement: CardPlacement) {
        guard !isMutatingTask, let board, let id = UUID(uuidString: payload),
              let task = tasks.first(where: { $0.id == id }) else { return }
        if board.lane(for: task).id == lane.id {
            reorder(task, to: placement)
        } else {
            let usesPosition = sortOrder == .manual && !lane.isDone
            move(task, to: lane, at: usesPosition ? anchored(placement, of: id, in: lane.id) : nil)
        }
    }

    /// O arraste deste cartão sobre a raia tem posição? Sem isso a linha de inserção prometeria
    /// um lugar que o critério atual não respeita. `nil` = arraste de fora do quadro.
    func dropUsesPosition(taskID: UUID?, on lane: KanbanLane) -> Bool {
        guard !lane.isDone else { return false }
        if sortOrder == .manual { return true }
        guard let board, let task = tasks.first(where: { $0.id == taskID }) else { return false }
        return board.lane(for: task).id == lane.id
    }

    // MARK: - Ordem manual (FEAT-010)

    /// Reposiciona o cartão na raia em que está. Vindo de outro critério, passa para o Manual a
    /// partir da ordem que está na tela. Soltar no mesmo lugar não faz nada (nem troca o critério).
    func reorder(_ task: FocusTask, to placement: CardPlacement) {
        guard !isMutatingTask, let board, !task.isCompleted, board.includes(task) else { return }
        let laneID = board.lane(for: task).id
        let placement = anchored(placement, of: task.id, in: laneID)
        let visible = visibleIDs(in: laneID)
        guard placement.inserting(task.id, into: visible) != visible else { return }

        feedback = nil
        do {
            try useCase.reorderCard(id: task.id, to: placement, in: board.id,
                                    startingFrom: sortOrder == .manual ? [:] : unfilteredOrder(of: board))
            if sortOrder != .manual { sortOrder = .manual }
            reload()
        } catch {
            feedback = "Não foi possível reordenar: \(error.localizedDescription)"
        }
    }

    private func visibleIDs(in laneID: UUID) -> [UUID] {
        columns.first { $0.lane.id == laneID }?.tasks.map(\.id) ?? []
    }

    /// "Fim da raia" vira "depois do último cartão visível": com filtro, os escondidos que vêm
    /// depois dele continuam depois.
    private func anchored(_ placement: CardPlacement, of id: UUID, in laneID: UUID) -> CardPlacement {
        guard placement == .end, let last = visibleIDs(in: laneID).last(where: { $0 != id }) else { return placement }
        return .after(last)
    }

    /// Ordem atual de cada raia aberta sem os filtros da barra — os cartões escondidos entram
    /// no lugar que teriam na tela.
    private func unfilteredOrder(of board: KanbanBoard) -> [UUID: [UUID]] {
        let open = board.columns(for: tasks, now: now, calendar: .current).filter { !$0.lane.isDone }
        return Dictionary(uniqueKeysWithValues: open.map { ($0.lane.id, arranged($0).map(\.id)) })
    }

    // MARK: - Criação e edição

    /// Criar pelo quadro só faz sentido se a tarefa nova for aparecer nele: com escopo por tag
    /// ela precisa nascer com uma tag do escopo.
    var canAddTask: Bool {
        guard !newTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        guard scopeIsByTag else { return true }
        return newTag.map { tag in tagFilterOptions.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } } ?? false
    }

    /// Cria na primeira raia, com a tag escolhida (a do escopo, por padrão).
    func addTask() {
        feedback = nil
        guard canAddTask else {
            if scopeIsByTag && !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                feedback = scopeHasNoTags
                    ? "Nenhuma tag selecionada — ajuste em Configurações › Kanban antes de criar pelo quadro."
                    : "Escolha uma tag do quadro para a nova tarefa."
            }
            return
        }
        do {
            // Nasce no projeto filtrado na barra ou, sem filtro, no projeto do escopo do quadro
            // (FEAT-008) — senão sumiria do quadro ao criar.
            try manageTasks.addTask(title: newTitle, tags: newTag.map { [$0] } ?? [],
                                    projectID: projectFilter.projectIDForNewTask
                                        ?? board?.projectScope.projectIDForNewTask)
            newTitle = ""
            reload()
        } catch DomainError.emptyTaskTitle {
            feedback = "Informe um título para a tarefa."
        } catch DomainError.duplicateEntry(let title) {
            feedback = "Já existe uma tarefa ativa chamada \"\(title)\"."
        } catch DomainError.projectNotFound {
            feedback = "O projeto filtrado foi apagado."
            refresh()
        } catch {
            feedback = "Não foi possível salvar: \(error.localizedDescription)"
        }
    }

    func beginEditing(_ task: FocusTask) {
        feedback = nil
        editor = TaskEditorViewModel(
            task: task, knownTags: knownTags, projects: projects, now: nowProvider, useCase: manageTasks,
            onChanged: { [weak self] in
                guard let self else { return }
                self.reload()
                // Tirar a tag ou o projeto do escopo pelo formulário faz o cartão sumir — avisar
                // o porquê. Vale também para subtarefa (tag é só a do cartão).
                if let board = self.board, let saved = self.tasks.first(where: { $0.id == task.id }),
                   !board.includes(saved) {
                    self.feedback = "\"\(saved.title)\" saiu do quadro (fora do escopo de tag ou projeto)."
                }
            },
            onClose: { [weak self] in self?.editor = nil },
            onOpenTask: { [weak self] other in self?.beginEditing(other) })
    }

    /// Duplica pelo menu do cartão (RF-09.19): a cópia nasce nas mesmas raias, ao lado da original.
    func duplicate(_ task: FocusTask) {
        feedback = nil
        do {
            guard let copy = try manageTasks.duplicateTask(id: task.id) else { return }
            reload()
            feedback = "Duplicada como \"\(copy.displayTitle)\"."
        } catch {
            feedback = "Não foi possível duplicar: \(error.localizedDescription)"
        }
    }

    /// Repetição pelo menu de contexto do cartão (RF-09.21).
    func setRecurrence(_ task: FocusTask, _ recurrence: TaskRecurrence?) {
        feedback = nil
        do {
            try manageTasks.setRecurrence(id: task.id, recurrence)
            reload()
        } catch {
            feedback = "Não foi possível alterar a repetição: \(error.localizedDescription)"
        }
    }

    /// Liga/desliga "Urgente" pelo menu de contexto do cartão (RF-09.13).
    func setUrgent(_ task: FocusTask, _ isUrgent: Bool) {
        feedback = nil
        do {
            try manageTasks.setUrgent(id: task.id, isUrgent)
            reload()
        } catch {
            feedback = "Não foi possível alterar a urgência: \(error.localizedDescription)"
        }
    }
}
