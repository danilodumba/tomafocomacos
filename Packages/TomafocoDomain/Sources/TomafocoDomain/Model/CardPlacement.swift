import Foundation

/// Onde um cartão entra na ordem manual da raia (FEAT-010). A posição é relativa a outro cartão,
/// não um índice: com filtro ativo a tela mostra só parte da raia, e um índice da tela cairia no
/// lugar errado da ordem completa.
public enum CardPlacement: Equatable, Sendable {
    case before(UUID)
    case after(UUID)
    case end

    /// `ids` com `id` nesta posição (tirado de onde estava, se já estava na lista). Relativa ao
    /// próprio cartão, não muda nada; relativa a um cartão que não está na lista, vai para o fim.
    public func inserting(_ id: UUID, into ids: [UUID]) -> [UUID] {
        if self == .before(id) || self == .after(id), ids.contains(id) { return ids }
        var result = ids.filter { $0 != id }
        let index: Int?
        switch self {
        case .before(let anchor): index = result.firstIndex(of: anchor)
        case .after(let anchor): index = result.firstIndex(of: anchor).map { $0 + 1 }
        case .end: index = nil
        }
        result.insert(id, at: index ?? result.count)
        return result
    }
}
