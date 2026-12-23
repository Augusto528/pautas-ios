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

    private func start(_ orientation: UIDeviceOrientation, finger: Bool = false) {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments = ["-demo", "-dedoEscreve", finger ? "YES" : "NO"]
        app.launch()
        XCTAssert(app.buttons["Biblioteca"].waitForExistence(timeout: 60))
        sleep(2)
    }

    func testEditAndPlay() {
        start(.landscapeLeft)
        shot("1-editor-paisagem")
        app.buttons["Selecionar"].firstMatch.tap()
        // Do meio dos acordes do piano até antes do começo do violino.
        point(0.55, 0.62).press(forDuration: 0.6, thenDragTo: point(0.26, 0.34))
        shot("2-selecao")
        XCTAssert(app.buttons["Staccato"].waitForExistence(timeout: 5), "A área arrastada devia selecionar notas")
        app.buttons["Staccato"].firstMatch.tap()
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled)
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
        app.buttons["Pronto"].firstMatch.tap()
        app.buttons["Mais"].firstMatch.tap()
        XCTAssert(app.buttons["PDF"].waitForExistence(timeout: 5))
        shot("6-menu")
        app.buttons["PDF"].firstMatch.tap()
        sleep(3)
        shot("7-exportar")
    }

    func testFingerWriting() {
        start(.portrait, finger: true)
        XCTAssertFalse(app.buttons["Desfazer"].firstMatch.isEnabled)
        // Uma haste no acorde de semibreves do segundo compasso do piano o transforma em mínimas.
        point(0.457, 0.345).press(forDuration: 0.05, thenDragTo: point(0.457, 0.315))
        sleep(3)
        shot("8-dedo")
        XCTAssert(app.buttons["Desfazer"].firstMatch.isEnabled, "Traço não aproveitado: \(app.staticTexts["Não reconheci este traço"].value ?? "sumiu")")
        app.buttons["Biblioteca"].firstMatch.tap()
        XCTAssert(app.buttons["Nova partitura"].waitForExistence(timeout: 10))
        sleep(2)
        shot("9-biblioteca")
        app.buttons["Nova partitura"].firstMatch.tap()
        XCTAssert(app.buttons["Criar"].waitForExistence(timeout: 5))
        shot("10-nova")
        app.buttons["Criar"].firstMatch.tap()
        XCTAssert(app.buttons["Biblioteca"].waitForExistence(timeout: 20))
        sleep(1)
        shot("11-nova-aberta")
    }
}
