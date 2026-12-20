import XCTest
@testable import Loi

final class CommandTapTests:XCTestCase {
    private func press(_ key:UInt16=54,_ time:Double=0)->CommandTapRecognizer.Input { .flags(key:key,command:true,otherModifier:false,time:time) }
    private func release(_ key:UInt16=54,_ time:Double=0.1)->CommandTapRecognizer.Input { .flags(key:key,command:false,otherModifier:false,time:time) }
    func testRightCommandTapTwiceProducesExactlyTwoActions() {
        var recognizer=CommandTapRecognizer()
        XCTAssertFalse(recognizer.receive(press()))
        XCTAssertTrue(recognizer.receive(release()))
        XCTAssertFalse(recognizer.receive(press(54,1)))
        XCTAssertTrue(recognizer.receive(release(54,1.1)))
        XCTAssertFalse(recognizer.receive(release(54,1.2)))
    }
    func testLeftCommandDoesNotActivateRightCommandDefault() {
        var recognizer=CommandTapRecognizer()
        XCTAssertFalse(recognizer.receive(press(55)))
        XCTAssertFalse(recognizer.receive(release(55)))
    }
    func testCommandWithTypingMouseOrScrollIsNotDictation() {
        // Every non-modifier activity cancels the candidate without swallowing the event.
        for _ in 0..<3 {
            var recognizer=CommandTapRecognizer()
            _ = recognizer.receive(press())
            XCTAssertFalse(recognizer.receive(.activity))
            XCTAssertFalse(recognizer.receive(release()))
        }
    }
    func testOtherModifiersAndBothCommandKeysCancelGesture() {
        var recognizer=CommandTapRecognizer()
        _ = recognizer.receive(.flags(key:54,command:true,otherModifier:true,time:0))
        XCTAssertFalse(recognizer.receive(release()))
        _ = recognizer.receive(press(54,1))
        _ = recognizer.receive(.flags(key:56,command:true,otherModifier:true,time:1.05))
        _ = recognizer.receive(.flags(key:56,command:true,otherModifier:false,time:1.1))
        XCTAssertFalse(recognizer.receive(release(54,1.2)))
        _ = recognizer.receive(press(54,2))
        _ = recognizer.receive(press(55,2.05))
        _ = recognizer.receive(.flags(key:55,command:true,otherModifier:false,time:2.1))
        XCTAssertFalse(recognizer.receive(release(54,2.2)))
    }
    func testMissingDownLongHoldAndApplicationSwitchCannotStartRecording() {
        var recognizer=CommandTapRecognizer()
        XCTAssertFalse(recognizer.receive(release()))
        _ = recognizer.receive(press())
        XCTAssertFalse(recognizer.receive(release(54,2)))
        _ = recognizer.receive(press(54,3))
        recognizer.reset() // Cmd-Tab/app switch, sleep, secure input or permission change.
        XCTAssertFalse(recognizer.receive(release(54,3.1)))
    }
    func testUserCanChooseLeftCommandOrCustomShortcut() throws {
        var recognizer=CommandTapRecognizer(targetKey:55)
        _ = recognizer.receive(press(55))
        XCTAssertTrue(recognizer.receive(release(55)))
        var config=Configuration()
        config.dictationTrigger = .customShortcut
        config.shortcuts[2]=Shortcut(key:49,modifiers:0x100,label:"⌘Space")
        let reloaded=try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config))
        XCTAssertEqual(reloaded.effectiveDictationTrigger,.customShortcut)
        XCTAssertEqual(reloaded.shortcuts[2],config.shortcuts[2])
        XCTAssertNil(DictationTrigger.customShortcut.keyCode)
    }
    func testCombinedModeUsesSeparateMenuHotkeyAndRightCommandMonitor() throws {
        var config=Configuration()
        config.dictationTrigger = .rightCommandAndMenu
        let saved=try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config))
        var command=CommandTapRecognizer(targetKey:try XCTUnwrap(saved.effectiveDictationTrigger.keyCode))
        XCTAssertFalse(command.receive(press()))
        XCTAssertTrue(command.receive(release()))
        XCTAssertFalse(command.receive(press(55)))
        XCTAssertFalse(command.receive(release(55)))
        XCTAssertEqual(saved.registeredShortcuts[2],Shortcut(key:110,modifiers:0,label:"Menu"))
        XCTAssertEqual(saved.shortcuts,Shortcut.defaults)
    }
    func testMenuToggleSurvivesReloadWithoutOverwritingCustomOrTranslationKeys() throws {
        var config=Configuration()
        let saved=config.shortcuts
        config.dictationTrigger = .contextMenu
        let restored=try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config))
        XCTAssertEqual(restored.registeredShortcuts[2],Shortcut(key:110,modifiers:0,label:"Menu"))
        XCTAssertEqual(restored.toggleBinding,restored.registeredShortcuts[2])
        XCTAssertNil(restored.effectiveDictationTrigger.keyCode)
        XCTAssertEqual(restored.effectiveTranslationShortcut,.translationDefault)
        config.dictationTrigger = .customShortcut
        XCTAssertEqual(config.registeredShortcuts,saved)
        config.dictationTrigger = .rightCommand
        XCTAssertNil(config.toggleBinding)
    }
    func testLegacyConfigurationMigratesToRightCommandWithoutLosingSettings() throws {
        var old=Configuration(); old.gatewayURL="http://127.0.0.1:19999/v1"; old.asrModel="large-v3"; old.polish=false
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(old)) as? [String:Any])
        object.removeValue(forKey:"dictationTrigger")
        let migrated=try JSONDecoder().decode(Configuration.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertEqual(migrated.effectiveDictationTrigger,.rightCommand)
        XCTAssertEqual(migrated.gatewayURL,old.gatewayURL)
        XCTAssertEqual(migrated.asrModel,old.asrModel)
        XCTAssertEqual(migrated.polish,false)
    }
}
