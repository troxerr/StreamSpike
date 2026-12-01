import Foundation
import Network
import Testing
@testable import StreamSpikeKit

// MARK: - URLs

@Suite("StreamURL")
struct StreamURLTests {
    @Test func youtubeForms() {
        for text in ["https://www.youtube.com/watch?v=dQw4w9WgXcQ", "youtu.be/dQw4w9WgXcQ?t=5",
                     "https://youtube.com/live/dQw4w9WgXcQ", "https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=x"] {
            let url = StreamURL.parse(text)
            #expect(url?.platform == .youtube, "\(text)")
            #expect(url?.id == "dQw4w9WgXcQ", "\(text)")
        }
        #expect(StreamURL.parse("https://www.youtube.com/watch?v=short") == nil)
    }

    @Test func twitchLinks() {
        let vod = StreamURL.parse("https://www.twitch.tv/videos/2937522247")
        #expect(vod?.platform == .twitch && vod?.kind == .vod && vod?.id == "2937522247")
        let channel = StreamURL.parse("twitch.tv/Shroud")
        #expect(channel?.kind == .live && channel?.id == "shroud")
        #expect(StreamURL.parse("https://kick.com/video/abc-123") == nil)
        #expect(StreamURL.parse("https://kick.com/xqc") == nil)
        #expect(StreamURL.parse("https://example.com/watch?v=dQw4w9WgXcQ") == nil)
        #expect(StreamURL.parse("") == nil)
    }

    @Test func timestampLinks() {
        let youtube = StreamURL.parse("youtu.be/dQw4w9WgXcQ")!
        #expect(youtube.link(at: 125.9) == "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=125s")
        let twitch = StreamURL.parse("twitch.tv/videos/99")!
        #expect(twitch.link(at: 3725) == "https://www.twitch.tv/videos/99?t=1h2m5s")
        #expect(twitch.supports(.vod) && !twitch.supports(.live))
        #expect(youtube.supports(.live))
    }
}

// MARK: - Spike detection

@Suite("SpikeDetector")
struct SpikeDetectorTests {
    /// 3 messages per 10 s with a little wobble, for `minutes`.
    func background(minutes: Int) -> [ChatMessage] {
        var messages: [ChatMessage] = []
        for bucket in 0..<(minutes * 6) {
            let n = 3 + (bucket % 3)
            for k in 0..<n {
                messages.append(ChatMessage(time: Double(bucket * 10) + Double(k), author: "a", text: "hello"))
            }
        }
        return messages
    }

    func burst(at time: Double, count: Int, text: String = "KEKW") -> [ChatMessage] {
        (0..<count).map { ChatMessage(time: time + Double($0) * 10 / Double(count), author: "b", text: text) }
    }

    @Test func findsABurstAndPairsItsTime() {
        let messages = background(minutes: 10) + burst(at: 400, count: 60)
        let analysis = SpikeDetector.analyze(messages: messages, settings: SpikeSettings(), duration: 600)
        #expect(analysis.buckets.count == 60)
        #expect(analysis.spikes.count == 1)
        let spike = analysis.spikes[0]
        #expect(spike.time == 400)
        #expect(spike.zScore > 2.5)
        #expect(spike.messageCount >= 60)
        #expect(spike.topEmotes.first?.name == "KEKW")
    }

    @Test func flatChatHasNoSpikes() {
        let analysis = SpikeDetector.analyze(messages: background(minutes: 10), settings: SpikeSettings())
        #expect(analysis.spikes.isEmpty)
    }

    @Test func messageFloorBlocksSmallBursts() {
        // 8 messages is far above a quiet baseline, but under the floor of 10.
        let messages = background(minutes: 10).filter { $0.time < 300 } + burst(at: 400, count: 8)
        var settings = SpikeSettings()
        #expect(SpikeDetector.analyze(messages: messages, settings: settings).spikes.isEmpty)
        settings.minMessages = 5
        #expect(!SpikeDetector.analyze(messages: messages, settings: settings).spikes.isEmpty)
    }

    @Test func hypeKeywordsLiftTheScore() {
        let plain = background(minutes: 10) + burst(at: 400, count: 14, text: "hello")
        let hype = background(minutes: 10) + burst(at: 400, count: 14, text: "KEKW")
        let plainZ = SpikeDetector.analyze(messages: plain, settings: SpikeSettings()).buckets[40].z
        let hypeZ = SpikeDetector.analyze(messages: hype, settings: SpikeSettings()).buckets[40].z
        #expect(hypeZ > plainZ)
    }

    @Test func neighbouringBucketsMergeIntoOneSpike() {
        let messages = background(minutes: 10) + burst(at: 400, count: 60) + burst(at: 410, count: 50)
        let analysis = SpikeDetector.analyze(messages: messages, settings: SpikeSettings())
        #expect(analysis.spikes.count == 1)
        #expect(analysis.spikes[0].runEnd - analysis.spikes[0].runStart >= 20)
    }

    @Test func rankedByZScore() {
        let messages = background(minutes: 20) + burst(at: 400, count: 40) + burst(at: 900, count: 120)
        let spikes = SpikeDetector.analyze(messages: messages, settings: SpikeSettings()).spikes
        #expect(spikes.count == 2)
        #expect(spikes[0].time == 900)
    }

    @Test func emoteDetection() {
        let matcher = KeywordMatcher(SpikeSettings().hypeKeywords)
        #expect(matcher.emotes(in: "KEKW that was PogChamp wow").sorted() == ["KEKW", "PogChamp"])
        #expect(matcher.emotes(in: "w").contains("W"))
        #expect(matcher.emotes(in: "what????").contains("???"))
        #expect(matcher.emotes(in: "hello there friend").isEmpty)
        #expect(matcher.weight(of: "clip it!") == 2.0)
        #expect(matcher.weight(of: "nothing here") == 1.0)
    }
}

// MARK: - Transcripts

@Suite("Transcripts")
struct TranscriptTests {
    @Test func parsesTranscriptAPIJSON() {
        let json = #"[[{"text": "hello\nworld", "start": 1.5, "duration": 2.0}, {"text": "  ", "start": 4, "duration": 1}]]"#
        let segments = TranscriptParsers.youtubeTranscriptAPI(json)
        #expect(segments == [TranscriptSegment(start: 1.5, end: 3.5, text: "hello world")])
    }

    @Test func parsesJSON3() {
        let json = #"{"events":[{"tStartMs":1000,"dDurationMs":2000,"segs":[{"utf8":"Hi "},{"utf8":"there"}]},{"tStartMs":5000,"segs":[{"utf8":"\n"}]}]}"#
        let segments = TranscriptParsers.json3(Data(json.utf8))
        #expect(segments == [TranscriptSegment(start: 1, end: 3, text: "Hi there")])
    }

    @Test func parsesWhisperLinesWithOffset() {
        let output = """
        [00:00:00.000 --> 00:00:04.320]   Welcome back everyone
        [00:00:04.320 --> 00:00:06.000]   [BLANK_AUDIO]
        [00:00:06.000 --> 00:00:09.500]   Let's go!
        """
        let segments = TranscriptParsers.whisper(output, offset: 40)
        #expect(segments.count == 2)
        #expect(segments[0].start == 40 && segments[0].text == "Welcome back everyone")
        #expect(segments[1].start == 46 && segments[1].end == 49.5)
    }

    @Test func parsesDownloadProgress() {
        #expect(TranscriptParsers.downloadPercent("[download]  45.2% of 12.00MiB at 3MiB/s") == 45.2)
        #expect(TranscriptParsers.downloadPercent("[info] something") == nil)
    }

    @Test func windowAndPreview() {
        let segments = (0..<20).map { TranscriptSegment(start: Double($0 * 10), end: Double($0 * 10 + 8), text: "line \($0)") }
        let window = TranscriptPairing.window(segments, from: 70, to: 115)
        #expect(window.first?.text == "line 7")
        #expect(window.last?.text == "line 11")
        var settings = SpikeSettings()
        settings.preRoll = 30
        let spike = Spike(id: 10, time: 100, zScore: 3, messageCount: 30, peakPerSecond: 3, topEmotes: [],
                          runStart: 100, runEnd: 110, transcriptPreview: "")
        let paired = TranscriptPairing.attach(segments, to: [spike], settings: settings)
        #expect(paired[0].transcriptPreview.contains("line 9"))
    }
}

// MARK: - Chat, export, paths

@Suite("Chat and export")
struct ChatAndExportTests {
    @Test func parsesChatDownloaderLines() {
        let line = #"{"message": "KEKW", "time_in_seconds": 12.5, "author": {"name": "viewer", "id": "1"}, "message_type": "text_message"}"#
        #expect(ChatLineParser.parse(Data(line.utf8)) == ChatMessage(time: 12.5, author: "viewer", text: "KEKW"))
        #expect(ChatLineParser.parse(Data(#"{"message": "early", "time_in_seconds": -4}"#.utf8)) == nil)
        #expect(ChatLineParser.parse(Data("not json".utf8)) == nil)
    }

    @Test func chatBlobRoundTrip() {
        let chat = [ChatMessage(time: 1, author: "a", text: "hi, \"there\""), ChatMessage(time: 2.5, author: "b", text: "KEKW")]
        let data = SessionCodec.encode(chat)
        #expect(SessionCodec.decode([ChatMessage].self, from: data) == chat)
    }

    @Test func csvQuotesFields() {
        let row = SpikeExportRow(rank: 1, timeSeconds: 65, timecode: "1:05", zScore: 3.2, messages: 40,
                                 peakMessagesPerSecond: 4, topEmotes: ["KEKW x9"], transcript: "he said \"go\", then left",
                                 url: "https://example.com")
        let csv = SpikeExport.csv([row])
        #expect(csv.contains("\"he said \"\"go\"\", then left\""))
        #expect(csv.split(separator: "\n").count == 2)
    }

    @Test func expandsTilde() {
        #expect(ToolPaths.expand("~/bin/x") == Dependency.homePath + "/bin/x")
        #expect(ToolPaths.expand("/opt/homebrew/bin/yt-dlp") == "/opt/homebrew/bin/yt-dlp")
        #expect(DependencyStatus.check(path: "/definitely/not/here", mustBeExecutable: true) == .missing)
    }

    @Test func installCommandJoinsBrewPackages() {
        let command = Dependency.installCommand(for: [.ytDlp, .ffmpeg, .chatDownloader])
        #expect(command.hasPrefix("brew install yt-dlp ffmpeg"))
        #expect(command.contains("pipx install chat-downloader"))
    }
}

@Suite("Chat sources")
struct ChatSourceTests {
    @Test func parsesYouTubeReplayLines() {
        let line = #"""
        {"replayChatItemAction":{"actions":[
          {"addChatItemAction":{"item":{"liveChatTextMessageRenderer":{"authorName":{"simpleText":"@fan"},"message":{"runs":[{"text":"nice "},{"emoji":{"emojiId":"😂","shortcuts":[":joy:"]}},{"text":" "},{"emoji":{"emojiId":"UC123/abc","shortcuts":[":_hasanW:"]}}]}}}}},
          {"addChatItemAction":{"item":{"liveChatViewerEngagementMessageRenderer":{"id":"x"}}}}
        ],"videoOffsetTimeMsec":"65500"}}
        """#
        let messages = YouTubeReplayParser.parse(Data(line.utf8))
        #expect(messages == [ChatMessage(time: 65.5, author: "@fan", text: "nice 😂 :_hasanW:")])
        #expect(YouTubeReplayParser.parse(Data(#"{"replayChatItemAction":{"actions":[],"videoOffsetTimeMsec":"-4000"}}"#.utf8)).isEmpty)
        #expect(YouTubeReplayParser.parse(Data("garbage".utf8)).isEmpty)
    }

    @Test func parsesTwitchDlJSON() {
        let json = #"{"comments":[{"contentOffsetSeconds":12,"commenter":{"displayName":"viewer"},"message":{"fragments":[{"text":"hi "},{"text":"KEKW","emote":{"id":"1"}}]}},{"contentOffsetSeconds":3,"commenter":null,"message":{"fragments":[{"text":"early"}]}}]}"#
        let messages = TwitchDlChatSource.parse(Data(json.utf8))
        #expect(messages.map(\.text) == ["early", "hi KEKW"])
        #expect(messages.last?.author == "viewer")
        #expect(TwitchDlChatSource.progress("Loading Comments 56:38/01:11:38 (79%)") == 0.79)
        #expect(TwitchDlChatSource.progress("something else") == nil)
    }

    @Test func optionalToolsAreNeverReportedMissing() {
        let paths = ToolPaths(paths: [.twitchDl: "/nonexistent/twitch-dl"])
        #expect(!paths.missing().contains(.twitchDl))
        #expect(Dependency.twitchDl.isOptional)
    }
}

@Suite("Live chat")
struct LiveChatTests {
    @Test func parsesTwitchIRC() {
        let tagged = #"@badge-info=;color=#FF0000;display-name=Cool\sFan;id=1 :coolfan!coolfan@coolfan.tmi.twitch.tv PRIVMSG #streamer :KEKW that was wild"#
        #expect(TwitchIRCParser.parse(tagged) == .message(author: "Cool Fan", text: "KEKW that was wild"))
        let plain = ":nick!nick@nick.tmi.twitch.tv PRIVMSG #chan :hello: world"
        #expect(TwitchIRCParser.parse(plain) == .message(author: "nick", text: "hello: world"))
        let action = ":nick!nick@nick.tmi.twitch.tv PRIVMSG #chan :\u{1}ACTION waves\u{1}"
        #expect(TwitchIRCParser.parse(action) == .message(author: "nick", text: "waves"))
        #expect(TwitchIRCParser.parse("PING :tmi.twitch.tv") == .ping("tmi.twitch.tv"))
        #expect(TwitchIRCParser.parse(":tmi.twitch.tv 001 justinfan1 :Welcome, GLHF!") == .other)
        #expect(TwitchIRCParser.parse(":tmi.twitch.tv CAP * ACK :twitch.tv/tags") == .other)
    }

    @Test func timesLiveChatFromMonitoringStart() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let parser = LiveChatLineParser(startedAt: start)
        func line(_ seconds: Double) -> Data {
            Data(#"{"message":"hi","timestamp":\#(Int((1_000_000 + seconds) * 1_000_000)),"author":{"name":"u"}}"#.utf8)
        }
        #expect(parser.parse(line(12.5))?.time == 12.5)
        #expect(parser.parse(line(-0.5))?.time == 0)
        #expect(parser.parse(line(-300)) == nil)
    }

    @Test func livePlansPickTheRightSources() throws {
        let tools = ToolPaths()
        let twitch = try IngestionPlanner.plan(stream: StreamURL.parse("twitch.tv/streamer")!, mode: .live, tools: tools, limitSeconds: nil)
        #expect(twitch.chat is TwitchIRCChatSource)
        #expect(twitch.transcript is LiveWhisperTranscriptSource)
        let youtube = try IngestionPlanner.plan(stream: StreamURL.parse("youtu.be/dQw4w9WgXcQ")!, mode: .live, tools: tools, limitSeconds: nil)
        #expect(youtube.chat is ReconnectingChatSource)
        #expect(throws: ToolError.self) {
            try IngestionPlanner.plan(stream: StreamURL.parse("twitch.tv/videos/5")!, mode: .live, tools: tools, limitSeconds: nil)
        }
    }
}

@Suite("YouTube live replay lines")
struct LiveReplayTests {
    @Test func timesLiveLinesFromTheirOwnClock() {
        let start = Date(timeIntervalSince1970: 2_000_000)
        func line(_ seconds: Double) -> Data {
            Data(#"{"replayChatItemAction":{"actions":[{"addChatItemAction":{"item":{"liveChatTextMessageRenderer":{"timestampUsec":"\#(Int((2_000_000 + seconds) * 1_000_000))","authorName":{"simpleText":"@fan"},"message":{"runs":[{"text":"hi"}]}}}}}]}}"#.utf8)
        }
        #expect(YouTubeReplayParser.parse(line(7), liveStart: start) == [ChatMessage(time: 7, author: "@fan", text: "hi")])
        #expect(YouTubeReplayParser.parse(line(-600), liveStart: start).isEmpty)
        // Without liveStart a line with no video offset is not a recording's line.
        #expect(YouTubeReplayParser.parse(line(7)).isEmpty)
    }
}

/// A chat source that plays back a script: each attempt delivers its messages, then ends or fails.
private final class ScriptedChat: ChatSource, @unchecked Sendable {
    enum Step { case messages([ChatMessage], fail: Bool) }
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var attempts = 0

    init(_ steps: [Step]) { self.steps = steps }

    func stream() -> AsyncThrowingStream<IngestEvent<ChatMessage>, Error> {
        let step: Step? = lock.withLock {
            attempts += 1
            return steps.isEmpty ? nil : steps.removeFirst()
        }
        return AsyncThrowingStream { continuation in
            guard case .messages(let batch, let fail)? = step else { throw ToolError("no more script") }
            if !batch.isEmpty { continuation.yield(.items(batch)) }
            if fail { throw ToolError("dropped") }
        }
    }
}

@Suite("Reconnecting live chat")
struct ReconnectTests {
    func message(_ time: Double, _ text: String) -> ChatMessage { ChatMessage(time: time, author: "a", text: text) }

    func collect(_ source: ReconnectingChatSource) async throws -> [ChatMessage] {
        var all: [ChatMessage] = []
        for try await event in source.stream() {
            if case .items(let batch) = event { all += batch }
        }
        return all
    }

    @Test func reconnectsAfterADropAndDropsRepeatedBacklog() async throws {
        let first = [message(1, "a"), message(2, "b")]
        let second = [message(2, "b"), message(3, "c")]
        let script = ScriptedChat([.messages(first, fail: true), .messages(second, fail: false), .messages([], fail: false)])
        let source = ReconnectingChatSource(maxFailures: 1, delay: { _ in 0 }) { script }
        // The third attempt delivers nothing, which counts as the one allowed failure and then ends the run.
        var got: [ChatMessage] = []
        do {
            for try await event in source.stream() { if case .items(let batch) = event { got += batch } }
        } catch {}
        #expect(got.map(\.text) == ["a", "b", "c"])
        #expect(script.attempts == 3)
    }

    @Test func aSourceThatNeverDeliversFailsAtOnce() async {
        let script = ScriptedChat([.messages([], fail: true)])
        let source = ReconnectingChatSource(maxFailures: 3, delay: { _ in 0 }) { script }
        await #expect(throws: ToolError.self) { _ = try await collect(source) }
        #expect(script.attempts == 1)
    }

    @Test func givesUpAfterTooManyFailuresInARow() async {
        var steps: [ScriptedChat.Step] = [.messages([message(1, "a")], fail: true)]
        steps += Array(repeating: .messages([], fail: true), count: 10)
        let script = ScriptedChat(steps)
        let source = ReconnectingChatSource(maxFailures: 2, delay: { _ in 0 }) { script }
        await #expect(throws: ToolError.self) { _ = try await collect(source) }
        #expect(script.attempts == 3)
    }
}

@Suite("Detector edge cases")
struct DetectorEdgeTests {
    func quiet(_ minutes: Int) -> [ChatMessage] {
        (0..<(minutes * 60)).flatMap { t in (0..<2).map { ChatMessage(time: Double(t) + Double($0) / 2, author: "q", text: "hi") } }
    }

    func burst(at time: Double, count: Int) -> [ChatMessage] {
        (0..<count).map { ChatMessage(time: time + Double($0) * 10 / Double(count), author: "b", text: "KEKW") }
    }

    @Test func badTimestampsAreIgnored() {
        let bad = [ChatMessage(time: .nan, author: "", text: "x"), ChatMessage(time: .infinity, author: "", text: "x"),
                   ChatMessage(time: 1e15, author: "", text: "x"), ChatMessage(time: -5, author: "", text: "x")]
        let analysis = SpikeDetector.analyze(messages: bad, settings: SpikeSettings(), duration: .nan)
        #expect(analysis.buckets.isEmpty)
        #expect(SpikeDetector.analyze(messages: [], settings: SpikeSettings()).spikes.isEmpty)
    }

    @Test func aSecondSpikeAfterABigOneIsStillFound() {
        let messages = quiet(12) + burst(at: 300, count: 400) + burst(at: 400, count: 60)
        let spikes = SpikeDetector.analyze(messages: messages, settings: SpikeSettings()).spikes
        #expect(spikes.contains { $0.time == 300 })
        #expect(spikes.contains { $0.time == 400 })
    }

    @Test func aBurstSplitAcrossTwoBucketsIsFound() {
        // 14 messages per bucket is 28 in all: neither half clears the floor of 10 by much, but together they stand out.
        let split = (0..<14).map { ChatMessage(time: 305 + Double($0) * 0.7, author: "b", text: "KEKW") }
            + (0..<14).map { ChatMessage(time: 310.5 + Double($0) * 0.3, author: "b", text: "KEKW") }
        let analysis = SpikeDetector.analyze(messages: quiet(10) + split, settings: SpikeSettings())
        #expect(!analysis.spikes.isEmpty)
    }

    @Test func theSpikeSitsOnTheBusiestBucketOfItsRun() {
        // 60 messages, then 45 in the next bucket: the pair score is highest on the second bucket, the peak is the first.
        let messages = quiet(10) + burst(at: 300, count: 60) + burst(at: 310, count: 45)
        let spikes = SpikeDetector.analyze(messages: messages, settings: SpikeSettings()).spikes
        #expect(spikes.count == 1)
        #expect(spikes.first?.time == 300)
    }

    @Test func aSpikeEarlyInTheStreamIsFound() {
        let analysis = SpikeDetector.analyze(messages: quiet(1) + burst(at: 40, count: 80), settings: SpikeSettings())
        #expect(analysis.spikes.contains { $0.time == 40 })
    }

    @Test func messageFloorScalesWithTheBucket() {
        var settings = SpikeSettings()
        settings.bucketSeconds = 60
        #expect(settings.messageFloor == 60)
        settings.bucketSeconds = 5
        #expect(settings.messageFloor == 5)
    }

    @Test func windowStartsBeforeTheWholeRun() {
        var settings = SpikeSettings()
        settings.preRoll = 30
        let spike = Spike(id: 1, time: 500, zScore: 4, messageCount: 50, peakPerSecond: 5, topEmotes: [],
                          runStart: 470, runEnd: 520, transcriptPreview: "")
        #expect(spike.windowStart(settings) == 440)
        let segments = [TranscriptSegment(start: 445, end: 450, text: "early"), TranscriptSegment(start: 520, end: 530, text: "late")]
        #expect(TranscriptPairing.window(segments, around: spike, settings: settings).map(\.text) == ["early"])
    }
}

@Suite("Incremental bucketing")
struct AccumulatorTests {
    @Test func addingInPiecesMatchesAnalyzingAtOnce() {
        var messages: [ChatMessage] = []
        for t in 0..<600 { for _ in 0..<2 { messages.append(ChatMessage(time: Double(t), author: "q", text: "hi")) } }
        messages += (0..<80).map { ChatMessage(time: 400 + Double($0) / 8, author: "b", text: "KEKW") }
        messages.sort { $0.time < $1.time }
        let settings = SpikeSettings()
        let whole = SpikeDetector.analyze(messages: messages, settings: settings, duration: 600)

        var acc = SpikeDetector.Accumulator(settings: settings)
        for start in stride(from: 0, to: messages.count, by: 137) {
            acc.add(messages[start..<min(messages.count, start + 137)])
        }
        let pieces = SpikeDetector.detect(acc, settings: settings, duration: 600) { from, to in
            messages.filter { $0.time >= from && $0.time < to }
        }
        #expect(acc.consumed == messages.count)
        #expect(pieces.buckets == whole.buckets)
        #expect(pieces.spikes == whole.spikes)
        #expect(!whole.spikes.isEmpty)
        var other = settings
        other.bucketSeconds = 30
        #expect(!acc.isValid(for: other))
    }
}

@Suite("Export formats")
struct ExportFormatTests {
    let settings = SpikeSettings()
    let spikes = [
        Spike(id: 60, time: 600, zScore: 4.2, messageCount: 40, peakPerSecond: 4, topEmotes: [EmoteCount(name: "KEKW", count: 9)],
              runStart: 600, runEnd: 610, transcriptPreview: "wow"),
        Spike(id: 12, time: 125, zScore: 3.1, messageCount: 20, peakPerSecond: 2, topEmotes: [],
              runStart: 120, runEnd: 130, transcriptPreview: ""),
    ]

    @Test func clipListIsInTimeOrder() {
        let lines = SpikeExport.clipList(spikes: spikes, settings: settings).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("1:30 2:20"))
        #expect(lines[1].contains("KEKW"))
    }

    @Test func chaptersStartAtZeroAndKeepOrder() {
        let lines = SpikeExport.chapters(spikes: spikes, settings: settings).split(separator: "\n")
        #expect(lines.first == "0:00 Start")
        #expect(lines.count == 3)
    }

    @Test func markdownAndCSVKeepNonASCII() {
        let stream = StreamURL.parse("youtu.be/dQw4w9WgXcQ")!
        let transcript = [TranscriptSegment(start: 590, end: 600, text: "café, \"quoted\" 日本語")]
        let rows = SpikeExport.rows(spikes: spikes, transcript: transcript, stream: stream, settings: settings)
        #expect(SpikeExport.markdown(title: "T", rows: rows).contains("日本語"))
        #expect(SpikeExport.csv(rows).contains("\"café, \"\"quoted\"\" 日本語\""))
        #expect(SpikeExport.csv(rows).contains("600.0"))
    }

    @Test func liveRowsCarryNoVideoTime() {
        let stream = StreamURL.parse("twitch.tv/streamer")!
        let rows = SpikeExport.rows(spikes: spikes, transcript: [], stream: stream, settings: settings, timestamped: false)
        #expect(rows.allSatisfy { $0.url == "https://www.twitch.tv/streamer" })
    }
}

@Suite("Needed tools")
struct NeededToolsTests {
    @Test func liveTwitchNeedsNoChatTool() {
        let twitch = StreamURL.parse("twitch.tv/streamer")!
        #expect(!Dependency.needed(for: twitch, mode: .live).contains(.chatDownloader))
        #expect(Dependency.needed(for: twitch, mode: .live).contains(.whisperModel))
        let vod = StreamURL.parse("youtu.be/dQw4w9WgXcQ")!
        #expect(Dependency.needed(for: vod, mode: .vod).contains(.chatDownloader))
    }
}

@Suite("Spike announcer")
struct SpikeAnnouncerTests {
    func spike(run: Double, end: Double, z: Double) -> Spike {
        Spike(id: Int(run / 10), time: run, zScore: z, messageCount: 30, peakPerSecond: 3, topEmotes: [],
              runStart: run, runEnd: end, transcriptPreview: "")
    }

    @Test func waitsForTheRunToEnd() {
        var announcer = SpikeAnnouncer()
        let growing = [spike(run: 100, end: 120, z: 4)]
        // Chat is still busy in the latest bucket: no notification yet.
        #expect(announcer.next(spikes: growing, elapsed: 125, bucketSeconds: 10) == nil)
        #expect(announcer.next(spikes: growing, elapsed: 130, bucketSeconds: 10)?.runStart == 100)
    }

    @Test func announcesEachSpikeOnce() {
        var announcer = SpikeAnnouncer()
        let spikes = [spike(run: 100, end: 120, z: 4)]
        #expect(announcer.next(spikes: spikes, elapsed: 200, bucketSeconds: 10) != nil)
        #expect(announcer.next(spikes: spikes, elapsed: 400, bucketSeconds: 10) == nil)
    }

    @Test func aPeakThatMovesIsNotAnnouncedTwice() {
        var announcer = SpikeAnnouncer()
        _ = announcer.next(spikes: [spike(run: 100, end: 120, z: 4)], elapsed: 200, bucketSeconds: 10)
        // The same run, later, with its peak on another bucket: same runStart, so it is the same spike.
        var moved = spike(run: 100, end: 120, z: 5)
        moved.id = 11
        #expect(announcer.next(spikes: [moved], elapsed: 400, bucketSeconds: 10) == nil)
    }

    @Test func aBusyStreamRingsAtMostOncePerGap() {
        var announcer = SpikeAnnouncer(minGap: 45)
        let first = [spike(run: 100, end: 110, z: 4)]
        #expect(announcer.next(spikes: first, elapsed: 130, bucketSeconds: 10) != nil)
        // A second spike settles 20 s later: held back, and not queued for later either.
        let both = first + [spike(run: 140, end: 150, z: 6)]
        #expect(announcer.next(spikes: both, elapsed: 170, bucketSeconds: 10) == nil)
        #expect(announcer.next(spikes: both, elapsed: 300, bucketSeconds: 10) == nil)
        // A third, well after the gap, rings.
        let three = both + [spike(run: 400, end: 410, z: 3)]
        #expect(announcer.next(spikes: three, elapsed: 440, bucketSeconds: 10)?.runStart == 400)
    }

    @Test func picksTheStrongestOfSeveralSettledSpikes() {
        var announcer = SpikeAnnouncer()
        let spikes = [spike(run: 100, end: 110, z: 3), spike(run: 200, end: 210, z: 7)]
        #expect(announcer.next(spikes: spikes, elapsed: 300, bucketSeconds: 10)?.runStart == 200)
    }
}

@Suite("Model download")
struct ModelDownloaderTests {
    func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("model-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func source(in dir: URL, head: String, bytes: Int) throws -> URL {
        let file = dir.appendingPathComponent("source.bin")
        try (Data(head.utf8) + Data(repeating: 7, count: bytes)).write(to: file)
        return file
    }

    @Test func savesAValidModelAndReportsProgress() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let from = try source(in: dir, head: "lmgg", bytes: 200_000)
        let target = dir.appendingPathComponent("models/ggml-test.bin").path
        let seen = Seen()
        try await ModelDownloader.download(from: from, to: target, minimumBytes: 1000) { seen.add($0) }
        #expect(FileManager.default.fileExists(atPath: target))
        #expect(seen.values.last == 1)
    }

    @Test func replacesAnOlderFile() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let from = try source(in: dir, head: "lmgg", bytes: 5000)
        let target = dir.appendingPathComponent("old.bin")
        try Data("old".utf8).write(to: target)
        try await ModelDownloader.download(from: from, to: target.path, minimumBytes: 1000)
        #expect((try Data(contentsOf: target)).count == 5004)
    }

    @Test func refusesAFileThatIsNotAModel() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let from = try source(in: dir, head: "<htm", bytes: 5000)
        let target = dir.appendingPathComponent("model.bin")
        try Data("keep".utf8).write(to: target)
        await #expect(throws: ToolError.self) { try await ModelDownloader.download(from: from, to: target.path, minimumBytes: 1000) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
    }

    @Test func refusesATruncatedFile() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let from = try source(in: dir, head: "lmgg", bytes: 10)
        let target = dir.appendingPathComponent("model.bin").path
        await #expect(throws: ToolError.self) { try await ModelDownloader.download(from: from, to: target, minimumBytes: 1000) }
        #expect(!FileManager.default.fileExists(atPath: target))
    }

    @Test func aMissingSourceFails() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("model.bin").path
        await #expect(throws: ToolError.self) {
            try await ModelDownloader.download(from: dir.appendingPathComponent("nothing.bin"), to: target, minimumBytes: 1)
        }
    }
}

final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Double] = []
    func add(_ value: Double) { lock.withLock { all.append(value) } }
    var values: [Double] { lock.withLock { all } }
}

// MARK: - Live connections

/// A WebSocket server on this Mac that behaves as each test scripts: the nth connection gets the nth script.
final class LocalSocketServer: @unchecked Sendable {
    enum Script { case sendThenClose(String), sendThenGoQuiet(String), sendThenStayOpen(String) }

    private let listener: NWListener
    private let lock = NSLock()
    private var scripts: [Script]
    private var held: [NWConnection] = []
    private(set) var connections = 0

    init(scripts: [Script]) throws {
        self.scripts = scripts
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters, on: .any)
    }

    /// Starts listening and returns the ws:// address.
    func start() async throws -> URL {
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    if once.first() { continuation.resume(returning: URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)")!) }
                case .failed(let error):
                    if once.first() { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: .global())
        }
    }

    func stop() {
        listener.cancel()
        lock.withLock { held.forEach { $0.cancel() } }
    }

    private func accept(_ connection: NWConnection) {
        let script: Script? = lock.withLock {
            connections += 1
            held.append(connection)
            return scripts.isEmpty ? nil : scripts.removeFirst()
        }
        connection.start(queue: .global())
        guard let script else { return }
        func send(_ text: String, then: @escaping @Sendable () -> Void) {
            let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connection.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .contentProcessed { _ in then() })
        }
        switch script {
        case .sendThenClose(let text): send(text) { connection.cancel() }
        case .sendThenGoQuiet(let text): send(text) {}
        case .sendThenStayOpen(let text): send(text) {}
        }
    }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    /// True the first time only.
    func first() -> Bool { lock.withLock { defer { used = true }; return !used } }
}

final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    func add(_ text: String) { lock.withLock { all.append(text) } }
    var values: [String] { lock.withLock { all } }
}

@Suite("Live connections")
struct LiveConnectionTests {
    func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test func aSocketThatClosesIsOpenedAgain() async throws {
        let server = try LocalSocketServer(scripts: [.sendThenClose("one"), .sendThenClose("two"), .sendThenStayOpen("three")])
        defer { server.stop() }
        let url = try await server.start()
        let got = Collected()
        let task = Task {
            try await WebSocketLoop.run(url: url, reconnectDelay: { _ in 0.05 }, status: { _ in },
                                        greeting: { _ in }, handle: { text, _ in got.add(text) })
        }
        let arrived = await waitFor(10) { got.values.count >= 3 }
        task.cancel()
        #expect(arrived)
        #expect(got.values == ["one", "two", "three"])
        #expect(server.connections >= 3)
    }

    @Test func aSocketThatGoesSilentIsOpenedAgain() async throws {
        // The first connection says hello and then never speaks, like a link that died without closing.
        let server = try LocalSocketServer(scripts: [.sendThenGoQuiet("before"), .sendThenStayOpen("after")])
        defer { server.stop() }
        let url = try await server.start()
        let got = Collected()
        let statuses = Collected()
        let task = Task {
            try await WebSocketLoop.run(url: url, idleTimeout: 0.6, reconnectDelay: { _ in 0.05 }, status: { statuses.add($0) },
                                        greeting: { _ in }, handle: { text, _ in got.add(text) })
        }
        let arrived = await waitFor(10) { got.values.count >= 2 }
        task.cancel()
        #expect(arrived)
        #expect(got.values == ["before", "after"])
        #expect(statuses.values.contains("Connection lost, reconnecting"))
    }

    @Test func cancellingStopsTheLoop() async throws {
        let server = try LocalSocketServer(scripts: [.sendThenStayOpen("hello")])
        defer { server.stop() }
        let url = try await server.start()
        let got = Collected()
        let task = Task {
            try await WebSocketLoop.run(url: url, status: { _ in }, greeting: { _ in }, handle: { text, _ in got.add(text) })
        }
        #expect(await waitFor(5) { !got.values.isEmpty })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Suite("Live Whisper ends with the stream")
struct LiveWhisperEndTests {
    /// Fake tools: yt-dlp finds an audio URL, ffmpeg cuts two chunks the first time and nothing after,
    /// and whisper-cli hears one line. That is what a stream that has just ended looks like.
    func tools() throws -> (dir: URL, ytDlp: String, ffmpeg: String, whisper: String, model: String) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("livewhisper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func script(_ name: String, _ body: String) throws -> String {
            let url = dir.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        let marker = dir.appendingPathComponent("ran-once").path
        let model = dir.appendingPathComponent("model.bin")
        try Data("x".utf8).write(to: model)
        return (dir,
                try script("yt-dlp", "echo http://example.invalid/audio"),
                try script("ffmpeg", """
                for last; do :; done
                folder=$(dirname "$last")
                if [ ! -e "\(marker)" ]; then
                  touch "\(marker)"
                  echo audio > "$folder/chunk_00000.wav"
                  echo audio > "$folder/chunk_00001.wav"
                fi
                exit 0
                """),
                try script("whisper-cli", "echo '[00:00:00.000 --> 00:00:02.000]   hello there'"),
                model.path)
    }

    @Test func endsWhenTheAudioStopsComing() async throws {
        let fake = try tools()
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        var source = LiveWhisperTranscriptSource(ytDlp: fake.ytDlp, ffmpeg: fake.ffmpeg, whisperCLI: fake.whisper, model: fake.model,
                                                 url: "https://example.com/live", startedAt: Date())
        source.retryDelay = 0.05
        var statuses: [String] = []
        var segments = 0
        let started = Date()
        for try await event in source.stream() {
            switch event {
            case .status(let text): statuses.append(text)
            case .items(let batch): segments += batch.count
            case .progress: break
            }
        }
        #expect(segments == 2)
        #expect(statuses.last == "The stream ended")
        #expect(Date().timeIntervalSince(started) < 20)
    }

    @Test func aStreamThatNeverStartedFailsAtOnce() async throws {
        let fake = try tools()
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        // yt-dlp finds nothing: the stream is offline.
        try "#!/bin/sh\nexit 1\n".write(toFile: fake.ytDlp, atomically: true, encoding: .utf8)
        var source = LiveWhisperTranscriptSource(ytDlp: fake.ytDlp, ffmpeg: fake.ffmpeg, whisperCLI: fake.whisper, model: fake.model,
                                                 url: "https://example.com/live", startedAt: Date())
        source.retryDelay = 0.05
        await #expect(throws: ToolError.self) {
            for try await _ in source.stream() {}
        }
    }
}
