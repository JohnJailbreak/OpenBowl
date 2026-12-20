import AVFoundation

// Stream long music tracks. For short cues, map each bank once and give the
// player just the requested M4A. The archive search index stays out of the app.
final class CollegeAudio: NSObject, AVAudioPlayerDelegate {
    enum Scene { case title, menu, exhibition, other }
    private struct Sample: Decodable {
        let bank: String
        let offset, length: Int
    }
    private struct Catalog: Decodable {
        let groups: [String:[String]]
        let samples: [String:Sample]
    }
    private let root = Bundle.main.resourceURL?.appendingPathComponent("CollegeAudio")
    private lazy var catalog: Catalog = {
        if let url = root?.appendingPathComponent("catalog.json"),
           let data = try? Data(contentsOf:url),
           let result = try? JSONDecoder().decode(Catalog.self,from:data) { return result }
        return Catalog(groups:[:],samples:[:])
    }()
    private var banks = [String:Data]()
    private var remaining = [String:[String]](), last = [String:String]()
    private var music: AVAudioPlayer?
    private var bed: AVAudioPlayer?, swell: AVAudioPlayer?
    private var voice: AVAudioPlayer?, band: AVAudioPlayer?
    private var effects = [String:AVAudioPlayer]()
    private var field = false, audible = false
    private(set) var scene = Scene.other
    var live: Bool { audible && field && scene == .exhibition }
    var hasBed: Bool { bed != nil }

    private func bytes(_ sample: Sample) -> Data? {
        if banks[sample.bank] == nil, let file = root?.appendingPathComponent(sample.bank+".bank") {
            banks[sample.bank] = try? Data(contentsOf:file,options:.mappedIfSafe)
        }
        guard let data = banks[sample.bank], sample.offset >= 0, sample.length > 0,
              sample.offset <= data.count-sample.length else { return nil }
        return data.subdata(in:sample.offset..<(sample.offset+sample.length))
    }
    private func player(_ id: String) -> AVAudioPlayer? {
        if let sample = catalog.samples[id] {
            guard let data = bytes(sample) else { return nil }
            return try? AVAudioPlayer(data:data,fileTypeHint:AVFileType.m4a.rawValue)
        }
        guard let url = root?.appendingPathComponent(id+".m4a") else { return nil }
        return try? AVAudioPlayer(contentsOf:url)
    }
    // Exhaust every variation before repeating, including across menu visits.
    private func next(_ key: String) -> AVAudioPlayer? {
        guard let choices = catalog.groups[key] else { return nil }
        if remaining[key]?.isEmpty != false {
            var queue = choices.shuffled()
            if queue.count > 1 && queue.last == last[key] {
                let end = queue.count-1
                queue.swapAt(0,end)
            }
            remaining[key] = queue
        }
        while let id = remaining[key]?.popLast() {
            if let sound = player(id) { last[key] = id; return sound }
        }
        return nil
    }

    func enter(_ newScene: Scene) {
        guard scene != newScene else { return }
        music?.stop(); music = nil
        field = false
        scene = newScene
        refresh()
    }
    func setAudible(_ on: Bool) {
        guard on != audible else { return }
        audible = on
        refresh()
    }
    func setField(_ on: Bool) {
        guard on != field else { return }
        field = on
        refresh()
    }
    private func refresh() {
        if audible && !field && (scene == .title || scene == .menu) {
            if music == nil {
                music = next(scene == .title ? "title":"menu")
                music?.delegate = self
                music?.numberOfLoops = scene == .title ? -1:0
            }
            if let music, !music.isPlaying {
                music.volume = 0
                music.play()
                music.setVolume(0.44,fadeDuration:0.32)
            }
        } else { music?.pause() }
        if live {
            if bed == nil {
                bed = next("bed")
                bed?.numberOfLoops = -1; bed?.volume = 0.4; bed?.play()
            }
        } else {
            bed?.stop(); bed = nil
            swell?.stop(); swell = nil
            voice?.stop(); voice = nil
            band?.stop(); band = nil
            for sound in effects.values { sound.stop() }
            effects.removeAll()
            if scene != .exhibition { banks.removeAll() }
        }
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === music else { return }
        music = nil
        if flag { refresh() }
    }
    func ambience(_ level: Double) {
        bed?.setVolume(Float(0.22+0.65*level),fadeDuration:0.4)
    }
    func pressure(_ drive: Double) {
        guard live else { return }
        if drive > 0.02 && swell == nil {
            swell = next("swell")
            swell?.numberOfLoops = -1; swell?.volume = 0; swell?.play()
        }
        swell?.setVolume(Float(0.61*drive),fadeDuration:0.3)
    }
    func endPressure() { swell?.stop(); swell = nil }

    @discardableResult
    func effect(_ key: String,_ volume: Float) -> Bool {
        guard live, let sound = next(key) else { return false }
        effects[key]?.stop()
        effects[key] = sound
        sound.volume = volume
        return sound.play()
    }
    // Only one announcer speaks. A decisive result can interrupt a routine
    // call, but routine calls are dropped rather than queued into the next play.
    private func call(_ key: String, team: Int? = nil, priority: Bool = false) {
        guard live, priority || voice?.isPlaying != true else { return }
        let group = "call."+key
        guard let sound = team.flatMap({ next(group+"."+String($0)) }) ?? next(group) else { return }
        voice?.stop(); voice = sound
        sound.volume = 0.47
        sound.play()
    }
    func kickoff(kicking team: Int,half: Bool) {
        call(half ? "half":"opening",team:half ? nil:team)
    }
    func firstAndTen() {
        guard live else { return }
        if Int.random(in:0..<3) == 0 { call("cadence") }
    }
    func snap() {
        guard live else { return }
        voice?.stop(); band?.stop()
        effect("hut",0.34)
    }
    func pass() {
        guard live else { return }
        if Bool.random() { call("pass") }
    }
    func possession(_ play: PassingDrill) {
        guard live else { return }
        if play.interceptor != nil {
            effect("hands",0.55)
            call("interception",priority:true)
        } else if play.returning {
            effect("hands",0.48)
            if !play.canKneel { call("return") }
        } else if play.handoff {
            if Bool.random() { call("handoff") }
        } else if play.carrier == -1 {
            if !play.canKneel { call("scramble") }
        } else {
            effect("hands",0.5)
            call("catch")
        }
    }
    func looseBall() { call("loose",priority:true) }
    private func touchdown(_ team: Int) {
        call("score",team:team,priority:true)
        band?.stop()
        band = next("band."+String(team))
        band?.volume = 0
        band?.play()
        band?.setVolume(0.52,fadeDuration:1.1)
    }
    func finish(_ play: PassingDrill, match: Match, teams: [Int]) {
        guard live, let result = play.result else { return }
        if result == .breakup || result == .miss {
            effect("bounce",0.33)
            call(match.tryPlay ? "twoMiss":"miss",priority:true)
            return
        }
        if result == .touchdown || play.pickSix {
            if !match.tryPlay { touchdown(teams[play.pickSix ? 1-match.side:match.side]) }
            else if !play.pickSix { call("two",priority:true) }
            return
        }
        guard result != .pick, result != .fumble, result != .recovered, !play.tookKnee else { return }
        let stopped = play.tackler != nil || play.returnTackler != nil || result == .sack
        if stopped && Bool.random() { effect("whistle",0.13) }
        if play.returning {
            if stopped && result != .touchback { call("returnStop") }
            return
        }
        let mark = match.exactBall+play.exactGain
        if !match.tryPlay && mark <= 0 { call("safety",priority:true) }
        else if result == .sack { call("sack",priority:true) }
        else if !match.tryPlay && mark >= match.exactLine && mark < 99.95 { call("first") }
        else if stopped && play.gained < 0 { call("loss") }
        else if stopped && Bool.random() { call("tackle") }
    }
    func punt(on down: Int) {
        guard live else { return }
        call(down == 4 ? "puntFourth":"punt")
    }
    func finishKick(_ kick: SpecialTeams,match: Match,teams: [Int]) {
        guard live, let outcome = kick.outcome else { return }
        if outcome == .blocked { call("blocked",priority:true) }
        else if outcome == .touchdown { touchdown(teams[1-match.side]) }
        else if !kick.punt {
            let pat = match.stage == .conversion
            let key = outcome == .good ? (pat ? "pat":"good") : (pat ? "patMiss":"noGood")
            call(key,priority:true)
        } else if outcome == .tackled { call("returnStop") }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension CollegeAudio {
    func checkBundle() {
        let groups = catalog.groups
        precondition(groups["menu"]?.count == 57 && groups["title"]?.count == 1)
        let teams = groups.keys.filter { $0.hasPrefix("band.") }
        precondition(teams.count == 138 && teams.allSatisfy { groups["call.score." + String($0.dropFirst(5))] != nil })
        let ids = Set(groups.values.flatMap { $0 })
        for id in ids {
            autoreleasepool {
                precondition((player(id)?.duration ?? 0) > 0, "Bad bundled audio: "+id)
            }
        }
        let test = CollegeAudio()
        test.setAudible(true)
        test.enter(.other); test.setField(true)
        precondition(!test.live && !test.effect("hands",0))
        test.enter(.exhibition); test.setField(true)
        precondition(test.live && test.hasBed && test.music == nil)
        test.touchdown(141)
        precondition(test.last["call.score.141"] != nil && test.last["band.141"] != nil)
        test.touchdown(-1)
        precondition(test.last["call.score"] != nil && test.band == nil)
        test.setField(false)
        precondition(!test.live && !test.hasBed && test.voice == nil)
        test.setField(true); test.setAudible(false)
        precondition(!test.live && !test.hasBed)
        test.enter(.menu); test.setAudible(true)
        guard let track = test.music else { fatalError("Missing menu music") }
        test.enter(.menu)
        precondition(test.music === track)
        test.setAudible(false)
        precondition(!track.isPlaying)
        test.setAudible(true)
        precondition(test.music === track)
        test.audioPlayerDidFinishPlaying(track,successfully:true)
        precondition(test.music != nil && test.music !== track)
        test.enter(.other)
        precondition(test.music == nil)
        GameDiagnostics.shared.event("AUDIO","verified tracks=57 schools=138 samples=\(ids.count)")
    }
}
#endif
