import AVFoundation
import Foundation
import Playback
import Testing

/// The real AVPlayer adapter against real AAC files written here, so the timeline maths is checked on AVFoundation
/// itself. Listening for gaps at file boundaries stays a manual check (prototype #12).
@Suite("The AVPlayer composition player")
@MainActor
struct SystemAudioPlayerTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// Writes `seconds` of a quiet tone as AAC in an .m4a file.
    func audioFile(_ name: String, seconds: Double) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        let sampleRate = 44_100.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) {
            samples[frame] = 0.1 * sin(Float(frame) * 2 * .pi * 440 / Float(sampleRate))
        }
        try file.write(from: buffer)
        return url
    }

    @Test("Files load back to back as one timeline, and seeks across file boundaries land exactly")
    func timeline() async throws {
        let files = [try audioFile("1.m4a", seconds: 2), try audioFile("2.m4a", seconds: 3)]
        let player = SystemAudioPlayer()

        try await player.load(files)
        #expect(player.currentTime == 0)

        await player.seek(to: 3.5)  // inside the second file
        #expect(abs(player.currentTime - 3.5) < 0.001)
        await player.seek(to: 1.25)
        #expect(abs(player.currentTime - 1.25) < 0.001)
        player.unload()
    }

    @Test("After a rebuild nothing is loaded; the Book loads and seeks again, and observers and rate carry over")
    func rebuild() async throws {
        let files = [try audioFile("1.m4a", seconds: 2), try audioFile("2.m4a", seconds: 3)]
        let player = SystemAudioPlayer()
        player.rate = 1.5
        var reported: [Double] = []
        let observation = player.observeTime(every: 0.25) { reported.append($0) }
        try await player.load(files)
        await player.seek(to: 1)

        player.rebuild()
        #expect(player.currentTime == 0)
        reported = []
        try await player.load(files)
        await player.seek(to: 3.5)

        #expect(abs(player.currentTime - 3.5) < 0.001)
        #expect(player.rate == 1.5)
        for _ in 0..<100 where !reported.contains(where: { abs($0 - 3.5) < 0.001 }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reported.contains { abs($0 - 3.5) < 0.001 })
        observation.cancel()
        player.unload()
    }

    @Test("Sped-up speech keeps its pitch: the timeline uses the time-domain (speech) time-pitch algorithm")
    func timeDomainPitch() async throws {
        let player = SystemAudioPlayer()
        player.rate = 1.5

        try await player.load([try audioFile("1.m4a", seconds: 1)])

        #expect(player.pitchAlgorithm == .timeDomain)
        #expect(player.rate == 1.5)
        player.unload()
    }

    // With a limit: if the Mac's audio doesn't start, no time is ever reported.
    @Test(
        "Made before anything is loaded (as at launch), it still reports time and plays at the speed set early",
        .timeLimit(.minutes(1)))
    func observersBeforeFirstLoad() async throws {
        let player = SystemAudioPlayer()
        player.rate = 2
        #expect(player.currentTime == 0)
        let ticks = AsyncStream<Double>.makeStream()
        let observation = player.observeTime(every: 0.1) { ticks.continuation.yield($0) }

        try await player.load([try audioFile("1.m4a", seconds: 2)])
        player.play()

        var reported: [Double] = []
        for await time in ticks.stream {
            reported.append(time)
            if time > 0.2 { break }
        }
        #expect(reported.contains { $0 > 0.2 })
        #expect(player.rate == 2)
        observation.cancel()
        player.unload()
    }

    @Test("A load replaced by a newer one stops, and never puts its files back over the newer ones")
    func replacedLoad() async throws {
        // Many files, so the first load is still building its timeline when the second one is done.
        let many = try (0..<40).map { try audioFile("many-\($0).m4a", seconds: 1) }
        let one = [try audioFile("one.m4a", seconds: 2)]
        let player = SystemAudioPlayer()

        let first = Task { try await player.load(many) }
        await Task.yield()
        try await player.load(one)
        await #expect(throws: (any Error).self) { try await first.value }

        await player.seek(to: 30)  // within the first load's 40 s, past the end of the second's 2 s
        #expect(player.currentTime < 3)
        player.unload()
    }

    @Test("Unloading while files load leaves nothing loaded, and the load stops")
    func unloadWhileLoading() async throws {
        let many = try (0..<40).map { try audioFile("many-\($0).m4a", seconds: 1) }
        let player = SystemAudioPlayer()

        let load = Task { try await player.load(many) }
        await Task.yield()
        player.unload()

        await #expect(throws: (any Error).self) { try await load.value }
        #expect(player.pitchAlgorithm == nil)
    }

    @Test("A missing file fails the load")
    func missingFile() async throws {
        let player = SystemAudioPlayer()
        await #expect(throws: (any Error).self) {
            try await player.load([directory.appending(path: "missing.m4a")])
        }
    }
}
