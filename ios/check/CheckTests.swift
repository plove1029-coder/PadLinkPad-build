import XCTest

final class CheckTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var dir: String { env["CHECK_DIR"] ?? "/tmp/padlink-check" }
    private var device: String { env["CHECK_DEVICE"] ?? "device" }
    private let app = XCUIApplication()
    private let master = "iPhone 13 Pro"
    private static var orders = 0

    override func setUp() {
        continueAfterFailure = true
        order("reset")
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        if !name.contains("Home") { app.launchArguments += ["-pipOff", "YES"] }
        app.launch()
        connect()
    }


    func test1Guide() {
        let base = app.launchArguments
        for (size, tag) in [("L", ""), ("S", "-small"), ("XXXL", "-large")] {
            if size != "L" {
                app.terminate()
                app.launchArguments = base + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
                app.launch()
                connect()
            }
            guard openSettings() else { continue }
            let open = app.buttons["사용 안내 다시 보기"]
            reveal(open)
            guard open.exists else { check(false, "안내\(tag): 다시 보기 단추가 있음"); continue }
            open.tap()
            check(text("노트북과 연결하기").waitForExistence(timeout: 5), "안내\(tag): 첫 장이 열림")
            sleep(1)
            shot("guide-1\(tag)")
            for (n, title) in [(2, "권한 허용"), (3, "백그라운드 연결 유지")] {
                app.buttons["다음"].tap()
                sleep(1)
                check(text(title).exists, "안내\(tag): \(n)장 \(title)")
                shot("guide-\(n)\(tag)")
            }
            app.buttons["시작하기"].tap()
            check(gone(app.buttons["시작하기"], 5), "안내\(tag): 시작하기를 누르면 닫힘")
        }
    }

    func test1Home() {
        check(text("노트북과 연결됨").exists, "홈: 노트북과 연결됨")
        check(text("Paper Boats").waitForExistence(timeout: 10), "홈: 지금 곡이 보임")
        sleep(1)
        shot("home-1")
        touchSizes("홈")
        oneLine("홈")

        text("노트북과 연결됨").tap()
        check(text("클립보드 보내기").waitForExistence(timeout: 3), "홈: 연결 카드를 누르면 보내기가 펼쳐짐")
        sleep(1)
        shot("home-send")
        text("노트북과 연결됨").tap()
        check(gone(text("클립보드 보내기"), 3), "홈: 한 번 더 누르면 접힘")

        order("file 4000000 8 여행 영상.mov")
        check(text("여행 영상.mov 받는 중").waitForExistence(timeout: 5), "홈: 큰 파일을 받는 동안 진행 줄이 뜸")
        check(text("초 남음").waitForExistence(timeout: 5), "홈: 남은 시간이 보임")
        shot("home-transfer")
        check(gone(text("받는 중"), 15), "홈: 다 받으면 진행 줄이 사라짐")
        order("file 1000 0 빈 파일.zip")
        let failed = text("파일을 받지 못했어요")
        check(failed.waitForExistence(timeout: 8), "홈: 못 받으면 홈에 뜸")
        sleep(1)
        shot("home-failed")
        app.buttons["확인"].firstMatch.tap()
        check(gone(failed, 3), "홈: 확인을 누르면 사라짐")

        app.swipeUp()
        sleep(1)
        shot("home-2")
    }

    func test1HomeSettings() {
        guard openSettings() else { return }
        for row in ["도움말", "사용 안내 다시 보기", "버전", "진단 기록 보기"] { check(text(row).exists, "설정: \(row) 줄이 있음") }
        let keep = app.switches["백그라운드 연결 유지"]
        check(keep.exists, "설정: 백그라운드 연결 유지 스위치가 있음")
        if device == "pad" { check(keep.value as? String == "1", "설정: 앱을 열면 백그라운드 연결 유지(PIP)가 저절로 켜짐") }
        sleep(1)
        shot("settings")
        touchSizes("설정")
        oneLine("설정")
        order("file 1000 1 메모.txt")
        app.buttons["최근 활동"].firstMatch.tap()
        check(text("파일을 받았어요").waitForExistence(timeout: 8), "설정: 최근 활동에 받은 파일이 보임")
        sleep(4)
        check(app.navigationBars["최근 활동"].exists, "설정: 최근 활동이 저절로 닫히지 않음")
        shot("settings-activity")
        app.navigationBars.buttons.firstMatch.tap()
        check(app.navigationBars["설정"].waitForExistence(timeout: 4), "설정: 되돌아오면 설정")
    }

    func test2Sound() {
        let listen = app.switches["스피커로 사용"], pick = app.staticTexts["AirPlay"]
        reveal(pick)
        guard listen.exists, pick.exists else { check(false, "소리: 듣기 스위치와 AirPlay 줄이 있음"); return }
        check(app.staticTexts[device == "pad" ? "iPad" : "iPhone"].exists, "소리: AirPlay 줄에 이 기기 이름이 보임")
        let at = CGPoint(x: pick.frame.minX + 2, y: pick.frame.midY)
        let over = app.buttons.allElementsBoundByIndex.filter { $0.frame.contains(at) }
        info("소리: AirPlay 줄 왼쪽 끝을 덮는 단추" + (over.isEmpty ? " 없음" : over.map { " 「\($0.label)」 \(Int($0.frame.width))×\(Int($0.frame.height))" }.joined()))
        let before = sends()
        pick.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        sleep(2)
        shot("sound-pick")
        check(sends() > before, "소리: 목록을 열면 노트북에 준비를 부탁함")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        sleep(1)
        listen.tap()
        check(text("에서 재생 중").waitForExistence(timeout: 15),"소리: 스위치를 켜면 소리가 남")
        sleep(2)
        _ = gone(text("동기화하는 중"), 10)
        shot("sound-listen")
        oneLine("소리(듣기)")
        listen.tap()
        check(gone(text("에서 재생 중"), 8), "소리: 스위치를 끄면 재생 중 줄이 사라짐")
        if ((try? String(contentsOfFile: dir + "/laptop.log", encoding: .utf8)) ?? "").contains("목록 닫힘") {
            check(sends() > before + 1, "소리: 고르지 않고 닫으면 10초 뒤 준비를 거둠")
        } else {
            info("소리: 시뮬레이터가 목록 닫힘을 안 알려 준비를 거두는지는 못 봄(기기에서 볼 것)")
        }

        app.terminate()
        app.launchArguments += ["-checkOutput", "LAPTOP-ABC1234", "-speakerOn", "YES"]
        app.launch()
        connect()
        reveal(pick)
        check(app.staticTexts["LAPTOP-ABC1234"].waitForExistence(timeout: 5), "소리: AirPlay 줄에 노트북 이름이 보임")
        sleep(1)
        shot("sound-send")
        oneLine("소리(노트북으로)")
        check(!text("에서 재생 중").exists,"소리: 노트북으로 나가는 동안은 듣지 않음")
        listen.tap()
        sleep(2)
        shot("sound-cutting")
        check(!listen.isEnabled, "소리: 끊는 동안 스위치가 잠김")
        check(text("선택한 뒤 켜 주세요").waitForExistence(timeout: 12), "소리: 못 끊으면 할 일을 알려 줌")
        sleep(1)
        shot("sound-cut-failed")
    }

    private func sends() -> Int { (state()["counts"] as? [String: Any])?["SEND"] as? Int ?? 0 }

    func test3Mixer() {
        guard openMixer() else { return }
        shot("mixer")
        touchSizes("믹서")
        oneLine("믹서")
        let bar = app.sliders[master]
        check(value(bar) == 80, "믹서: 보내는 폰이 노트북 값 80 (보인 값 \(value(bar)))")
        check(!app.sliders["모두"].exists, "믹서: AirPlay로 받는 동안 「모두」는 없음")

        order("record \(device)-slide")
        sleep(1)
        for v in [90, 80, 50, 20] { order("vol air - \(v)"); sleep(2) }
        order("stop")
        check(value(bar) == 20, "믹서: 밖에서 바꾼 값 20을 따라옴 (보인 값 \(value(bar)))")

        order("record \(device)-drag")
        let w = bar.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let from = w.withOffset(CGVector(dx: knob(bar, 20), dy: 0)), to = w.withOffset(CGVector(dx: knob(bar, 70), dy: 0))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: 400, thenHoldForDuration: 0.3)
        sleep(1)
        let dropped = value(bar)
        sleep(2)
        order("stop")
        let after = value(bar), there = laptop(master)
        let near = device == "pad" ? 55...86 : 62...78
        check(near.contains(dropped), "믹서: 70까지 끌면 그 근처 (보인 값 \(dropped), 받는 값 \(near.lowerBound)–\(near.upperBound))")
        check(dropped == after, "믹서: 놓은 뒤 되돌아가지 않음 (\(dropped) → \(after))")
        check(after == there, "믹서: 노트북이 받은 값과 같음 (앱 \(after), 노트북 \(there))")

        order("air off")
        let all = app.sliders["모두"]
        check(all.waitForExistence(timeout: 5), "믹서: AirPlay가 끝나면 「모두」가 나옴")
        sleep(1)
        check(value(all) == 56, "믹서: 「모두」는 제 값 56 (보인 값 \(value(all)))")
        check(!bar.exists && app.buttons["\(master), 스피커로 사용"].exists, "믹서: 그 폰은 기기 줄로 돌아옴")
        shot("mixer-all")
        oneLine("믹서(모두)")
    }

    func test4MixerSwitch() {
        guard openMixer() else { return }
        let sw = app.buttons["iPhone SE, 스피커로 사용"]
        check(sw.exists && sw.value as? String == "끔", "믹서: iPhone SE가 OFF")
        sw.tap()
        check(gone(sw, 1.5), "믹서: 누르면 도는 표시로 바뀜")
        shot("mixer-busy")
        check(sw.waitForExistence(timeout: 8) && sw.value as? String == "켬", "믹서: 켜지면 ON")
        sleep(1)
        check(app.sliders["iPhone SE"].exists, "믹서: 켜지면 막대가 펴짐")
        shot("mixer-on")
        oneLine("믹서(켬)")
        sw.tap()
        sleep(4)
        check(sw.exists && sw.value as? String == "끔" && !app.sliders["iPhone SE"].exists, "믹서: 끄면 OFF 한 줄로 접힘")
        let mute = app.buttons["\(master) 음소거"]
        mute.tap()
        check(app.buttons["\(master) 음소거 해제"].waitForExistence(timeout: 3), "믹서: 음소거됨")
        sleep(1)
        shot("mixer-mute")
        check(!app.buttons["iPhone 13 Pro, 스피커로 사용"].exists, "믹서: AirPlay로 보내는 기기는 ON/OFF가 없음")
    }

    func test5Player() {
        let song = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Paper Boats")).firstMatch
        let any = song.waitForExistence(timeout: 10) ? song : text("Paper Boats")
        reveal(any)
        guard any.exists else { check(false, "음악: 지금 곡 줄이 있음"); return }
        any.tap()
        let close = app.descendants(matching: .any)["플레이어 닫기"]
        for _ in 0..<8 where !close.exists { answerAlert(); usleep(500_000) }
        let mini = { [app] in
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Paper Boats")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        }
        if !close.exists {
            info("음악: 홈 줄로는 음악 화면까지만 열려 작은 플레이어를 누름")
            mini()
        }
        if !close.waitForExistence(timeout: 8) {
            try? app.debugDescription.write(toFile: "\(dir)/player-closed.txt", atomically: true, encoding: .utf8)
            shot("player-closed")
            mini()
            info("음악: 한 번 더 누르면 \(close.waitForExistence(timeout: 8) ? "열림" : "그래도 안 열림")(player-closed.txt)")
            check(false, "음악: 작은 플레이어를 누르면 큰 플레이어가 열림")
        } else {
            check(true, "음악: 큰 플레이어가 열림")
        }
        sleep(2)
        shot("player")
        guard close.exists else { return }
        if tapInPlayer("일시정지") {
            check(becomes("paused"), "음악: 일시정지를 누르면 노트북이 멈춤")
            sleep(3)
            shot("player-paused")
            if tapInPlayer("재생") { check(becomes("playing"), "음악: 재생을 누르면 노트북이 다시 틀음") }
            sleep(3)
        }
        guard tapInPlayer("가사") else { return }
        check(app.buttons["가사 닫기"].waitForExistence(timeout: 4), "음악: 가사를 누르면 가사가 켜짐")
        shot("player-lyrics")
        let hidden = seen("일시정지", 12) { $0 == 0 }
        check(hidden, "음악: 가사를 보면 조종이 저절로 숨음")
        sleep(1)
        shot("player-lyrics-hidden")
        guard hidden else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        check(seen("일시정지", 6) { $0 > 0 }, "음악: 아래쪽을 누르면 조종이 다시 뜸")
        check(playing() == "playing", "음악: 다시 띄운 손은 다른 것을 누르지 않음(노트북 \(playing()))")
        sleep(1)
        shot("player-lyrics-back")
    }


    private func tapInPlayer(_ label: String) -> Bool {
        guard let root = try? app.snapshot() else { check(false, "음악: \(label)을 찾으려 화면을 읽음"); return false }
        func has(_ e: XCUIElementSnapshot) -> Bool { !buttons(label, in: e).isEmpty && inside(e).contains { $0.label == "플레이어 닫기" } }
        var player: XCUIElementSnapshot = root
        while let next = player.children.first(where: has) { player = next }
        let mine = has(player) ? buttons(label, in: player) : [], all = buttons(label, in: root)
        func spots(_ b: [XCUIElementSnapshot]) -> String { b.map { String(format: "%.0f,%.0f", $0.frame.midX, $0.frame.midY) }.joined(separator: " · ") }
        info("음악: 「\(label)」 화면 전체에 \(all.count)개(\(spots(all))), 큰 플레이어에 \(mine.count)개(\(spots(mine)))")
        guard mine.count == 1, let f = mine.first?.frame, app.frame.contains(CGPoint(x: f.midX, y: f.midY)) else {
            try? app.debugDescription.write(toFile: dir + "/tree.txt", atomically: true, encoding: .utf8)
            check(false, "음악: 큰 플레이어에 \(label) 단추가 하나 있음")
            return false
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
        return true
    }

    private func becomes(_ want: String) -> Bool {
        for _ in 0..<30 where playing() != want { usleep(100_000) }
        return playing() == want
    }

    private func seen(_ label: String, _ seconds: Double, _ ok: (Int) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let root = try? app.snapshot(), ok(buttons(label, in: root).count) { return true }
            usleep(300_000)
        } while Date() < end
        return false
    }

    private func inside(_ e: XCUIElementSnapshot) -> [XCUIElementSnapshot] { [e] + e.children.flatMap { inside($0) } }
    private func buttons(_ label: String, in e: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
        inside(e).filter { $0.elementType == .button && $0.label == label }
    }

    private func openMixer() -> Bool {
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "볼륨 믹서")).firstMatch
        reveal(row)
        guard row.exists else { check(false, "홈: 볼륨 믹서 줄이 있음"); return false }
        row.tap()
        let ok = app.sliders[master].waitForExistence(timeout: 10)
        check(ok, "믹서: 열리고 맨 위 막대가 보임")
        sleep(1)
        return ok
    }

    private func openSettings() -> Bool {
        let gear = app.buttons["설정"].firstMatch
        guard gear.waitForExistence(timeout: 5) else { check(false, "홈: 오른쪽 위에 설정이 있음"); return false }
        gear.tap()
        let ok = app.navigationBars["설정"].waitForExistence(timeout: 5)
        check(ok, "설정: 톱니를 누르면 열림")
        return ok
    }

    private func connect() {
        let ready = text("노트북과 연결됨")
        var opened = false
        for i in 0..<60 {
            if ready.exists { return }
            answerAlert()
            if i >= 6, !opened, !app.alerts.firstMatch.exists {
                opened = true
                let json = "{\"port\":45991,\"token\":\"check\",\"hosts\":[\"127.0.0.1\"],\"name\":\"LAPTOP-ABC1234\"}"
                app.open(URL(string: "padlink://lan?d=" + Data(json.utf8).base64EncodedString().replacingOccurrences(of: "=", with: ""))!)
            }
            usleep(500_000)
        }
        shot("not-connected")
        check(false, "노트북에 붙음")
    }

    private func answerAlert() {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = sb.alerts.firstMatch
        guard alert.exists else { return }
        let title = alert.label
        for n in ["전체 접근 허용", "모든 사진에 대한 접근 허용", "앱을 사용하는 동안 허용", "항상 허용으로 변경", "붙여넣기 허용", "허용", "확인", "열기",
                  "Allow Full Access", "Allow Access to All Photos", "Allow While Using App", "Change to Always Allow", "Allow Paste", "Allow", "OK", "Open"] {
            let b = alert.buttons[n]
            if b.exists { b.tap(); info("권한 창: \(title) → \(n)"); usleep(500_000); return }
        }
        info("모르는 창: \(title) / \(alert.buttons.allElementsBoundByIndex.map(\.label))")
        alert.buttons.allElementsBoundByIndex.last?.tap()
    }

    private func text(_ s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    private func reveal(_ e: XCUIElement) {
        for _ in 0..<4 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow); usleep(600_000) }
    }

    private func gone(_ e: XCUIElement, _ seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if !e.exists { return true }; usleep(100_000) }
        return !e.exists
    }

    private func value(_ bar: XCUIElement) -> Int { Int((bar.value as? String ?? "").filter(\.isNumber)) ?? -1 }

    private func knob(_ bar: XCUIElement, _ v: Double) -> Double { 18.5 + (bar.frame.width - 37) * v / 100 }

    private func state() -> [String: Any] {
        guard let d = FileManager.default.contents(atPath: dir + "/state.json") else { return [:] }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }
    private func laptop(_ name: String) -> Int {
        let rows = state()["rows"] as? [[String: Any]] ?? []
        return rows.first { $0["name"] as? String == name }?["vol"] as? Int ?? -1
    }
    private func playing() -> String { state()["music"] as? String ?? "" }

    private func touchSizes(_ place: String) {
        let segments = app.segmentedControls.buttons.allElementsBoundByIndex.map(\.label)
        for b in app.buttons.allElementsBoundByIndex where b.isHittable && !segments.contains(b.label) {
            let f = b.frame
            if f.height < 40 || f.width < 27.5 { info("\(place): 누르는 넓이가 작음 「\(b.label)」 \(Int(f.width))×\(Int(f.height))") }
        }
    }

    private func oneLine(_ place: String) {
        guard let screen = (try? app.snapshot()) ?? (try? app.snapshot()) else { check(false, "\(place): 화면을 읽음"); return }
        var texts: [(label: String, frame: CGRect)] = [], rows: [CGRect] = []
        func walk(_ e: XCUIElementSnapshot) {
            if e.elementType == .navigationBar { return }
            if e.elementType == .staticText { texts.append((e.label, e.frame)) }
            if e.elementType == .button { rows.append(e.frame) }
            e.children.forEach(walk)
        }
        walk(screen)
        check(!texts.isEmpty, "\(place): 화면에서 글을 읽음")
        let tiles = ["확장 화면", "파일 보내기", "클립보드 보내기"]
        let folded = texts.filter { s, f in
            let row = rows.contains { abs($0.minY - f.minY) < 1 && abs($0.height - f.height) < 1 }
            return s.count <= 24 && !s.contains(",") && !s.hasSuffix("요") && !s.hasSuffix(".") && f.height > (tiles.contains(s) ? 95 : row ? 64 : 34)
        }
        check(folded.isEmpty, "\(place): 이름과 숫자가 모두 한 줄" + folded.map { " 「\($0.label)」 \(Int($0.frame.height))pt" }.joined())
    }

    private func order(_ line: String) {
        Self.orders += 1
        let path = "\(dir)/cmd/\(String(format: "%.3f", Date().timeIntervalSince1970))-\(Self.orders)"
        try? line.write(toFile: path + ".tmp", atomically: false, encoding: .utf8)
        try? FileManager.default.moveItem(atPath: path + ".tmp", toPath: path + ".txt")
        for _ in 0..<800 where FileManager.default.fileExists(atPath: path + ".txt") { usleep(50_000) }
    }

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/shots/\(device)-\(name).png"))
    }

    private func check(_ ok: Bool, _ what: String) {
        note(ok ? "PASS" : "FAIL", what)
        if !ok {
            shot("fail-\(Self.orders)-\(what.filter { $0.isLetter || $0.isNumber }.prefix(16))")
            XCTFail(what)
        }
    }

    private func info(_ what: String) { note("INFO", what) }

    private func note(_ kind: String, _ what: String) {
        let path = dir + "/results.tsv", line = Data("\(kind)\t\(device)\t\(what)\n".utf8)
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line); try? h.close() }
        else { FileManager.default.createFile(atPath: path, contents: line) }
    }
}
