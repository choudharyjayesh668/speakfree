import Testing
@testable import SpeakFree

struct AccessibilityPermissionTests {
    @Test func passiveChecksSeeGrantAndRevocationWithoutPrompting() {
        var trusted = false
        var prompts = 0
        var settingsOpened = 0
        let permission = AccessibilityPermission(check: { trusted }, request: { prompts += 1 },
                                                 openSettings: { settingsOpened += 1 })

        #expect(!permission.refresh())
        #expect(!permission.refresh())
        trusted = true
        #expect(permission.refresh())
        trusted = false
        #expect(!permission.refresh())
        #expect(prompts == 0)
        #expect(settingsOpened == 0)
    }

    @Test func setupPromptsOnceUntilTrustChanges() {
        var trusted = false
        var prompts = 0
        var settingsOpened = 0
        let permission = AccessibilityPermission(check: { trusted }, request: { prompts += 1 },
                                                 openSettings: { settingsOpened += 1 })

        #expect(!permission.beginSetup())
        #expect(prompts == 1)
        #expect(!permission.refresh())
        #expect(!permission.beginSetup())
        #expect(prompts == 1)
        #expect(settingsOpened == 1)
        trusted = true
        #expect(permission.refresh())
        #expect(permission.beginSetup())
        #expect(settingsOpened == 1)
        trusted = false
        #expect(!permission.beginSetup())
        #expect(prompts == 2)
    }

    @Test func setupDoesNothingWhenPermissionIsAlreadyGranted() {
        let permission = AccessibilityPermission(check: { true },
            request: { Issue.record("A trusted process must not request permission.") },
            openSettings: { Issue.record("A trusted process must not open System Settings.") })

        #expect(permission.beginSetup())
    }
}
