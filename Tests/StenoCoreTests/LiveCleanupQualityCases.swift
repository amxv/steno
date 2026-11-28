import Foundation
import StenoCore

// Synthetic long-form dictation in the shape the speech model produces when a
// speaker thinks out loud: pauses become ellipses, stray fillers and sentence
// fragments, with homophones, false starts and misheard product names.
// Keep real user transcripts out of the repository. Put them in a local JSON
// file and pass its path in STENO_LIVE_CLEANUP_CASES instead.

private let migration = """
last week we moved the backend off of hero coo since  the bills kept going up.  Um...  we...  didn't want another year of that.  and the plan was to move the whole thing to fly dot io in one afternoon.  It worked and we moved this the main services and the same  deploy flow, which is  push a commit, run the tests on get hub actions, ship the build quickly.  To production.  And...  Now it's running and  it's actually cheaper then Heroku and  faster.  Have a much...  shorter cold start.  and its all in one config file so its not of the hassle of the old dashboard.  For the database we chose  Yeah.  Postgres 17  which handles about 2,000  queries per second  and The nice thing is we can keep tuning it.
"""

private let migrationExcludes = ["...", "…", "Um", "hero coo", "get hub", "moved this the", "then Heroku", "its all", "so its ",
                                 "not of the", "chose Yeah", "chose, yeah"]

let qualityCases: [CorpusCase] = [
    .init(name: "thinking out loud", raw: migration,
          contains: ["Heroku", "bills kept going up", "another year", "fly.io", "one afternoon", "main services",
                     "deploy flow", "GitHub Actions", "production", "cheaper than Heroku", "shorter cold start",
                     "it's all in one config file", "hassle", "Postgres 17", "queries per second", "keep tuning it"],
          excludes: migrationExcludes, exactExcludes: ["and The nice", "To production.", "Have a much"], capitalized: true, words: 80...140),
    .init(name: "pause fragments", raw: "i pushed the fix.  And...  its working now but the deploy took longer then expected.  Like...  ten minutes.  and The logs look clean",
          contains: ["pushed the fix", "it's working now", "longer than expected", "ten minutes", "the logs look clean"],
          excludes: ["...", "…"], exactExcludes: ["and The"], capitalized: true),
    .init(name: "trailing condition", raw: "we could cache the thumbnails  on disk.  if there's room.  Just check with me before you change the schema.",
          contains: ["cache the thumbnails on disk", "if there's room", "check with me before you change the schema"],
          excludes: ["disk. If there's room."], capitalized: true),
    .init(name: "restart and doubled word", raw: "and the nice part is the export which has...  which sends the file straight to the printer  and adding nicer nicer templates later",
          contains: ["export", "sends the file straight to the printer", "nicer templates"],
          excludes: ["which has", "nicer nicer", "..."], capitalized: true),
    .init(name: "multi-word vocabulary", raw: "I stopped paying for paper trail.  And...  Paper Trayl never synced my notes anyway",
          vocabulary: ["Papertrail"], contains: ["Papertrail"], excludes: ["paper trail", "Trayl", "..."], capitalized: true)
]

/// Optional private cases, for example real transcripts kept out of the repository.
func privateCorpusCases() throws -> [CorpusCase] {
    guard let path = ProcessInfo.processInfo.environment["STENO_LIVE_CLEANUP_CASES"], !path.isEmpty else { return [] }
    return try JSONDecoder().decode([CorpusCase].self, from: Data(contentsOf: URL(filePath: path)))
}
