import XCTest

final class TiMaiUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN"
        ]
        app.launch()
        XCTAssertTrue(
            app.navigationBars["题脉"].waitForExistence(timeout: 15),
            "App did not finish launching to Search tab (题脉) within 15s"
        )
        return app
    }

    private func attachScreenshot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private enum ScrollDirection {
        case down
        case up
    }

    @discardableResult
    private func scrollToElement(
        _ element: XCUIElement,
        in app: XCUIApplication,
        direction: ScrollDirection = .down,
        maxSwipes: Int = 6
    ) -> Bool {
        if element.exists && element.isHittable {
            return true
        }
        let container: XCUIElement
        if app.tables.firstMatch.exists {
            container = app.tables.firstMatch
        } else if app.collectionViews.firstMatch.exists {
            container = app.collectionViews.firstMatch
        } else if app.scrollViews.firstMatch.exists {
            container = app.scrollViews.firstMatch
        } else {
            container = app
        }
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable {
                return true
            }
            if direction == .down {
                container.swipeUp()
            } else {
                container.swipeDown()
            }
            usleep(250_000)
        }
        return element.exists
    }

    private func firstContaining(in query: XCUIElementQuery, substring: String) -> XCUIElement {
        query.matching(NSPredicate(format: "label CONTAINS %@", substring)).firstMatch
    }

    private func tapTile(containing title: String, in app: XCUIApplication) {
        let btn = firstContaining(in: app.buttons, substring: title)
        if btn.waitForExistence(timeout: 5) {
            btn.tap()
            return
        }
        let txt = firstContaining(in: app.staticTexts, substring: title)
        XCTAssertTrue(txt.waitForExistence(timeout: 5), "Could not find tile containing '\(title)'")
        txt.tap()
    }

    // MARK: - Single-Launch Full E2E + App-Switch Stress Test

    func test01_FullAppE2EAndAppSwitchStress() throws {
        let app = launchApp()

        // Phase 1: Cold Launch, Scope Sheet & Text Search
        XCTContext.runActivity(named: "Phase 1: Cold Launch, Scope Sheet & Text Search") { _ in
            let scopeLabel = app.staticTexts["当前搜题范围"]
            XCTAssertTrue(scopeLabel.waitForExistence(timeout: 8), "Expected scope bar on search tab")

            let sampleBank = firstContaining(in: app.staticTexts, substring: "题脉体验示例题库")
            XCTAssertTrue(sampleBank.waitForExistence(timeout: 8), "Sample bank should appear after initial seeding")

            attachScreenshot("01_search_tab.png")

            // Open and close scope sheet
            let scopeFilterButton = app.navigationBars["题脉"].buttons["筛选搜题范围"]
            XCTAssertTrue(scopeFilterButton.waitForExistence(timeout: 5), "Scope filter toolbar button missing")
            scopeFilterButton.tap()
            XCTAssertTrue(app.navigationBars["搜题范围"].waitForExistence(timeout: 5), "Scope sheet did not open")
            app.navigationBars["搜题范围"].buttons["完成"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            // Search for "CPU"
            let searchField = app.searchFields.firstMatch
            XCTAssertTrue(searchField.waitForExistence(timeout: 5), "Search field not found")
            searchField.tap()
            searchField.typeText("CPU")

            let cpuMatch = firstContaining(in: app.staticTexts, substring: "中央处理器")
            XCTAssertTrue(cpuMatch.waitForExistence(timeout: 10), "Search for 'CPU' did not return '中央处理器'")

            attachScreenshot("02_search_results.png")

            // Clear / cancel search and verify home grid returns
            let cancelZh = app.buttons["取消"]
            let cancelEn = app.buttons["Cancel"]
            if cancelZh.exists && cancelZh.isHittable {
                cancelZh.tap()
            } else if cancelEn.exists && cancelEn.isHittable {
                cancelEn.tap()
            } else if searchField.buttons.firstMatch.exists {
                searchField.buttons.firstMatch.tap()
            }
            XCTAssertTrue(
                app.staticTexts["离线搜题方式"].waitForExistence(timeout: 5),
                "Search home grid did not return after clearing search"
            )
        }

        // Phase 2: Lazy-PiP Regression & Shortcut Local Test
        XCTContext.runActivity(named: "Phase 2: Lazy-PiP Regression & Shortcut Local Test") { _ in
            tapTile(containing: "录屏悬浮", in: app)
            let screenNav = app.navigationBars["录屏悬浮查题"]
            XCTAssertTrue(screenNav.waitForExistence(timeout: 5), "Screen recognition sheet did not open")

            let startBtn = app.buttons["开启"]
            let stopAllBtn = firstContaining(in: app.buttons, substring: "停止全部悬浮与后台保活")
            XCTAssertTrue(startBtn.waitForExistence(timeout: 5), "Local receiver should NOT auto-start on launch ('开启' button expected)")
            XCTAssertFalse(stopAllBtn.exists, "Stop-all button should NOT exist when listener/PiP are idle")

            let readyStatus = app.staticTexts["就绪"]
            scrollToElement(readyStatus, in: app, direction: .down, maxSwipes: 4)
            XCTAssertTrue(readyStatus.exists, "PiP status should be '就绪' (lazy initialization check)")

            attachScreenshot("03_screen_rec_sheet.png")

            // Start listener and verify teardown
            scrollToElement(startBtn, in: app, direction: .up, maxSwipes: 4)
            XCTAssertTrue(startBtn.waitForExistence(timeout: 5))
            startBtn.tap()
            XCTAssertTrue(stopAllBtn.waitForExistence(timeout: 8), "Expected '停止全部悬浮与后台保活' after tapping '开启'")

            stopAllBtn.tap()
            XCTAssertTrue(startBtn.waitForExistence(timeout: 8), "Expected '开启' to reappear after teardown")

            screenNav.buttons["关闭"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            // Shortcut guide sheet & local match test
            tapTile(containing: "快捷指令", in: app)
            let shortcutNav = app.navigationBars["快捷指令搜题"]
            XCTAssertTrue(shortcutNav.waitForExistence(timeout: 5), "Shortcut guide sheet did not open")

            let testMatchBtn = app.buttons["立即测试匹配"]
            scrollToElement(testMatchBtn, in: app, direction: .down, maxSwipes: 6)
            XCTAssertTrue(testMatchBtn.waitForExistence(timeout: 5), "Could not find '立即测试匹配' button")
            testMatchBtn.tap()

            let matchOutput = firstContaining(in: app.staticTexts, substring: "中央处理器")
            scrollToElement(matchOutput, in: app, direction: .down, maxSwipes: 3)
            XCTAssertTrue(matchOutput.waitForExistence(timeout: 6), "Shortcut local test did not match '中央处理器'")
            app.swipeUp()

            attachScreenshot("04_shortcut_guide.png")

            shortcutNav.buttons["关闭"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))
        }

        // Phase 3: Library, Practice & Mock Exam
        XCTContext.runActivity(named: "Phase 3: Library, Practice & Mock Exam") { _ in
            app.tabBars.buttons["题库"].tap()
            XCTAssertTrue(app.navigationBars["题库"].waitForExistence(timeout: 5), "Library tab did not open")

            let sampleBank = firstContaining(in: app.staticTexts, substring: "题脉体验示例题库")
            XCTAssertTrue(sampleBank.waitForExistence(timeout: 8), "Sample bank missing in Library tab")

            attachScreenshot("05_library_tab.png")

            // Open bank detail
            sampleBank.tap()
            XCTAssertTrue(app.navigationBars["题库详情"].waitForExistence(timeout: 5), "BankDetailView did not open")

            attachScreenshot("06_bank_detail.png")

            // Sequential practice flow
            let practiceBtn = firstContaining(in: app.buttons, substring: "顺序练习")
            if practiceBtn.waitForExistence(timeout: 4) {
                practiceBtn.tap()
            } else {
                let practiceText = firstContaining(in: app.staticTexts, substring: "顺序练习")
                XCTAssertTrue(practiceText.waitForExistence(timeout: 5))
                practiceText.tap()
            }

            let counter = firstContaining(in: app.staticTexts, substring: "第 1 / 8 题")
            XCTAssertTrue(counter.waitForExistence(timeout: 6), "Expected question counter '第 1 / 8 题'")

            // Q1 of sample bank is "中华人民共和国首都是哪座城市？" -> answer B ("北京")
            let optionBeijing = firstContaining(in: app.buttons, substring: "北京")
            if optionBeijing.waitForExistence(timeout: 4) {
                optionBeijing.tap()
            } else {
                let optionB = firstContaining(in: app.buttons, substring: "B")
                if optionB.exists {
                    optionB.tap()
                }
            }

            let favBtn = firstContaining(in: app.buttons, substring: "收藏")
            if favBtn.exists && favBtn.isHittable {
                favBtn.tap()
            }

            attachScreenshot("07_exercise_practice.png")

            // Back to BankDetailView
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["题库详情"].waitForExistence(timeout: 5), "Failed to navigate back to BankDetailView")

            // Mock exam flow
            let examBtn = firstContaining(in: app.buttons, substring: "模拟考试")
            if examBtn.waitForExistence(timeout: 4) {
                examBtn.tap()
            } else {
                let examText = firstContaining(in: app.staticTexts, substring: "模拟考试")
                XCTAssertTrue(examText.waitForExistence(timeout: 5))
                examText.tap()
            }

            let answerCardBtn = app.buttons["答题卡"]
            XCTAssertTrue(answerCardBtn.waitForExistence(timeout: 8), "Answer card button missing in mock exam")
            answerCardBtn.tap()
            XCTAssertTrue(app.navigationBars["答题卡"].waitForExistence(timeout: 6), "Answer card sheet did not open")

            app.buttons["交卷"].tap()
            XCTAssertTrue(app.navigationBars["考试结算"].waitForExistence(timeout: 8), "ExamResultView did not open")

            attachScreenshot("08_exam_result.png")

            let backToBankBtn = app.buttons["返回题库"]
            scrollToElement(backToBankBtn, in: app, direction: .down, maxSwipes: 6)
            XCTAssertTrue(backToBankBtn.waitForExistence(timeout: 5), "Could not find '返回题库' button")
            backToBankBtn.tap()
            XCTAssertTrue(app.navigationBars["题库详情"].waitForExistence(timeout: 8), "Failed to return to BankDetailView after exam")

            // Pop BankDetailView back to root Library tab so Phase 5 checks root "题库"
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["题库"].waitForExistence(timeout: 5), "Failed to pop back to root Library tab")
        }

        // Phase 4: Settings, Offline AI-OFF & Backup
        XCTContext.runActivity(named: "Phase 4: Settings, Offline AI-OFF & Backup") { _ in
            app.tabBars.buttons["设置"].tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5), "Settings tab did not open")

            attachScreenshot("09_settings_top.png")

            // Verify BYOK AI toggle defaults to OFF ("0")
            let aiSwitch = firstContaining(in: app.switches, substring: "启用可选 AI 增强")
            scrollToElement(aiSwitch, in: app, direction: .down, maxSwipes: 6)
            XCTAssertTrue(aiSwitch.waitForExistence(timeout: 5), "AI toggle switch not found")
            XCTAssertEqual(aiSwitch.value as? String, "0", "AI BYOK toggle must default to OFF")

            // Verify version and OCR engine metadata
            let versionText = app.staticTexts["1.0.1 (Build 2)"]
            scrollToElement(versionText, in: app, direction: .down, maxSwipes: 6)
            XCTAssertTrue(versionText.exists, "Expected version '1.0.1 (Build 2)' in Settings")

            let ocrText = app.staticTexts["Apple Vision（离线）"]
            scrollToElement(ocrText, in: app, direction: .down, maxSwipes: 3)
            XCTAssertTrue(ocrText.exists, "Expected OCR engine 'Apple Vision（离线）' in Settings")

            attachScreenshot("10_settings_bottom.png")

            // Open Backup & Restore view
            let backupLink = firstContaining(in: app.buttons, substring: "本地备份与恢复")
            let backupLabel = firstContaining(in: app.staticTexts, substring: "本地备份与恢复")
            if scrollToElement(backupLink, in: app, direction: .up, maxSwipes: 4) {
                backupLink.tap()
            } else if scrollToElement(backupLink, in: app, direction: .down, maxSwipes: 4) {
                backupLink.tap()
            } else {
                scrollToElement(backupLabel, in: app, direction: .up, maxSwipes: 4)
                XCTAssertTrue(backupLabel.waitForExistence(timeout: 5), "Backup link not found")
                backupLabel.tap()
            }

            XCTAssertTrue(app.navigationBars["备份与恢复"].waitForExistence(timeout: 5), "BackupRestoreView did not open")
            attachScreenshot("11_backup_restore.png")

            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        }

        // Phase 5: 3-Cycle App-Switch & Background Stress Test
        XCTContext.runActivity(named: "Phase 5: 3-Cycle App-Switch & Background Stress Test") { _ in
            app.tabBars.buttons["搜题"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            let systemSettings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
            let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

            // Cycle 1: Idle state -> Home -> Settings -> back to TiMai
            XCUIDevice.shared.press(.home)
            systemSettings.activate()
            XCTAssertTrue(systemSettings.wait(for: .runningForeground, timeout: 10), "Settings failed to enter foreground (cycle 1)")
            systemSettings.swipeUp()
            Thread.sleep(forTimeInterval: 1.5)

            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "TiMai failed to return to foreground (cycle 1)")
            app.tabBars.buttons["题库"].tap()
            XCTAssertTrue(app.navigationBars["题库"].waitForExistence(timeout: 5))
            app.tabBars.buttons["设置"].tap()
            XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
            app.tabBars.buttons["搜题"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            // Cycle 2: Active background loopback listener + SilentAudioKeeper -> Home -> Safari -> back to TiMai
            tapTile(containing: "录屏悬浮", in: app)
            let screenNav = app.navigationBars["录屏悬浮查题"]
            XCTAssertTrue(screenNav.waitForExistence(timeout: 5))
            let startBtn = app.buttons["开启"]
            XCTAssertTrue(startBtn.waitForExistence(timeout: 5))
            startBtn.tap()
            let stopAllBtn = firstContaining(in: app.buttons, substring: "停止全部悬浮与后台保活")
            XCTAssertTrue(stopAllBtn.waitForExistence(timeout: 8))
            screenNav.buttons["关闭"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            XCUIDevice.shared.press(.home)
            safari.activate()
            XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10), "Safari failed to enter foreground (cycle 2)")
            Thread.sleep(forTimeInterval: 1.5)

            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "TiMai failed to return to foreground (cycle 2)")
            app.tabBars.buttons["题库"].tap()
            XCTAssertTrue(app.navigationBars["题库"].waitForExistence(timeout: 5))
            app.tabBars.buttons["搜题"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            // Cycle 3: Post-teardown state -> Home -> Settings -> back to TiMai -> live search check
            tapTile(containing: "录屏悬浮", in: app)
            XCTAssertTrue(screenNav.waitForExistence(timeout: 5))
            XCTAssertTrue(stopAllBtn.waitForExistence(timeout: 5))
            stopAllBtn.tap()
            XCTAssertTrue(startBtn.waitForExistence(timeout: 8))
            screenNav.buttons["关闭"].tap()
            XCTAssertTrue(app.navigationBars["题脉"].waitForExistence(timeout: 5))

            XCUIDevice.shared.press(.home)
            systemSettings.activate()
            XCTAssertTrue(systemSettings.wait(for: .runningForeground, timeout: 10), "Settings failed to enter foreground (cycle 3)")
            Thread.sleep(forTimeInterval: 1.5)

            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "TiMai failed to return to foreground (cycle 3)")

            let searchField = app.searchFields.firstMatch
            XCTAssertTrue(searchField.waitForExistence(timeout: 5))
            searchField.tap()
            searchField.typeText("CPU")

            let cpuMatch = firstContaining(in: app.staticTexts, substring: "中央处理器")
            XCTAssertTrue(cpuMatch.waitForExistence(timeout: 10), "App unresponsive or search broken after 3 app-switch cycles")

            attachScreenshot("12_after_app_switch_stress.png")
        }
    }
}
