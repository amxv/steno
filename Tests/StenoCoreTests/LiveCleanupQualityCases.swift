import Foundation
import StenoCore

// Synthetic long-form dictation in the shape the speech model produces when a
// speaker thinks out loud: pauses become ellipses, stray fillers and sentence
// fragments, with homophones, false starts and misheard product names, plus
// the grammar mistakes and misspoken words cleanup must turn into polished
// English. Keep these mistakes out of the prompt's own examples, so the cases
// test the rule rather than a memorized phrase.
// Keep real user transcripts out of the repository. Put them in a local JSON
// file and pass its path in STENO_LIVE_CLEANUP_CASES instead.

private let migration = """
last week we moved the backend off of hero coo since  the bills kept going up.  Um...  we...  didn't want another year of that.  and the plan was to move the whole thing to fly dot io in one afternoon.  It worked and we moved this the main services and the same  deploy flow, which is  push a commit, run the tests on get hub actions, ship the build quickly.  To production.  And...  Now it's running and  it's actually cheaper then Heroku and  faster.  Have a much...  shorter cold start.  and its all in one config file so its not of the hassle of the old dashboard.  For the database we chose  Yeah.  Postgres 17  which handles about 2,000  queries per second  and The nice thing is we can keep tuning it.
"""

private let migrationExcludes = ["...", "…", "Um", "hero coo", "get hub", "moved this the", "then Heroku", "its all", "so its ",
                                 "not of the", "not none", "chose Yeah", "chose, yeah"]

let qualityCases: [CorpusCase] = [
    .init(name: "thinking out loud", raw: migration,
          contains: ["Heroku", "bills kept going up", "another year", "fly.io", "one afternoon", "main services",
                     "deploy flow", "GitHub Actions", "production", "cheaper than Heroku", "shorter cold start",
                     "it's all in one config file", "hassle", "Postgres 17", "queries per second", "keep tuning it"],
          excludes: migrationExcludes, exactExcludes: ["and The nice", "To production.", "Have a much"], capitalized: true, words: 80...140),
    .init(name: "pause fragments", raw: "i pushed the fix.  And...  its working now but the deploy took longer then expected.  Like...  ten minutes.  and The logs look clean",
          contains: ["pushed the fix", "it's working now", "longer than expected", "ten minutes", "the logs look clean"],
          excludes: ["...", "…"], exactExcludes: ["and The", "Like ten"], capitalized: true),
    .init(name: "trailing condition", raw: "we could cache the thumbnails  on disk.  if there's room.  Just check with me before you change the schema.",
          contains: ["cache the thumbnails on disk", "if there's room", "check with me before you change the schema"],
          excludes: ["disk. If there's room."], capitalized: true),
    .init(name: "restart and doubled word", raw: "and the nice part is the export which has...  which sends the file straight to the printer  and adding nicer nicer templates later",
          contains: ["export", "sends the file straight to the printer", "nicer templates"],
          excludes: ["which has", "nicer nicer", "..."], capitalized: true),
    .init(name: "multi-word vocabulary", raw: "I stopped paying for paper trail.  And...  Paper Trayl never synced my notes anyway",
          vocabulary: ["Papertrail"], contains: ["Papertrail"], excludes: ["paper trail", "Trayl", "..."], capitalized: true)
] + mistakeCases

/// Deliberate mistakes in the shape a speaker makes them, several to a dictation
/// and mixed with fillers and pauses. Each must come out as correct English.
let mistakeCases: [CorpusCase] = [
    .init(name: "wrong prepositions", raw: "okay so I was thinking on the problem since the morning and um I am agree with you that we should focus in the onboarding first.  The users are complaining for the signup flow since weeks and it depends of how fast we can ship the fix",
          contains: ["onboarding", "signup flow", "ship the fix"],
          excludes: ["thinking on the problem", "I am agree", "focus in the", "complaining for", "since weeks", "depends of", "um"], capitalized: true),
    .init(name: "wrong word forms", raw: "yesterday I have went to the client office and they was very happy with the demo but the manager he don't understood why the export take so long, so I explain him that it depend on the file size",
          contains: ["client", "demo", "manager", "export", "file size"],
          excludes: ["have went", "they was", "he don't", "don't understood", "the manager he", "explain him", "it depend on", "export take so long"], capitalized: true),
    .init(name: "broken construction", raw: "the thing is that the reason why we can't release it's because the tests which they are flaky.  And also the docs, nobody updated them.  so what I'm saying is that to fix the tests first then docs then we release",
          contains: ["release", "tests", "flaky", "docs"],
          excludes: ["which they are", "it's because", "the docs, nobody updated them", "is that to fix"], capitalized: true),
    .init(name: "misspoken words", raw: "can you remember me to call the dentist tomorrow, and honestly I was so boring in that meeting that I almost fall asleep, I give the notes to you on friday",
          contains: ["remind me", "dentist", "bored", "fell asleep", "Friday"], excludes: ["remember me", "so boring", "I give the notes"], capitalized: true),
    .init(name: "tangled meaning", raw: "the more we are waiting the more expensive is getting it, so we should to book the flights today, not the hotel, the hotel we can book it later when we know the dates",
          contains: ["flights", "today", "hotel", "later", "dates"],
          excludes: ["more we are waiting", "expensive is getting", "should to book", "the hotel we can book it"], capitalized: true),
    .init(name: "articles and plurals", raw: "we have three meeting tomorrow and I need a informations about each of them before the lunch, especially for the one with a investors",
          contains: ["three meetings", "investors", "before lunch"],
          excludes: ["three meeting ", "a informations", "the lunch", "a investors"], capitalized: true),
    .init(name: "kind of filler", raw: "so I kind of think we should kind of move the launch to next week because the the onboarding is kind of broken and sort of confusing",
          contains: ["move the launch to next week", "onboarding", "broken", "confusing"], excludes: ["kind of", "sort of", "the the"], capitalized: true),
    .init(name: "kind of as a type", raw: "what kind of database should we use for this and kind of how many users do we expect",
          contains: ["what kind of database", "how many users"], excludes: ["and kind of how"], capitalized: true, question: true),
    .init(name: "comparatives and agreement", raw: "honestly the new version is more faster and more easier to use than the old one.  And...  it use less memory but the battery drain are still a problem",
          contains: ["faster", "easier", "less memory", "battery drain"],
          excludes: ["more faster", "more easier", "it use ", "drain are", "..."], capitalized: true)
]

/// Optional private cases, for example real transcripts kept out of the repository.
func privateCorpusCases() throws -> [CorpusCase] {
    guard let path = ProcessInfo.processInfo.environment["STENO_LIVE_CLEANUP_CASES"], !path.isEmpty else { return [] }
    return try JSONDecoder().decode([CorpusCase].self, from: Data(contentsOf: URL(filePath: path)))
}
