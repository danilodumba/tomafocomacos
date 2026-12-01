import Foundation
import TomafocoDomain

/// Recorte de tarefas usado pela lista e pelo quadro Kanban (FEAT-005): busca por título,
/// tag, prioridade e vencimento. Puro — a mesma semântica nas duas janelas, cada uma com o
/// seu estado de filtro.
public struct TaskFilter: Equatable, Sendable {
    public var searchText: String
    public var tag: String?
    public var priority: TaskPriority?
    public var due: TaskDueFilter
    /// Projeto (FEAT-006). Passa entre pai e filha como busca/tag — mas subtarefa tem sempre o
    /// projeto do pai, então na prática tanto faz.
    public var project: ProjectFilter

    public init(searchText: String = "", tag: String? = nil, priority: TaskPriority? = nil,
                due: TaskDueFilter = .all, project: ProjectFilter = .all) {
        self.searchText = searchText
        self.tag = tag
        self.priority = priority
        self.due = due
        self.project = project
    }

    /// Título contém a busca (sem caixa/acento do locale), tag igual sem caixa, prioridade
    /// exata, projeto e vencimento conforme `TaskDueFilter`. Critério vazio não filtra.
    public func matches(_ task: FocusTask, now: Date, calendar: Calendar) -> Bool {
        matcher(now: now, calendar: calendar)(task)
    }

    public func apply(_ tasks: [FocusTask], now: Date, calendar: Calendar) -> [FocusTask] {
        tasks.filter(matcher(now: now, calendar: calendar))
    }

    /// Recorte da lista aninhada (FEAT-003): a tarefa de topo entra se ela **ou alguma
    /// subtarefa** casa — achar a tarefa pelo passo. Subtarefa sozinha não vira linha de topo.
    public func matchesTree(_ task: FocusTask, children: [FocusTask], now: Date, calendar: Calendar) -> Bool {
        let matches = matcher(now: now, calendar: calendar)
        return matches(task) || children.contains(where: matches)
    }

    /// Cartão do quadro (FEAT-003): subtarefa passa na busca/prioridade/projeto se ela ou o pai
    /// passa. **Tag (2026-11-30) é só a do próprio cartão:** filtrar por uma tag mostra apenas
    /// cartões que a têm — subtarefa sem a tag some mesmo com o pai visível.
    /// **Vencimento (FEAT-006):** filha **com** vencimento é julgada só pelo dela (pai atrasado
    /// não a leva para "Atrasadas"); filha **sem** vencimento herda a **data** do pai — é o que
    /// a lista faz (mostra todas as filhas sob o pai que casou). A **conclusão** é sempre a do
    /// cartão: filha concluída não vira "atrasada" porque o pai ainda está aberto.
    /// **Done:** cartão concluído é julgado **só pela data de conclusão** (vencimento não diz
    /// nada ali) — ver `TaskDueFilter.matchesCompletion`.
    public func matchesCard(_ task: FocusTask, parent: FocusTask?, now: Date, calendar: Calendar) -> Bool {
        if task.isCompleted {
            guard due.matchesCompletion(task, now: now, calendar: calendar) else { return false }
        } else {
            var dueSubject = task
            if task.dueDate == nil, let parent { dueSubject.dueDate = parent.dueDate }
            guard due.matches(dueSubject, now: now, calendar: calendar) else { return false }
        }
        guard matchesTag(task) else { return false }
        let query = trimmedQuery
        return matchesAttributes(task, query: query, checkingTag: false)
            || parent.map { matchesAttributes($0, query: query, checkingTag: false) } == true
    }

    // MARK: - Critérios

    /// A regra completa (atributos + vencimento) com a busca trimada **uma vez** — todos os
    /// caminhos passam por aqui, então critério novo entra num lugar só.
    private func matcher(now: Date, calendar: Calendar) -> (FocusTask) -> Bool {
        let query = trimmedQuery
        return { task in
            self.matchesAttributes(task, query: query) && self.due.matches(task, now: now, calendar: calendar)
        }
    }

    private var trimmedQuery: String { searchText.trimmingCharacters(in: .whitespaces) }

    /// Busca, tag, prioridade e projeto — os critérios que "passam" entre pai e filha. `query` já vem
    /// trimada (uma vez por recorte, não por tarefa).
    private func matchesAttributes(_ task: FocusTask, query: String, checkingTag: Bool = true) -> Bool {
        // Busca pelo título ou pelo código (RF-09.22): "PSC0012" acha a tarefa.
        if !query.isEmpty && !task.title.localizedCaseInsensitiveContains(query)
            && task.code?.localizedCaseInsensitiveContains(query) != true { return false }
        if checkingTag && !matchesTag(task) { return false }
        if let priority, TaskPriority(rawPriority: task.priority) != priority { return false }
        return project.matches(task)
    }

    private func matchesTag(_ task: FocusTask) -> Bool {
        guard let tag else { return true }
        return task.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
    }
}
