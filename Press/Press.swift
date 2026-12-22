import XCTest

final class Press: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let stand = "http://127.0.0.1:8099"
    private let vless = "vless://b831381d-6324-4d53-ad4f-8cda48b30811@127.0.0.1:21001?type=xhttp&path=%2Flive&security=none#Berlin"
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchEnvironment["NYROK_FRESH"] = "1"
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
    }

    private func shot(_ name: String) {
        guard let folder = environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("press-\(name).png"))
    }

    private var rows: XCUIElementQuery { app.buttons.matching(identifier: "server") }
    private var alive: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "identifier == 'server' AND label CONTAINS ' мс'")) }
    private func containing(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String, wait: TimeInterval = 6, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: wait) else {
            XCTFail("нет кнопки: \(what)", line: line)
            shot("fail-\(line)")
            return false
        }
        if !element.isHittable { Thread.sleep(forTimeInterval: 0.8) }
        element.tap()
        return true
    }

    private func until(_ limit: TimeInterval, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(limit)
        while Date() < end {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return done()
    }

    private func openServers() {
        tap(app.buttons["servers"], "карточка сервера")
        XCTAssertTrue(app.navigationBars["Серверы"].waitForExistence(timeout: 6), "экран серверов не открылся")
    }

    private func enter(_ text: String) {
        guard tap(app.buttons["Ввести вручную"], "Ввести вручную") else { return }
        let field = app.alerts.textFields.firstMatch
        guard field.waitForExistence(timeout: 6) else { return XCTFail("нет поля ввода") }
        field.typeText(text)
        tap(app.alerts.buttons["Добавить"], "Добавить")
    }

    private func addSubscription() {
        openServers()
        enter(stand + "/sub")
        XCTAssertTrue(app.buttons["Проба"].waitForExistence(timeout: 12), "подписка не добавилась")
    }

    private func menu(_ name: String) {
        guard tap(app.buttons["Действия с подпиской"].firstMatch, "меню подписки") else { return }
        tap(app.buttons[name], name)
    }

    private func hold(_ name: String) {
        rows.firstMatch.press(forDuration: 1)
        tap(app.buttons[name].firstMatch, name)
    }

    func testSubscription() {
        shot("empty")
        addSubscription()
        for text in ["из 100 ГБ", "осталось", "Действует до", "Тестовое объявление"] { XCTAssertTrue(containing(text).waitForExistence(timeout: 4), "не видно: \(text)") }
        XCTAssertTrue(until(20) { self.alive.count >= 4 }, "пинг показан только у \(alive.count) из 4")
        XCTAssertTrue(containing("нет ответа").waitForExistence(timeout: 12), "мёртвый сервер не отмечен")
        XCTAssertEqual(rows.count, 5, "серверов в списке")
        shot("servers")
        tap(rows.element(boundBy: 1), "второй сервер")
        XCTAssertTrue(until(5) { !self.app.navigationBars["Серверы"].exists }, "экран не закрылся после выбора")
        XCTAssertTrue(app.buttons["servers"].label.contains("Нидерланды"), "выбран не тот сервер")
        Thread.sleep(forTimeInterval: 4)
        shot("map")
        tap(app.buttons["connect"], "Подключить")
        let problem = app.staticTexts["problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 20) || springboard.alerts.firstMatch.exists, "после подключения нет ни ответа, ни ошибки")
        shot("connect")
        if problem.exists { tap(app.buttons["Скрыть ошибку"], "Скрыть ошибку") }
        app.terminate()
        app.launchEnvironment["NYROK_FRESH"] = nil
        app.launch()
        XCTAssertTrue(until(6) { self.app.buttons["servers"].label.contains("Нидерланды") }, "выбор не сохранился после перезапуска")
    }

    func testKinds() {
        openServers()
        enter(stand + "/inline")
        XCTAssertTrue(app.buttons["Внутри"].waitForExistence(timeout: 12), "данные внутри текста не прочитаны")
        enter(stand + "/json")
        XCTAssertTrue(app.buttons["Json"].waitForExistence(timeout: 12), "JSON-подписка не добавилась")
        enter(vless)
        XCTAssertTrue(app.buttons["Мои серверы"].waitForExistence(timeout: 12) || until(4) { self.app.swipeUp(); return self.app.buttons["Мои серверы"].exists }, "ссылка vless не добавилась")
        shot("kinds")
    }

    func testMenus() {
        addSubscription()
        menu("Обновить")
        XCTAssertTrue(app.buttons["Проба"].waitForExistence(timeout: 8))
        menu("Закрепить")
        menu("Открепить")
        menu("Переименовать")
        let field = app.alerts.textFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.typeText("1")
            tap(app.alerts.buttons["Сохранить"], "Сохранить")
        }
        XCTAssertTrue(app.buttons["Проба1"].waitForExistence(timeout: 5), "название не поменялось")
        menu("Скопировать ссылку")
        menu("Показать QR")
        XCTAssertTrue(app.images["QR-код"].waitForExistence(timeout: 5), "нет QR-кода")
        shot("qr")
        tap(app.buttons["Закрыть"].firstMatch, "закрыть QR")
        tap(app.buttons["Проверить пинг"].firstMatch, "проверить пинг")
        XCTAssertTrue(until(20) { self.alive.count >= 4 }, "повторный пинг не показан")
        for name in ["По пингу", "По названию", "Как в подписке"] {
            tap(app.buttons["Порядок серверов"], "порядок")
            tap(app.buttons[name], name)
        }
        tap(app.buttons["Проба1"], "свернуть")
        XCTAssertTrue(until(4) { self.rows.count == 0 }, "подписка не свернулась")
        tap(app.buttons["Проба1"], "развернуть")
        XCTAssertTrue(until(4) { self.rows.count > 0 }, "подписка не развернулась")
        for name in ["Проверить пинг", "Скопировать ссылку", "Скопировать JSON"] { hold(name) }
        hold("Показать QR")
        XCTAssertTrue(app.images["QR-код"].waitForExistence(timeout: 5), "нет QR-кода сервера")
        tap(app.buttons["Закрыть"].firstMatch, "закрыть QR")
        let before = rows.count
        hold("Удалить")
        XCTAssertTrue(until(4) { self.rows.count == before - 1 }, "сервер не удалился")
        menu("Вернуть удалённые: 1")
        XCTAssertTrue(until(4) { self.rows.count == before }, "сервер не вернулся")
        menu("Выбрать быстрый")
        XCTAssertTrue(until(15) { !self.app.navigationBars["Серверы"].exists }, "быстрый сервер не выбран")
        openServers()
        menu("Удалить")
        tap(app.buttons["Удалить"].firstMatch, "подтвердить удаление")
        XCTAssertTrue(until(4) { self.rows.count == 0 }, "подписка не удалилась")
    }

    func testErrors() {
        openServers()
        for (text, answer) in [("hello", "нет ссылки"), (stand + "/404", "404"), (stand + "/html", "нет серверов"), (stand + "/limit", "Лимит устройств"),
                               ("happ://crypt3/abc", "зашифрована"), ("vless://broken", "повреждена"), ("tuic://a@b.com:1", "Не поддерживается"),
                               ("http://127.0.0.1:1/", "")] {
            enter(text)
            let alert = app.alerts["Не получилось"]
            XCTAssertTrue(alert.waitForExistence(timeout: 15), "нет сообщения об ошибке для \(answer)")
            if !answer.isEmpty { XCTAssertTrue(containing(answer).exists, "сообщение не про «\(answer)»") }
            if alert.exists { tap(alert.buttons["Понятно"], "Понятно") }
        }
        tap(app.buttons["Сканировать QR"], "Сканировать QR")
        for name in ["OK", "Allow", "Разрешить", "ОК"] where springboard.buttons[name].waitForExistence(timeout: 1.5) { springboard.buttons[name].tap(); break }
        XCTAssertTrue(app.navigationBars["Наведи на QR"].waitForExistence(timeout: 5), "сканер не открылся")
        tap(app.navigationBars["Наведи на QR"].buttons["Закрыть"], "закрыть сканер")
    }

    func testPaste() {
        UIPasteboard.general.string = vless
        openServers()
        tap(app.buttons["Вставить из буфера"], "Вставить из буфера")
        for name in ["Allow Paste", "Разрешить вставку", "Разрешить"] where springboard.buttons[name].waitForExistence(timeout: 2) { springboard.buttons[name].tap(); break }
        XCTAssertTrue(until(10) { self.rows.count == 1 }, "ссылка из буфера не вставилась")
        XCTAssertTrue(until(15) { self.alive.count == 1 }, "пинг вставленного сервера не показан")
    }

    func testDeepLink() {
        guard #available(iOS 16.4, *), let url = URL(string: "nyrok://add/\(stand)/sub") else { return }
        app.open(url)
        XCTAssertTrue(app.buttons["Проба"].waitForExistence(timeout: 15), "ссылка nyrok:// не добавила подписку")
    }

    func testSettings() {
        addSubscription()
        tap(app.buttons["Закрыть"].firstMatch, "закрыть серверы")
        tap(app.buttons["Настройки"], "Настройки")
        XCTAssertTrue(app.navigationBars["Настройки"].waitForExistence(timeout: 5))
        shot("settings")
        for (name, option) in [("Тема", "Светлая"), ("Тема", "Тёмная"), ("Через VPN", "Кроме России"), ("DNS", "Google"), ("При открытии", "Последний"),
                               ("При открытии", "Не подключать"), ("Пинг", "TCP"), ("Пинг", "ICMP"), ("Пинг", "Через сервер"), ("Обновление", "Раз в сутки")] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            find(row)
            guard tap(row, name) else { continue }
            tap(app.buttons[option].firstMatch, option)
        }
        for name in ["Держать включённым", "ID устройства", "Напомнить об окончании"] {
            flip(name)
            for button in ["Allow", "Разрешить"] where name.hasPrefix("Напомнить") && springboard.buttons[button].waitForExistence(timeout: 2) { springboard.buttons[button].tap(); break }
        }
        shot("settings-low")
        app.swipeDown()
        find(app.buttons["Дополнительно"])
        tap(app.buttons["Дополнительно"], "Дополнительно")
        flip("Фрагментация")
        XCTAssertTrue(app.textFields["Длина"].waitForExistence(timeout: 4), "нет полей фрагментации")
        for name in ["Mux", "Весь трафик в туннель", "Локальная сеть без VPN", "Уведомления Apple без VPN"] { flip(name) }
        shot("advanced")
        app.navigationBars.buttons.firstMatch.tap()
        find(app.buttons["Свои правила"])
        tap(app.buttons["Свои правила"], "Свои правила")
        let field = app.descendants(matching: .any).matching(identifier: "Без VPN").firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("example.org")
        } else {
            XCTFail("нет поля правил")
        }
        shot("rules")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Свои правила"], "Свои правила ещё раз")
        XCTAssertTrue(until(4) { (field.value as? String)?.contains("example.org") == true }, "правило не сохранилось")
        app.navigationBars.buttons.firstMatch.tap()
        find(app.buttons["Журнал"])
        tap(app.buttons["Журнал"], "Журнал")
        XCTAssertTrue(containing("Журнал доступен").waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        find(app.links["Исходный код"].exists ? app.links["Исходный код"] : app.buttons["Исходный код"])
        XCTAssertTrue(containing("Исходный код").exists, "нет ссылки на исходный код")
        tap(app.navigationBars["Настройки"].buttons["Закрыть"], "закрыть настройки")
        XCTAssertTrue(until(4) { !self.app.navigationBars["Настройки"].exists })
    }

    private func find(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeDown(velocity: .slow) }
    }

    private func flip(_ name: String) {
        let row = app.switches[name].firstMatch
        find(row)
        guard row.exists else { return XCTFail("нет переключателя: \(name)") }
        let before = row.value as? String
        let inner = row.switches.firstMatch
        if inner.exists { inner.tap() } else { row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
        XCTAssertTrue(until(3) { row.value as? String != before }, "переключатель не сработал: \(name)")
    }

    func testBig() {
        openServers()
        let begin = Date()
        enter(stand + "/big")
        XCTAssertTrue(app.buttons["Big"].waitForExistence(timeout: 30), "3000 серверов не добавились")
        print("TRIAL big: \(Int(Date().timeIntervalSince(begin))) s")
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("2999")
            XCTAssertTrue(until(6) { self.rows.count == 1 }, "поиск нашёл \(rows.count)")
        } else {
            XCTFail("нет поиска")
        }
    }

    func testMap() {
        addSubscription()
        tap(rows.element(boundBy: 0), "первый сервер")
        Thread.sleep(forTimeInterval: 3)
        shot("map-near")
        let map = app.otherElements["Карта"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 4), "карты нет")
        map.pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        shot("map-zoomed")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.05, thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        shot("map-moved")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).doubleTap()
        openServers()
        app.navigationBars["Серверы"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(until(4) { !self.app.navigationBars["Серверы"].exists }, "экран не закрывается пальцем вниз")
        openServers()
        tap(rows.element(boundBy: 3), "США")
        Thread.sleep(forTimeInterval: 1.4)
        shot("map-flight")
        Thread.sleep(forTimeInterval: 3)
        shot("map-usa")
    }

    func testTrials() {
        let trials = (environment["TRIALS"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        openServers()
        for (index, link) in trials.enumerated() {
            let begin = Date()
            enter(link)
            let failed = app.alerts["Не получилось"]
            _ = until(5) { self.app.activityIndicators.count > 0 || failed.exists || self.rows.count > 0 }
            let isAdded = until(60) { failed.exists || self.rows.count > 0 }
            let time = Int(Date().timeIntervalSince(begin))
            if failed.exists || !isAdded {
                XCTFail("пробная \(index + 1) не добавилась")
                shot("trial-\(index + 1)-fail")
                if failed.exists { failed.buttons["Понятно"].tap() }
                continue
            }
            let isAlive = until(45) { self.alive.count > 0 }
            print("TRIAL \(index + 1): \(time) s, на экране \(rows.count), с пингом \(alive.count)")
            if !isAlive { print("TRIAL \(index + 1): живых не видно") }
            shot("trial-\(index + 1)")
            menu("Удалить")
            tap(app.buttons["Удалить"].firstMatch, "подтвердить удаление")
            _ = until(5) { self.rows.count == 0 }
        }
    }
}
