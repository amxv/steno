import Foundation
import Testing
import StenoCore

@Test func spellsWordsPhrasesAndCanonicalTermsLiterally() {
    let replacer = DictionaryReplacer(entries: [
        .init(term: "Quorvex", soundsLike: ["core vex", "querveyx"]),
        .init(term: "C++", soundsLike: ["c plus plus"]),
        .init(term: "$1", soundsLike: ["dollar one"])
    ])
    #expect(replacer.apply(to: "CORE VEX and querveyx, then quorvex.") == "Quorvex and Quorvex, then Quorvex.")
    #expect(replacer.apply(to: "try core  vex in c++ and c plus plus, dollar one") == "try Quorvex in C++ and C++, $1")
    let untouched = "score vex and core vexation, pre_querveyx and querveyx17"
    #expect(replacer.apply(to: untouched) == untouched)
    #expect(DictionaryReplacer(entries: []).apply(to: untouched) == untouched)
}

@Test func longerVariantsWinWithoutCascadingOrOverwritingEarlierReplacements() {
    let replacer = DictionaryReplacer(entries: [
        .init(term: "WestLake", soundsLike: ["west lake"]),
        .init(term: "LakeDistrict", soundsLike: ["lake district"]),
        .init(term: "WestLakeOffice", soundsLike: ["west lake office"]),
        .init(term: "Office", soundsLike: ["WestLake"])
    ])
    #expect(replacer.apply(to: "west lake office and west lake district") == "WestLakeOffice and west LakeDistrict")
    #expect(replacer.apply(to: "west lake plus westlake") == "WestLake plus WestLake")
}

@Test func longTermsAlsoMatchWhenTheTranscriptSplitsThem() {
    let replacer = DictionaryReplacer(entries: [
        .init(term: "Papertrail"), .init(term: "KubePilot", soundsLike: ["cube pilot"]), .init(term: "Loki"), .init(term: "C++ Pro")
    ])
    #expect(replacer.apply(to: "paper trail and Paper  Trail, papertrail") == "Papertrail and Paper  Trail, Papertrail")
    #expect(replacer.apply(to: "kube pilot, cube pilot, Kube Pilot") == "KubePilot, KubePilot, KubePilot")
    // Short terms, terms with spaces or symbols, near misses and longer words stay as they are.
    #expect(replacer.apply(to: "lo ki, paper trayl, paper trails, mypaper trail") == "lo ki, paper trayl, paper trails, mypaper trail")
}

@Test func vocabularyIncludesEveryTermUpToCapAndOmitsEmptyBlock() {
    let target = CleanupTarget(name: "Notes", style: .plain)
    #expect(!CleanupPrompt.system(target: target, vocabulary: []).contains("8. Vocabulary"))
    let terms = (1...501).map { "Term-\($0)!" }
    let prompt = CleanupPrompt.system(target: target, vocabulary: terms)
    for term in terms.prefix(500) { #expect(prompt.contains("\n- " + term)) }
    #expect(!prompt.contains(terms[500]))
}

@Test func dictionaryRoundTripsAndProtectsNewerDocuments() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = DictionaryStore(file: dir.appending(path: "dictionary.json"))
    #expect(try store.load().isEmpty)
    let first = DictionaryEntry(term: "Quorvex", soundsLike: ["core vex"])
    try store.save([first])
    #expect(try store.load() == [first])
    let empty = Data(#"{"schemaVersion":1}"#.utf8)
    try empty.write(to: store.file)
    #expect(try store.load().isEmpty)
    let future = Data(#"{"schemaVersion":2,"entries":"different"}"#.utf8)
    try future.write(to: store.file)
    #expect(throws: DictionaryStore.DictionaryError.self) { try store.load() }
    #expect(throws: DictionaryStore.DictionaryError.self) { try store.save([]) }
    #expect(try Data(contentsOf: store.file) == future)
}
