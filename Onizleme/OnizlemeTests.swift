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
        shot("2-kart")
        tap(app.buttons["Ayarlar"], "ayarlar")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Yukarı'")).firstMatch, "yukarı")
        tap(app.buttons["Yıllık"].firstMatch, "yıllık seç")
        shot("3-ayarlar")
        tap(app.buttons["Bitti"], "bitti")
        Thread.sleep(forTimeInterval: 2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
        Thread.sleep(forTimeInterval: 0.3)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/ui-4-eklendi.png"))
        tap(app.buttons["albumMenu"].firstMatch, "albüm menüsü")
        tap(app.buttons["Aile"].firstMatch, "aile")
        tap(app.buttons["Yıllık"].firstMatch, "yıllık")
        shot("5-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        shot("6-son")
        print("UIORDER \(app.buttons["orderMenu"].firstMatch.label)")
    }
}
