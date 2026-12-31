import XCTest

final class OnizlemeTests: XCTestCase {
    let app = XCUIApplication()

    func shot(_ n: String) {
        Thread.sleep(forTimeInterval: 1.5)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/ui-\(n).png"))
    }

    func tap(_ e: XCUIElement, _ name: String) {
        if e.waitForExistence(timeout: 10) { e.tap() } else { print("UIYOK \(name)"); print(app.debugDescription) }
    }

    func testAkis() {
        continueAfterFailure = true
        app.launch()
        tap(app.buttons["İzin ver"], "izin")
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        tap(sb.buttons["Allow Full Access"], "tam erişim")
        Thread.sleep(forTimeInterval: 8)
        shot("1-basla")
        tap(app.staticTexts["Başla"], "başla")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        shot("2-kart")
        tap(app.buttons["albumMenu"].firstMatch, "albüm menüsü")
        tap(app.buttons["Aile"].firstMatch, "aile")
        tap(app.buttons["WhatsApp"].firstMatch, "whatsapp")
        shot("3-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        shot("4-secili")
        tap(app.buttons["Filtre"].firstMatch, "filtre")
        shot("5-filtre")
        tap(app.buttons["Tutulanlar"].firstMatch, "tutulanlar")
        shot("6-son")
        for n in ["Fotoğraf", "Video", "Hepsi", "albumMenu", "Filtre", "Ayarlar"] {
            print("UIORDER \(n) \(app.buttons[n].firstMatch.frame)")
        }
        print("UIORDER ekran \(app.frame)")
    }
}
