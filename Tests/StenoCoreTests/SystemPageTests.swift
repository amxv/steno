import StenoCore
import Testing

@Test func everyPermissionLinksToItsOwnPage() {
    let anchors = SystemPage.allCases.map { $0.url.query() }
    #expect(anchors == ["Privacy_Microphone", "Privacy_Accessibility", "Privacy_ScreenCapture", "Privacy_AudioCapture", "Privacy_FilesAndFolders"])
    #expect(SystemPage.allCases.allSatisfy { $0.url.scheme == "x-apple.systempreferences" })
}

@Test func theWordsNameThePageAndARestartWhereMacOSNeedsOne() {
    for page in SystemPage.allCases {
        let problem = Problem("It is off.", missing: page)
        #expect(problem.page == page)
        #expect(problem.text.contains("→ \(page.title)"))
        #expect(problem.text.contains("reopen steno") == [.screenRecording, .systemAudio].contains(page))
    }
}

@Test func aMissingPermissionKeepsItsPageThroughTheSession() {
    var session = DictationSession()
    _ = session.handle(.toggle)
    let problem = Problem("Microphone access is off.", missing: .microphone)
    #expect(session.handle(.failure(problem.text, problem.page)) == [.reset, .error(problem.text, .microphone)])
}
