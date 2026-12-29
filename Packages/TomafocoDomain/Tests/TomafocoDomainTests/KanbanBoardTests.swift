import XCTest
@testable import TomafocoDomain

/// Quadro Kanban (FEAT-005): raia derivada da tarefa, invariantes das raias, prazo da Done e
/// escopo por tag.
final class KanbanBoardTests: XCTestCase {

    private var calendar: Calendar!
    private var board: KanbanBoard!
    private var todo: KanbanLane { board.lanes[0] }
    private var doing: KanbanLane { board.lanes[1] }
    private var done: KanbanLane { board.lanes[2] }

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        board = KanbanBoard.makeDefault(makeID: { UUID() })
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    private func task(
        _ title: String = "T", laneID: UUID? = nil, completedAt: Date? = nil, tags: [String] = []
    ) -> FocusTask {
        FocusTask(id: UUID(), title: title, source: .manual, createdAt: date(1, 9),
                  completedAt: completedAt, tags: tags, laneIDs: laneID.map { [$0] } ?? [])
    }

    // MARK: - Padrão e invariantes

    func test_makeDefault_tresRaiasComDoneNoFim() {
        XCTAssertEqual(board.lanes.map(\.title), ["A fazer", "Em andamento", "Concluído"])
        XCTAssertEqual(board.lanes.map(\.isDone), [false, false, true])
        XCTAssertEqual(board.doneRetentionDays, 7)
        XCTAssertEqual(board.taskScope, .all)
    }

    func test_init_reparaRaias_doneNoFim_doneExtraViraAberta_tituloVazio() {
        let a = UUID(), b = UUID(), c = UUID()
        let repaired = KanbanBoard(lanes: [
            KanbanLane(id: a, title: "Feito", isDone: true),
            KanbanLane(id: b, title: "  "),
            KanbanLane(id: c, title: "Outra Done", isDone: true),
        ])
        XCTAssertEqual(repaired.lanes.map(\.id), [b, c, a])
        XCTAssertEqual(repaired.lanes.map(\.isDone), [false, false, true])
        XCTAssertEqual(repaired.lanes[0].title, "Sem nome")
    }

    func test_init_semRaias_criaAbertaEDone() {
        let repaired = KanbanBoard(lanes: [])
        XCTAssertEqual(repaired.lanes.map(\.isDone), [false, true])
    }

    func test_init_retencaoForaDaFaixa_limita() {
        XCTAssertEqual(KanbanBoard(lanes: [], doneRetentionDays: 0).doneRetentionDays, 1)
        XCTAssertEqual(KanbanBoard(lanes: [], doneRetentionDays: 500).doneRetentionDays, 90)
        board.doneRetentionDays = 200
        XCTAssertEqual(board.doneRetentionDays, 90)
    }

    // MARK: - Raia derivada

    func test_laneFor_concluida_vaiParaDone_mesmoComLaneID() {
        XCTAssertEqual(board.lane(for: task(laneID: doing.id, completedAt: date(2, 9))), done)
    }

    func test_laneFor_aberta_respeitaLaneID() {
        XCTAssertEqual(board.lane(for: task(laneID: doing.id)), doing)
    }

    func test_laneFor_semLaneID_orfaOuApontandoParaDone_vaiParaPrimeira() {
        XCTAssertEqual(board.lane(for: task()), todo)
        XCTAssertEqual(board.lane(for: task(laneID: UUID())), todo)
        XCTAssertEqual(board.lane(for: task(laneID: done.id)), todo)
    }

    // MARK: - Mutadores

    func test_addLane_entraAntesDaDone_eRejeitaVazio() throws {
        let id = UUID()
        try board.addLane(id: id, title: "  Revisão ")
        XCTAssertEqual(board.lanes.map(\.title), ["A fazer", "Em andamento", "Revisão", "Concluído"])
        XCTAssertEqual(board.lanes[2].id, id)
        XCTAssertThrowsError(try board.addLane(id: UUID(), title: " ")) {
            XCTAssertEqual($0 as? DomainError, .emptyLaneTitle)
        }
    }

    func test_renameLane_inclusiveDone() throws {
        try board.renameLane(id: done.id, title: "Feito")
        XCTAssertEqual(board.doneLane.title, "Feito")
        XCTAssertThrowsError(try board.renameLane(id: todo.id, title: ""))
    }

    func test_moveOpenLane_reordenaAbertas_doneFica() {
        let doingID = doing.id
        board.moveOpenLane(id: doingID, to: 0)
        XCTAssertEqual(board.lanes[0].id, doingID)
        board.moveOpenLane(id: doingID, to: 99)
        XCTAssertEqual(board.lanes[1].id, doingID)
        XCTAssertTrue(board.lanes[2].isDone)
        let before = board.lanes
        board.moveOpenLane(id: board.doneLane.id, to: 0)
        XCTAssertEqual(board.lanes, before)
    }

    func test_removeLane_regras() throws {
        XCTAssertThrowsError(try board.removeLane(id: done.id)) {
            XCTAssertEqual($0 as? DomainError, .cannotDeleteDoneLane)
        }
        let removed = try board.removeLane(id: doing.id)
        XCTAssertEqual(removed?.title, "Em andamento")
        XCTAssertThrowsError(try board.removeLane(id: todo.id)) {
            XCTAssertEqual($0 as? DomainError, .cannotDeleteLastOpenLane)
        }
        XCTAssertNil(try board.removeLane(id: UUID()))
    }

    // MARK: - Prazo da Done

    func test_showsInDone_umDia_soConcluidasHoje() {
        board.doneRetentionDays = 1
        let now = date(27, 10)
        XCTAssertTrue(board.showsInDone(task(completedAt: date(27, 0, 1)), now: now, calendar: calendar))
        XCTAssertFalse(board.showsInDone(task(completedAt: date(26, 23, 59)), now: now, calendar: calendar))
        XCTAssertFalse(board.showsInDone(task(), now: now, calendar: calendar))
    }

    func test_showsInDone_seteDias_contaDiasDeCalendario() {
        let now = date(27, 10)
        XCTAssertTrue(board.showsInDone(task(completedAt: date(21, 0, 0)), now: now, calendar: calendar))
        XCTAssertFalse(board.showsInDone(task(completedAt: date(20, 23, 59)), now: now, calendar: calendar))
    }

    // MARK: - Colunas

    func test_columns_distribuiPorRaia_eCortaDoneVencida() {
        let open = task("aberta")
        let doingTask = task("andando", laneID: doing.id)
        let recent = task("recente", completedAt: date(26, 9))
        let old = task("antiga", completedAt: date(1, 9))
        let columns = board.columns(for: [open, doingTask, recent, old], now: date(27, 10), calendar: calendar)
        XCTAssertEqual(columns.map(\.lane), board.lanes)
        XCTAssertEqual(columns.map { $0.tasks.map(\.title) }, [["aberta"], ["andando"], ["recente"]])
    }

    func test_columns_escopoPorTag_escondeForaDoEscopoEmTodasAsRaias() {
        board.taskScope = .tags(["Trabalho"])
        let inScope = task("dentro", tags: ["trabalho"])
        let outOpen = task("fora", tags: ["casa"])
        let outDone = task("fora feita", completedAt: date(27, 9))
        let columns = board.columns(for: [inScope, outOpen, outDone], now: date(27, 10), calendar: calendar)
        XCTAssertEqual(columns.flatMap(\.tasks).map(\.title), ["dentro"])
    }

    /// 2026-11-30: subtarefa é julgada pelas próprias tags — sem herança do pai. Pai dentro não
    /// traz filha sem tag; pai fora não esconde filha com a tag.
    func test_columns_escopoPorTag_subtarefaNaoHerdaDoPai() {
        board.taskScope = .tags(["Trabalho"])
        let paiDentro = task("pai dentro", tags: ["trabalho"])
        let paiFora = task("pai fora", tags: ["casa"])
        var filhaSemTag = task("filha sem tag"); filhaSemTag.parentID = paiDentro.id
        var filhaOutraTag = task("filha outra tag", tags: ["casa"]); filhaOutraTag.parentID = paiDentro.id
        var filhaFora = task("filha fora"); filhaFora.parentID = paiFora.id
        var filhaPropria = task("filha própria", tags: ["trabalho"]); filhaPropria.parentID = paiFora.id
        let columns = board.columns(for: [paiDentro, paiFora, filhaSemTag, filhaOutraTag, filhaFora, filhaPropria],
                                    now: date(27, 10), calendar: calendar)
        XCTAssertEqual(columns.flatMap(\.tasks).map(\.title), ["pai dentro", "filha própria"])
    }

    // MARK: - Codable

    func test_decode_semConfigDoQuadro_usaPadroes() throws {
        let json = """
        {"lanes":[{"id":"00000000-0000-0000-0000-0000000000A1","title":"A fazer","isDone":false},
                  {"id":"00000000-0000-0000-0000-0000000000A2","title":"Feito","isDone":true}]}
        """
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.lanes.map(\.title), ["A fazer", "Feito"])
        XCTAssertEqual(decoded.doneRetentionDays, 7)
        XCTAssertEqual(decoded.taskScope, .all)
    }

    func test_decode_retencaoForaDaFaixa_limitaSemLancar() throws {
        let json = #"{"lanes":[],"doneRetentionDays":500}"#
        XCTAssertEqual(try JSONDecoder().decode(KanbanBoard.self, from: Data(json.utf8)).doneRetentionDays, 90)
    }

    func test_roundtrip_preserva() throws {
        board.doneRetentionDays = 3
        board.taskScope = .tags(["Trabalho", "Estudo"])
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(decoded, board)
    }

    func test_decode_raiaMalformada_descartaSoEla() throws {
        let json = """
        {"lanes":[{"id":"00000000-0000-0000-0000-0000000000A1","title":"A fazer","isDone":false},
                  {"id":"nao-e-uuid","title":"Quebrada","isDone":false},
                  {"id":"00000000-0000-0000-0000-0000000000A3","title":"Feito","isDone":true}],
         "doneRetentionDays":3}
        """
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.lanes.map(\.title), ["A fazer", "Feito"])
        XCTAssertEqual(decoded.doneRetentionDays, 3)
    }

    func test_init_reparo_usaMakeIDInjetado() {
        let ids = [UUID(), UUID()]
        var next = ids.makeIterator()
        let repaired = KanbanBoard(id: UUID(), lanes: [], makeID: { next.next()! })
        XCTAssertEqual(repaired.lanes.map(\.id), ids)
    }

    // MARK: - Vários quadros (FEAT-008)

    func test_init_nomeVazioViraPadrao_eRenameValida() throws {
        var b = KanbanBoard(name: "  ", lanes: [])
        XCTAssertEqual(b.name, "Kanban")
        try b.rename(to: "  Trabalho ")
        XCTAssertEqual(b.name, "Trabalho")
        XCTAssertThrowsError(try b.rename(to: " ")) { XCTAssertEqual($0 as? DomainError, .emptyBoardName) }
    }

    func test_makeDefault_comNome_geraIdsDistintos() {
        let b = KanbanBoard.makeDefault(name: "Casa", makeID: { UUID() })
        XCTAssertEqual(b.name, "Casa")
        XCTAssertEqual(Set(b.lanes.map(\.id) + [b.id]).count, 4)
    }

    /// Cada quadro usa o id de raia que é dele; os ids de outros quadros são ignorados.
    func test_laneFor_variasRaiasDeQuadrosDiferentes_cadaQuadroUsaASua() {
        let other = KanbanBoard.makeDefault(makeID: { UUID() })
        let t = FocusTask(id: UUID(), title: "T", source: .manual, createdAt: date(1, 9),
                          laneIDs: [other.lanes[1].id, doing.id])
        XCTAssertEqual(board.lane(for: t), doing)
        XCTAssertEqual(other.lane(for: t), other.lanes[1])
    }

    func test_place_trocaSoARaiaDesteQuadro() {
        let other = KanbanBoard.makeDefault(makeID: { UUID() })
        var t = FocusTask(id: UUID(), title: "T", source: .manual, createdAt: date(1, 9),
                          laneIDs: [todo.id, other.lanes[1].id])
        t.place(inLane: doing.id, of: board)
        XCTAssertEqual(t.laneIDs, [other.lanes[1].id, doing.id])
        XCTAssertEqual(t.storedLaneID(in: board), doing.id)
        t.removeLanes(of: board)
        XCTAssertEqual(t.laneIDs, [other.lanes[1].id])
        XCTAssertNil(t.storedLaneID(in: board))
    }

    func test_columns_escopoPorProjeto_combinaComTag() {
        let projeto = UUID()
        board.projectScope = .project(projeto)
        board.taskScope = .tags(["Trabalho"])
        var ambos = task("ambos", tags: ["trabalho"]); ambos.projectID = projeto
        var soProjeto = task("só projeto"); soProjeto.projectID = projeto
        let soTag = task("só tag", tags: ["trabalho"])
        var filha = task("filha"); filha.parentID = ambos.id; filha.projectID = projeto
        var filhaComTag = task("filha com tag", tags: ["trabalho"]); filhaComTag.parentID = ambos.id
        filhaComTag.projectID = projeto
        let titles = board.columns(for: [ambos, soProjeto, soTag, filha, filhaComTag], now: date(27, 10), calendar: calendar)
            .flatMap(\.tasks).map(\.title)
        XCTAssertEqual(titles, ["ambos", "filha com tag"])
    }

    func test_columns_escopoSemProjeto() {
        board.projectScope = .none
        var com = task("com"); com.projectID = UUID()
        let sem = task("sem")
        XCTAssertEqual(board.columns(for: [com, sem], now: date(27, 10), calendar: calendar)
                           .flatMap(\.tasks).map(\.title), ["sem"])
    }

    func test_codable_roundtripComIdNomeEProjeto() throws {
        board.projectScope = .project(UUID())
        try board.rename(to: "Trabalho")
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(decoded, board)
    }

    /// Quadro gravado antes da FEAT-008 (sem id/nome/projeto) abre com id novo, nome padrão e
    /// "todos os projetos", preservando as raias.
    func test_decode_quadroAntigoSemIdNomeProjeto() throws {
        let json = """
        {"lanes":[{"id":"00000000-0000-0000-0000-0000000000A1","title":"A fazer","isDone":false},
                  {"id":"00000000-0000-0000-0000-0000000000A2","title":"Feito","isDone":true}],
         "doneRetentionDays":3}
        """
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.name, "Kanban")
        XCTAssertEqual(decoded.projectScope, .all)
        XCTAssertEqual(decoded.doneRetentionDays, 3)
        XCTAssertEqual(decoded.lanes.map(\.title), ["A fazer", "Feito"])
    }

    func test_projectFilter_codable_todosOsModos_eModoDesconhecidoViraAll() throws {
        for filter in [ProjectFilter.all, .none, .project(UUID())] {
            XCTAssertEqual(try JSONDecoder().decode(ProjectFilter.self, from: JSONEncoder().encode(filter)), filter)
        }
        XCTAssertEqual(try JSONDecoder().decode(ProjectFilter.self, from: Data(#"{"mode":"xyz"}"#.utf8)), .all)
        XCTAssertEqual(try JSONDecoder().decode(ProjectFilter.self, from: Data(#"{"mode":"project"}"#.utf8)), .all)
    }

    // MARK: - Ordem manual (FEAT-010)

    func test_placement_antesDepoisFim() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        XCTAssertEqual(CardPlacement.before(a).inserting(c, into: [a, b, c]), [c, a, b])
        XCTAssertEqual(CardPlacement.after(b).inserting(a, into: [a, b, c]), [b, a, c])
        XCTAssertEqual(CardPlacement.end.inserting(a, into: [a, b, c]), [b, c, a])
        XCTAssertEqual(CardPlacement.before(b).inserting(b, into: [a, b, c]), [a, b, c], "sobre si mesmo não muda")
        XCTAssertEqual(CardPlacement.before(UUID()).inserting(a, into: [a, b]), [b, a], "âncora sumiu → fim")
        XCTAssertEqual(CardPlacement.end.inserting(a, into: []), [a])
    }

    func test_ordered_semPosicaoNoTopo_eIdsOrfaosIgnorados() {
        let (a, b) = (task("A"), task("B"))
        let new = FocusTask(id: UUID(), title: "Nova", source: .manual, createdAt: date(3, 9))
        let newer = FocusTask(id: UUID(), title: "Mais nova", source: .manual, createdAt: date(4, 9))
        let lane = KanbanLane(id: UUID(), title: "X", cardOrder: [UUID(), b.id, a.id, b.id])
        XCTAssertEqual(lane.ordered([a, new, b, newer]).map(\.title), ["Mais nova", "Nova", "B", "A"])
    }

    func test_placeCard_gravaRaiaInteira_eTiraDasOutras() {
        let (a, b, c) = (task("A", laneID: doing.id), task("B", laneID: doing.id), task("C", laneID: doing.id))
        board.setCardOrder([c.id], inLane: todo.id)
        board.setCardOrder([UUID(), a.id, b.id], inLane: doing.id)

        board.placeCard(c.id, at: .after(a.id), inLane: doing.id, among: [a, b, c])

        XCTAssertEqual(doing.cardOrder, [a.id, c.id, b.id], "órfão some; C entra depois de A")
        XCTAssertEqual(todo.cardOrder, [])
    }

    func test_placeCard_naDone_noOp() {
        let before = board
        board.placeCard(UUID(), at: .end, inLane: done.id, among: [])
        XCTAssertEqual(board, before)
    }

    func test_cardOrder_sobreviveAoRoundtripERenomearEReordenarRaias() throws {
        let ids = [UUID(), UUID()]
        board.setCardOrder(ids, inLane: todo.id)
        try board.renameLane(id: todo.id, title: "Fila")
        board.moveOpenLane(id: todo.id, to: 1)
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(decoded, board)
        XCTAssertEqual(decoded.lanes[1].cardOrder, ids)
    }

    /// Quadro gravado antes da FEAT-010: a raia não pode ser descartada por falta de `cardOrder`.
    func test_decode_raiaSemCardOrder_ouIlegivel_mantemARaia() throws {
        let (x, y, z) = (UUID(), UUID(), UUID())
        let json = """
        {"lanes": [{"id": "\(x)", "title": "Fila", "isDone": false},
                   {"id": "\(y)", "title": "Meio", "isDone": false, "cardOrder": ["lixo"]},
                   {"id": "\(z)", "title": "Feito", "isDone": true}]}
        """
        let decoded = try JSONDecoder().decode(KanbanBoard.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.lanes.map(\.id), [x, y, z])
        XCTAssertEqual(decoded.lanes.map(\.cardOrder), [[], [], []])
    }
}
