import XCTest

final class InterfaceTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func point(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    private func start(_ orientation: UIDeviceOrientation, finger: Bool = false, dark: Bool = false, arriving: Bool = false) {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments = ["-demo", "-dedoEscreve", finger ? "YES" : "NO"] + (dark ? ["-escuro"] : []) + (arriving ? ["-chegada"] : [])
        app.launch()
        if arriving { return }
        XCTAssert(app.buttons["Biblioteca"].waitForExistence(timeout: 60))
        sleep(2)
    }

    /// Chegam a mesma música, outra com o mesmo título e uma nova. Depois, tudo vai para uma pasta.
    func testArrivingAndSending() {
        start(.portrait, arriving: true)
        XCTAssert(app.navigationBars["2 partituras repetidas"].waitForExistence(timeout: 60))
        XCTAssert(app.staticTexts["É a mesma música"].exists && app.staticTexts["Mesmo título, música diferente"].exists)
        sleep(1)
        shot("32-repetidas")
        // A biblioteca, atrás do editor, tem um botão com o mesmo nome.
        app.navigationBars["2 partituras repetidas"].buttons["Importar"].tap()
        let done = app.alerts.firstMatch.waitForExistence(timeout: 10)
        shot("33-importadas")
        XCTAssert(done && app.staticTexts["Importação concluída"].exists)
        app.alerts.buttons.firstMatch.tap()
        app.buttons["Biblioteca"].firstMatch.tap()
        XCTAssert(app.buttons["Enviar"].waitForExistence(timeout: 10))
        app.buttons["Enviar"].firstMatch.tap()
        app.buttons["Escolher partituras"].firstMatch.tap()
        let bar = app.navigationBars["Enviar partituras"]
        XCTAssert(bar.waitForExistence(timeout: 10))
        // O botão da linha junta nome e data em um rótulo só.
        let copy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Demonstração (2)")).firstMatch
        let listed = copy.waitForExistence(timeout: 10)
        bar.buttons["Todas"].tap()
        shot("34-enviar")
        XCTAssert(listed && bar.buttons["Enviar"].isEnabled)
        bar.buttons["Enviar"].tap()
        XCTAssert(app.alerts.buttons["Não, enviar"].waitForExistence(timeout: 5))
        shot("35-conferir")
        app.alerts.buttons["Não, enviar"].tap()
        // O seletor é do sistema e demora a aparecer. O botão dele segue o idioma do simulador.
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "Salvar"])).firstMatch
        let ready = save.waitForExistence(timeout: 60)
        sleep(2)
        shot("36-pasta")
        XCTAssert(ready, "O seletor de pasta não apareceu: " + app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
        save.tap()
        // Guardar de verdade fecha a tela de envio.
        let closed = bar.waitForNonExistence(timeout: 30)
        shot("37-enviadas")
        XCTAssert(closed, "O envio não terminou: " + app.debugDescription.replacingOccurrences(of: "\n", with: " | "))
    }

    func testEditAndPlay() {
        start(.landscapeLeft)
        shot("1-editor-paisagem")
        app.buttons["Selecionar"].firstMatch.tap()
        // A clave do violino abre a tela de alteração.
        point(0.222, 0.384).tap()
        XCTAssert(app.navigationBars["Alterar clave"].waitForExistence(timeout: 5), "Tocar na clave devia abrir a alteração")
        app.segmentedControls.buttons["Dó"].tap()
        shot("16-clave")
        app.buttons["Aplicar"].tap()
        sleep(1)
        shot("17-clave-trocada")
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled)
        app.buttons["Desfazer"].firstMatch.tap()
        // Do meio dos acordes do piano até antes do começo do violino.
        point(0.55, 0.62).press(forDuration: 0.6, thenDragTo: point(0.26, 0.34))
        shot("2-selecao")
        XCTAssert(app.buttons["Expressão"].waitForExistence(timeout: 5), "A área arrastada devia selecionar notas")
        app.buttons["Expressão"].firstMatch.tap()
        XCTAssert(app.buttons["Staccato"].waitForExistence(timeout: 5))
        shot("38-expressao")
        app.buttons["Staccato"].firstMatch.tap()
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled)
        app.buttons["Texto"].firstMatch.tap()
        app.buttons["Letra…"].firstMatch.tap()
        XCTAssert(app.navigationBars["Letra"].waitForExistence(timeout: 5))
        app.textViews["Letra"].tap()
        app.textViews["Letra"].typeText("can-ta mi-nha ter-ra")
        shot("18-letra")
        app.buttons["Aplicar"].tap()
        sleep(1)
        shot("19-letra-escrita")
        // Avisa que sobraram sílabas ou volta direto à partitura.
        if app.alerts.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
        app.buttons["Desfazer"].firstMatch.tap()
        app.buttons["Expressão"].firstMatch.tap()
        app.buttons["Apojatura…"].firstMatch.tap()
        XCTAssert(app.navigationBars["Apojatura"].waitForExistence(timeout: 5))
        shot("20-apojatura")
        app.buttons["Aplicar"].tap()
        sleep(1)
        shot("21-apojatura-escrita")
        app.buttons["Tocar"].firstMatch.tap()
        XCTAssert(app.buttons["Pausar"].waitForExistence(timeout: 20))
        sleep(2)
        shot("3-tocando")
        app.buttons["Pausar"].firstMatch.tap()
        app.buttons["Instrumentos"].firstMatch.tap()
        XCTAssert(app.buttons["Pronto"].waitForExistence(timeout: 5))
        shot("4-instrumentos")
        app.buttons["Pronto"].firstMatch.tap()
        app.buttons["Compasso"].firstMatch.tap()
        XCTAssert(app.buttons["Pronto"].waitForExistence(timeout: 5))
        shot("5-compasso")
        app.segmentedControls.buttons["Repetições"].tap()
        shot("39-repeticoes")
        app.segmentedControls.buttons["Básico"].tap()
        app.buttons["Pronto"].firstMatch.tap()
        app.buttons["Mais"].firstMatch.tap()
        app.buttons["Transpor partitura"].firstMatch.tap()
        XCTAssert(app.navigationBars["Transpor partitura"].waitForExistence(timeout: 5))
        app.steppers.firstMatch.buttons.element(boundBy: 1).tap()
        app.steppers.firstMatch.buttons.element(boundBy: 1).tap()
        shot("26-transpor")
        app.buttons["Aplicar"].tap()
        sleep(1)
        shot("27-transposta")
        app.buttons["Reprodução"].firstMatch.tap()
        XCTAssert(app.buttons["Tocar cifras"].waitForExistence(timeout: 5))
        shot("28-reproducao")
        app.buttons["Contagem antes de tocar"].firstMatch.tap()
        app.buttons["Compartilhar"].firstMatch.tap()
        XCTAssert(app.buttons["PDF"].waitForExistence(timeout: 5))
        shot("6-menu")
        app.buttons["PDF"].firstMatch.tap()
        sleep(3)
        shot("7-exportar")
    }

    /// Lê em tela cheia, anota, vira a página pelo teclado e volta. Depois monta um repertório e busca.
    func testReadAndFind() {
        start(.landscapeLeft, finger: true)
        app.buttons["Ler"].firstMatch.tap()
        XCTAssert(app.buttons["Anotar"].waitForExistence(timeout: 10))
        sleep(1)
        shot("40-leitura")
        app.buttons["Anotar"].firstMatch.tap()
        XCTAssert(app.buttons["Borracha"].waitForExistence(timeout: 5))
        point(0.35, 0.45).press(forDuration: 0.05, thenDragTo: point(0.45, 0.5))
        sleep(2)
        shot("41-anotada")
        XCTAssert(app.buttons["Desfazer anotação"].isEnabled, "O traço devia ficar guardado")
        app.buttons["Anotar"].firstMatch.tap()
        // Tocar no meio esconde os botões; de novo, mostra.
        point(0.5, 0.6).tap()
        XCTAssert(app.buttons["Anotar"].waitForNonExistence(timeout: 5))
        shot("42-leitura-limpa")
        point(0.5, 0.6).tap()
        XCTAssert(app.buttons["Fechar leitura"].waitForExistence(timeout: 5))
        app.buttons["Fechar leitura"].tap()
        XCTAssert(app.buttons["Biblioteca"].waitForExistence(timeout: 10))
        app.buttons["Biblioteca"].firstMatch.tap()
        XCTAssert(app.buttons["Repertórios"].waitForExistence(timeout: 10))
        app.buttons["Repertórios"].firstMatch.tap()
        XCTAssert(app.buttons["Novo repertório"].waitForExistence(timeout: 5))
        app.buttons["Novo repertório"].firstMatch.tap()
        app.alerts.textFields.firstMatch.typeText("Domingo")
        app.alerts.buttons["Criar"].tap()
        XCTAssert(app.buttons["Acrescentar partituras"].waitForExistence(timeout: 5))
        app.buttons["Acrescentar partituras"].firstMatch.tap()
        // O cartão da biblioteca, atrás das telas, tem o mesmo nome.
        let row = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Demonstração")).firstMatch
        XCTAssert(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["Acrescentar"].firstMatch.tap()
        XCTAssert(app.buttons["Ler do começo"].waitForExistence(timeout: 5))
        shot("43-repertorio")
        app.buttons["Ler do começo"].firstMatch.tap()
        XCTAssert(app.buttons["Fechar leitura"].waitForExistence(timeout: 10))
        app.buttons["Fechar leitura"].tap()
        app.navigationBars["Domingo"].buttons["Repertórios"].tap()
        app.buttons["Fechar"].firstMatch.tap()
        let search = app.textFields["Buscar"].firstMatch
        XCTAssert(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("demonstracao")
        sleep(2)
        shot("44-busca")
        XCTAssertFalse(app.buttons["Nova partitura"].exists)
        app.buttons["Google Drive"].firstMatch.tap()
        XCTAssert(app.buttons["Entrar no Google"].waitForExistence(timeout: 5))
        shot("45-drive")
    }

    /// Escreve um risco como semibreve no treino guiado, confere que foi guardado e apaga.
    private func train() {
        app.buttons["Treinar com minha letra"].firstMatch.tap()
        // A correção feita antes já deixou uma amostra.
        XCTAssert(app.buttons["Continuar o treino"].waitForExistence(timeout: 5))
        shot("12-treino")
        app.buttons["Continuar o treino"].tap()
        XCTAssert(app.buttons["Guardar amostra"].waitForExistence(timeout: 5))
        let paper = app.descendants(matching: .any)["Pauta para escrever"].firstMatch
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)).press(forDuration: 0.05, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: 0.55)))
        shot("13-treino-escrita")
        app.buttons["Guardar amostra"].tap()
        XCTAssert(app.navigationBars["1 amostra"].waitForExistence(timeout: 5))
        shot("14-treino-proxima")
        app.buttons["Concluir"].tap()
        XCTAssert(app.buttons["Continuar o treino"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Ajustado à sua letra"].waitForExistence(timeout: 60))
        shot("15-treino-ajustado")
        app.buttons["Pronto"].firstMatch.tap()
        XCTAssert(app.buttons["Nova partitura"].waitForExistence(timeout: 5))
    }

    func testFingerWriting() {
        start(.portrait, finger: true)
        XCTAssertFalse(app.buttons["Desfazer"].firstMatch.isEnabled)
        // Uma haste no acorde de semibreves do segundo compasso do piano o transforma em mínimas.
        point(0.457, 0.345).press(forDuration: 0.05, thenDragTo: point(0.457, 0.315))
        sleep(3)
        shot("8-dedo")
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled, "Traço não aproveitado: \(app.staticTexts["Não reconheci este traço"].value ?? "sumiu")")
        XCTAssert(app.buttons["Reconheci errado?"].exists)
        app.buttons["Reconheci errado?"].firstMatch.tap()
        XCTAssert(app.navigationBars["O que você escreveu?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Corrigir"].isEnabled)
        app.buttons["Pausa"].firstMatch.tap()
        app.buttons["Pausa de semínima"].firstMatch.tap()
        shot("29-corrigir")
        app.buttons["Corrigir"].tap()
        sleep(1)
        shot("30-corrigido")
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled)
        app.buttons["Biblioteca"].firstMatch.tap()
        XCTAssert(app.buttons["Nova partitura"].waitForExistence(timeout: 10))
        sleep(2)
        shot("9-biblioteca")
        train()
        app.buttons["Nova partitura"].firstMatch.tap()
        XCTAssert(app.buttons["Criar"].waitForExistence(timeout: 5))
        shot("10-nova")
        app.buttons["Criar"].firstMatch.tap()
        XCTAssert(app.buttons["Biblioteca"].waitForExistence(timeout: 20))
        sleep(1)
        shot("11-nova-aberta")
        XCTAssertFalse(app.buttons["Desfazer"].firstMatch.isEnabled)
        app.buttons["Acrescentar compassos"].tap()
        sleep(1)
        shot("25-mais-compassos")
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled, "O + devia acrescentar compassos")
        XCTAssert(app.buttons["Acrescentar compassos"].isHittable, "O + devia continuar à vista, no novo fim")
        start(.portrait, dark: true)
        app.buttons["Selecionar"].firstMatch.tap()
        point(0.41, 0.38).tap()
        shot("23-editor-escuro")
        app.buttons["Compasso"].firstMatch.tap()
        XCTAssert(app.buttons["Pronto"].waitForExistence(timeout: 5))
        shot("24-compasso-escuro")
        app.buttons["Pronto"].firstMatch.tap()
        app.buttons["Biblioteca"].firstMatch.tap()
        sleep(2)
        shot("22-biblioteca-escura")
    }
}
