import AVFoundation

// Stream long music tracks. For short cues, map each bank once and give the
// player just the requested M4A. The archive search index stays out of the app.
final class CollegeAudio: NSObject, AVAudioPlayerDelegate {
    enum Scene { case title, menu, exhibition, postgame, other }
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
    private var voice: AVAudioPlayer?, band: AVAudioPlayer?, pa: AVAudioPlayer?
    private var climate: AVAudioPlayer?
    private var pending = [String](), paParts = [String]()
    private var priority = 0
    private var recent = [String:TimeInterval]()
    private var weatherKey: String?
    private var generation = 0
    private var canSpeak: Bool { live || (scene == .postgame && audible) }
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
    private func next(_ key: String, cooldown: Double = 0) -> AVAudioPlayer? {
        guard let choices = catalog.groups[key] else { return nil }
        if remaining[key]?.isEmpty != false {
            var queue = choices.shuffled()
            if queue.count > 1 && queue.last == last[key] {
                let end = queue.count-1
                queue.swapAt(0,end)
            }
            remaining[key] = queue
        }
        let now = ProcessInfo.processInfo.systemUptime
        while let id = remaining[key]?.popLast() {
            if cooldown > 0 && now-(recent[id] ?? -100) < cooldown { continue }
            if let sound = player(id) {
                last[key] = id
                if cooldown > 0 { recent[id] = now }
                return sound
            }
        }
        return nil
    }

    func enter(_ newScene: Scene) {
        guard scene != newScene else { return }
        music?.stop(); music = nil
        field = false
        if newScene != .exhibition { weatherKey = nil }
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
                if let key = weatherKey {
                    climate = next(key); climate?.numberOfLoops = -1
                    climate?.volume = 0.28; climate?.play()
                }
                bed = next("bed")
                bed?.numberOfLoops = -1; bed?.volume = 0.4; bed?.play()
            }
        } else {
            generation += 1
            climate?.stop(); climate = nil
            clearSpeech()
            bed?.stop(); bed = nil
            swell?.stop(); swell = nil
            band?.stop(); band = nil
            for sound in effects.values { sound.stop() }
            effects.removeAll()
            if scene != .exhibition { banks.removeAll() }
        }
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === voice {
            voice = nil
            if flag && canSpeak && !pending.isEmpty { speakNext() }
            return
        }
        if player === pa {
            pa = nil
            if flag && canSpeak && !paParts.isEmpty { announceNext() }
            return
        }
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
    private func clearSpeech() {
        voice?.stop(); voice = nil; priority = 0
        pa?.stop(); pa = nil
        pending.removeAll(); paParts.removeAll()
    }
    func click() {
        guard audible && (scene == .menu || scene == .title || live),
              let sound = next("click") else { return }
        effects["click"]?.stop(); effects["click"] = sound
        sound.volume = 0.28; sound.play()
    }
    private func available(_ key: String) -> Bool { catalog.groups[key]?.isEmpty == false }

    // A sequence is one phrase, for example the away team followed by the home
    // team. Never play half a matchup or a score with an unknown number.
    @discardableResult
    private func say(_ keys: [String], rank: Int = 1) -> Bool {
        guard canSpeak, !keys.isEmpty, keys.allSatisfy(available) else { return false }
        if voice?.isPlaying == true && rank < 4 && (rank <= priority || rank < 2) { return false }
        guard let sound = next(keys[0],cooldown:rank >= 3 ? 0:8) else { return false }
        voice?.stop()
        priority = rank; pending = Array(keys.dropFirst())
        speak(sound)
        return true
    }
    private func speak(_ sound: AVAudioPlayer) {
        voice = sound; sound.delegate = self
        sound.volume = priority == 0 ? 0.35:0.47
        sound.play()
    }
    private func speakNext() {
        let key = pending.removeFirst()
        if let sound = next(key) { speak(sound) }
    }
    @discardableResult
    private func call(_ key: String, team: Int? = nil, rank: Int = 1) -> Bool {
        let base = "call."+key
        if let team, say([base+"."+String(team)],rank:rank) { return true }
        return say([base],rank:rank)
    }
    private func announce(_ keys: [String]) {
        guard canSpeak, !keys.isEmpty, keys.allSatisfy(available) else { return }
        pa?.stop(); paParts = keys; announceNext()
    }
    private func announceNext() {
        let key = paParts.removeFirst()
        guard let sound = next(key) else { paParts.removeAll(); return }
        pa = sound; sound.delegate = self
        sound.volume = voice?.isPlaying == true ? 0.15:0.3
        sound.play()
    }
    private func later(_ delay: Double,_ work: @escaping (CollegeAudio)->Void) {
        let stamp = generation
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self, self.generation == stamp, self.canSpeak else { return }
            work(self)
        }
    }
    private func analyze(_ key: String) {
        later(1.65) { a in
            if a.pa?.isPlaying != true { a.call(key,rank:0) }
        }
    }
    private func stadiumMusic(_ key: String,_ level: Float) {
        guard live, let sound = next(key,cooldown:5) else { return }
        band?.stop(); band = sound
        sound.volume = 0
        sound.play()
        sound.setVolume(level,fadeDuration:0.55)
    }

    private var teams = [Int]()
    private var home = 1, venue: Int?, night = false
    private var down = 1, offense = 0, opening = true, newDrive = true
    private var lastMiss = false, pressured = false, room = false, red = false
    private var nextStep = 0, nextRead = 0, runStart = 0
    private var names = [String]()
    private var closingMiss = false, longWinner = false, contactAtRelease = false
    private var team: Int { teams[offense] }
    private func location(_ side: Int) -> String { side == home ? "home":"away" }

    func configure(_ ids: [Int],home: Int,venue: Int?,weather: Int,light: Int,wind: Int) {
        guard scene == .exhibition else { return }
        self.teams = ids; self.home = home; self.venue = venue
        night = light == 4; opening = true; newDrive = true
        lastMiss = false; closingMiss = false; longWinner = false; red = false
        weatherKey = weather == 1 ? "rain":(wind >= 3 ? "wind":nil)
    }

    func kickoff(kicking id: Int,half: Bool) {
        guard live, teams.count == 2 else { return }
        newDrive = true
        if half {
            stadiumMusic("halfTime",0.27)
            call("half",team:id,rank:2)
            return
        }
        guard opening else { return }
        opening = false
        let host = teams[home], visitor = teams[1-home]
        let conference = Campus.team(host).conference
        let matchup = "conference."+(night ? "night.":"day.")+conference
        let sameConference = conference == Campus.team(visitor).conference
        let local = venue == host
        if local { stadiumMusic("chant.intro."+String(host),0.31) }
        if band == nil { stadiumMusic("intro",0.25) }
        // A real home venue, a conference game or a complete visitor / host
        // pair can introduce this exhibition. Never imply rankings or stakes.
        let roll = Int.random(in:0..<4)
        if roll == 0 && local && call("venue",team:host) { return }
        if roll == 1 && sameConference && call(matchup) { return }
        if roll == 2 && say(["call.visit."+String(visitor),"call.host."+String(host)]) { return }
        call("opening",team:id)
    }
    func period(_ match: Match) {
        guard live else { return }
        stadiumMusic("interval",0.25)
        switch match.quarter {
        case 2: call(match.score[0] == match.score[1] ? "firstTied":"secondQuarter",rank:2)
        case 4: call("fourthQuarter",rank:2)
        case 5: call("ot",rank:3)
        default: break
        }
    }
    func lineup(_ m: Match, players: DepthChart, returning: Bool) {
        guard live, teams.count == 2 else { return }
        offense = m.side; down = m.downs
        names = players.receivers.map { $0.surname.lowercased() }
        pressured = false; contactAtRelease = false; room = false
        nextStep = 0; nextRead = 0; runStart = 0
        if returning || m.tryPlay { return }
        let first = newDrive, enteringRed = !red && m.exactBall >= 80
        red = m.exactBall >= 80; newDrive = false
        let distance = m.exactLine-m.exactBall
        let yard = Int(m.exactBall.rounded()), mark = min(yard,100-yard)
        let role = location(offense)
        if (m.quarter == 2 || m.quarter == 4) && m.clock <= 45 && m.score[offense] <= m.score[1-offense] {
            effect("field.hurry",0.14)
        } else if offense != home && down >= 3 {
            effect("field.defense",0.14)
        } else if Int.random(in:0..<4) == 0 {
            effect(first ? "field.fans":"field.sideline",0.12)
        }
        if m.downs == 1 && m.exactLine == 100 {
            announce(["pa."+role+"Goal."+String(team)])
        } else if m.downs == 3 && offense != home && venue == teams[home] {
            stadiumMusic("chant.third."+String(teams[home]),0.29)
        }
        if voice?.isPlaying == true || Int.random(in:0..<5) == 0 { return }
        if m.exactLine == 100 && call("goal"+String(down),team:team) { return }
        if m.ot && first && m.otHalf == 0 && m.quarter <= 6 && m.ball == 75 &&
            call(m.quarter == 5 ? "otFirst":"otSecond",team:team) { return }
        if m.quarter == 4 && m.clock <= 60 && (1...8).contains(m.score[offense]-m.score[1-offense])
            && call("protect",team:team) { return }
        if enteringRed && call("red",team:team) { return }
        if down == 1 && m.distance == 10 && m.exactLine < 100 {
            if first && yard < 50 && call("drive."+String(yard)) { return }
            if Bool.random() && call((yard < 50 ? "own.":"their.")+String(mark)) { return }
            if call("cadence",team:team) { return }
        }
        if down == 2 && lastMiss && m.distance == 10 {
            if call("missedAt."+String(mark)) { return }
            if call("secondMiss") { return }
        }
        if down == 3 && offense != home && venue == teams[home] && Bool.random() {
            if m.pulse != nil && call("homeNoise",team:teams[home]) { return }
            if call("critical") { return }
        }
        if distance < 1 && (down == 2 || down == 3) {
            if call("inches",team:down == 3 ? team:nil) { return }
        }
        if (down == 2 || down == 3) && (distance <= 3 || distance >= 8) {
            if call((distance <= 3 ? "short":"long")+String(down),team:team) { return }
        }
        call("down"+String(down),team:team)
    }
    func adjust() {
        guard live else { return }
        effect("audible",0.25); effect("signal",0.24)
        call("check",rank:2)
    }
    func timeout(_ side: Int,match: Match) {
        guard live, teams.count == 2 else { return }
        let group = "pa.timeout."+String(teams[side])
        if available(group) { announce([group]) }
        else if !call(side == match.side ? "offTimeout":"defTimeout") { call("timeout") }
    }
    func snap(_ play: PassingDrill) {
        guard live else { return }
        generation += 1; clearSpeech(); band?.stop(); band = nil
        effect("hut",0.34); effect("pads",0.13)
        if play.scheme == 0 { effect("field.blitz",0.17) }
        if play.phase == .aiming && !play.handoff {
            if !call("go"+String(down)) && Bool.random() { call("drop") }
        }
    }
    func pass(_ play: PassingDrill) {
        guard live, !play.returning, let target = play.flight?.marks.receive else { return }
        let depth = (target.x-play.scrimmage)/20
        // A hurry and a hit at release have different analysis clips.
        contactAtRelease = play.front.contains { $0.free && ($0.rusher.pos-play.qb.pos).length < 5 }
            || play.coverage.indices.contains { !play.blocked($0) && (play.coverage[$0].pos-play.qb.pos).length < 5 }
        pressured = pressured || play.underPressure
        if target.x >= PassingDrill.goal { call("zonePass",rank:2) }
        else if depth >= 20 { call("deep",rank:2) }
        else if depth > 5 { call("pass") }
    }

    // Called only from the forward simulation. No random draws or player
    // construction during the ordinary frames between audio milestones.
    func movement(_ play: PassingDrill, escaped: Bool, cut: Bool) {
        guard live, play.phase != .dead else { return }
        let tick = play.ticks
        if play.phase == .aiming && tick >= nextRead {
            nextRead = tick+8
            if !pressured && play.underPressure {
                pressured = true; call("heat",rank:2)
            } else if !pressured && (132...139).contains(tick) { call("pocket") }
        }
        guard play.phase == .running else { return }
        if escaped { call("escape",rank:2) }
        else if cut { call("juke") }
        if tick >= nextStep {
            nextStep = tick+17
            if play.wrap == nil && !play.diving && play.runnerMotion.length > 0.8 {
                effect("steps",0.075)
            }
        }
        if !room && tick-runStart >= 45 && tick >= nextRead {
            nextRead = tick+12
            if play.interceptor != nil {
                room = true
                if !play.pickTouchback { call("pickReturn") }
            } else if play.wrap == nil && play.coverage.allSatisfy({ ($0.pos-play.ballSpot).length > 110 }) {
                room = true; call("room")
            } else if play.carrier == -1 && play.ballSpot.x >= play.scrimmage {
                room = true; call("rushLine")
            }
        }
    }
    func possession(_ play: PassingDrill) {
        guard live else { return }
        runStart = play.ticks; nextStep = runStart+10
        if play.interceptor != nil {
            effect("hands",0.55)
            call(play.deflections.count > 0 ? "pickTip":(play.catchHigh ? "jumpPick":"interception"),rank:3)
            return
        }
        if play.returning {
            effect("hands",0.48)
            if !play.canKneel { call("return") }
        } else if play.carrier == -1 {
            call("scramble")
        } else if let index = play.carrier {
            if !play.handoff { effect("hands",0.5) }
            if names.indices.contains(index) && Bool.random() && say(["name."+names[index]],rank:2) { return }
            if play.handoff { call("handoff"); return }
            let y = abs(play.ballSpot.y-240)
            if play.deflections.count > 0 { call("deflectCatch",rank:2) }
            else if play.catchHigh { call("jump",rank:2) }
            else if y > 140 { call("sideline",rank:2) }
            else if play.coverage.allSatisfy({ ($0.pos-play.ballSpot).length > 95 }) { call("roomCatch",rank:2) }
            else { call(y < 60 ? "middle":"catch",rank:2) }
        }
    }
    func looseBall() { call("loose",rank:3) }

    private func touchdown(_ id: Int, kind: String = "score") {
        if kind == "pickSix" || (!available("call.score."+String(id)) && kind != "score") {
            call(kind,rank:4)
        } else { call("score",team:id,rank:4) }
        band?.stop(); band = nil
        stadiumMusic("band."+String(id),0.54)
        effect("field.fansTD",0.2)
        if !available("call.score."+String(id)) { effect("ref.score",0.18) }
        if let side = teams.firstIndex(of:id) {
            later(1.1) { a in a.announce(["pa."+a.location(side)+"TD."+String(id)]) }
        }
    }
    func finish(_ play: PassingDrill, match m: Match, teams ids: [Int]) {
        guard live, let result = play.result else { return }
        let side = m.side, id = ids[side]
        let role = location(side)
        let mark = m.exactBall+play.exactGain
        let stopped = play.tackler != nil || play.returnTackler != nil || result == .sack
        let isMiss = result == .miss || result == .breakup
        lastMiss = isMiss
        closingMiss = isMiss && !m.ot && m.quarter == 4 && play.clockSeconds >= m.clock
        effects["pads"]?.stop()
        if result == .touchdown || play.pickSix {
            if !m.tryPlay {
                touchdown(ids[play.pickSix ? 1-side:side],kind:play.pickSix ? "pickSix":(play.caught ? "passTD":"rushTD"))
            } else if !play.pickSix {
                call(play.caught ? "two":"twoRun",rank:4)
            }
            return
        }
        if isMiss {
            effect("bounce",0.33); effect("field.missTalk",0.14)
            if m.tryPlay { call("twoMiss",rank:3) }
            else if m.downs == 4 { call("fourthMiss",rank:3) }
            else if m.downs == 3 { call("miss3",rank:3) }
            else if result == .breakup && play.landing.x >= PassingDrill.goal { call("zoneMiss",rank:3) }
            else { call("miss",rank:3) }
            if !m.tryPlay && m.downs < 4 {
                if m.downs == 3 && contactAtRelease { analyze("boothThird") }
                else if pressured { analyze("boothHeat") }
                else if Int.random(in:0..<4) == 0 { analyze("boothMiss") }
            }
            return
        }
        if result == .pick {
            if play.returnSafety { call("safety",rank:4); return }
            let defense = ids[1-side]
            announce(["pa."+location(1-side)+"Pick."+String(defense)])
            if side != home { stadiumMusic("chant.pick."+String(defense),0.32) }
            return
        }
        if result == .fumble || result == .recovered {
            call(result == .fumble ? "recoverDefense":"recover",rank:4)
            if result == .fumble {
                announce(["pa."+location(1-side)+"Recover."+String(ids[1-side])])
            }
            return
        }
        if play.tookKnee {
            call(play.returning ? "touchback":"kneel",rank:3)
            return
        }
        if stopped && Bool.random() { effect("whistle",0.13) }
        if play.returning {
            if result == .touchback { call("touchback",rank:2) }
            else if result != .kickOut && play.ballSpot.x <= 300 { call("safety",rank:4) }
            else if stopped { call("returnStop",rank:2) }
            return
        }
        if !m.tryPlay && mark <= 0 { call("safety",rank:4); effect("ref.safety",0.22); return }
        if result == .sack {
            call(play.carrier == -1 ? "sackRun":"sack",rank:3)
            effect("field.sackTalk",0.16)
            if !pressured && play.ticks > 165 { analyze("boothSack") }
        } else if !m.tryPlay && mark >= m.exactLine && mark < 99.95 {
            let yards = play.gained
            if stopped && down == 3 && mark-m.exactLine >= 4 { call("bigThird",rank:2) }
            else if stopped && (20...39).contains(yards) { call("bigFirst",rank:2) }
            else if stopped && !play.caught && (10...19).contains(yards) { call("firstRush",rank:2) }
            else if !stopped || !call("firstTackle",team:id,rank:2) { call("first",rank:2) }
            if side == home { stadiumMusic("chant.first."+String(id),0.29) }
            effect(play.caught && yards >= 15 ? "field.passTalk":"field.firstTalk",0.16)
        } else if !m.tryPlay && down == 4 {
            call(stopped ? "fourthShort":"turnover",rank:3)
            effect("field.stopTalk",0.17)
        } else if stopped {
            if down == 3 && m.exactLine-mark <= 2 { call("thirdShort",rank:2) }
            else if play.gained < 0 {
                call("loss",rank:2)
                if play.handoff, let i = play.tackler, play.pickup.indices.contains(i),
                   play.pickup[i] == -1 && !play.blocked(i) { analyze("boothLoss") }
            }
            else if play.gained == 0 { call("noGain") }
            else if play.caught && (6...10).contains(play.gained) { call("mediumGain") }
            else if (1...5).contains(play.gained) { call("shortGain") }
            else { call("tackle") }
            effect(play.impact != nil ? "field.hitTalk":"field.tackleTalk",0.14)
        }
        if !m.tryPlay && (play.outOfBounds || stopped) && m.downs != 4 {
            let yard = Int(mark.rounded())
            let spot = "pa."+role+(play.outOfBounds ? "Out.":"Spot.")+String(min(yard,100-yard))
            let gain = (play.gained < 0 ? "pa.loss.":"pa.gain.")+String(abs(play.gained))
            let key = play.outOfBounds || !available(gain) || Bool.random() ? spot:gain
            if available(key) && Int.random(in:0..<3) == 0 {
                later(0.85) { a in a.announce([key]) }
            }
        }
    }

    func setKick(_ kick: SpecialTeams,match m: Match) {
        guard live, teams.count == 2 else { return }
        let margin = m.score[m.side]-m.score[1-m.side]
        if kick.punt {
            if m.ball > 45 { call("pin") }
            else if m.downs == 4 { call("puntSet",team:teams[m.side]) }
        } else if m.stage == .conversion {
            call(m.ot && m.otHalf == 1 && margin == 0 ? "winPAT":"setPAT")
        } else if m.ot && m.otHalf == 1 && (-2...0).contains(margin) {
            call("otKick")
        } else if m.quarter == 4 && m.clock <= 3 && (-2...0).contains(margin) {
            call("winKick")
        } else { call("setFG") }
    }
    func kickContact(_ punt: Bool,down: Int) {
        guard live else { return }
        generation += 1; clearSpeech(); band?.stop()
        effect("kick",0.6)
        if punt { call(down == 4 ? "puntFourth":"punt") }
    }
    func puntReturn() {
        guard live else { return }
        effect("hands",0.5); call("puntReturn",rank:2)
    }
    func finishKick(_ kick: SpecialTeams,match m: Match,teams ids: [Int]) {
        guard live, let outcome = kick.outcome else { return }
        if outcome == .blocked {
            call("blocked",rank:3)
            if kick.punt { analyze("boothBlock") }
        } else if outcome == .touchdown {
            touchdown(ids[1-m.side])
        } else if !kick.punt {
            let pat = m.stage == .conversion
            let key = outcome == .good ? (pat ? "pat":"good") : (pat ? "patMiss":"noGood")
            call(key,rank:3)
            if outcome == .good { effect("ref.good",0.13) }
        } else if outcome == .tackled { call("returnStop",rank:2) }
        else if outcome == .touchback { call("puntBack",rank:2) }
        else if outcome == .out { call("puntOut",rank:2) }
    }

    // The model commits points after the whistle and any replay. Never infer a
    // lead change from the animation, the predicted landing or a pending try.
    static func newLeader(_ before: [Int],_ after: [Int]) -> Int? {
        guard after[0] != after[1] else { return nil }
        let side = after[0] > after[1] ? 0:1
        return before[side] < before[1-side] && after[side] > before[side] ? side:nil
    }
    private func scoreParts(_ score: [Int]) -> [String] {
        if score[0] == score[1] { return ["pa.tied."+String(score[0])] }
        let win = score[0] > score[1] ? 0:1, lose = 1-win
        return ["pa.winner."+String(teams[win]),"pa.wins."+String(score[win]),
                "pa.loser."+String(teams[lose]),"pa.loses."+String(score[lose])]
    }
    func resolved(_ old: Match,_ m: Match) {
        guard live, teams.count == 2 else { return }
        if old.side != m.side || old.stage == .receive || m.quarter != old.quarter && m.ot {
            newDrive = true; lastMiss = false; red = false
        }
        if old.score != m.score {
            longWinner = old.stage == .scrimmage && m.stage == .final && 117-old.ball >= 50
                && old.score[old.side] <= old.score[1-old.side] && m.score[old.side] > m.score[1-old.side]
                && m.score[old.side]-old.score[old.side] == 3
            if Self.newLeader(old.score,m.score) != nil {
                let key = old.quarter == 4 ? (old.clock <= 120 ? "finalLead":"lateLead"):"lead"
                if voice?.isPlaying == true { pending = ["call."+key] }
                else { call(key,rank:3) }
            }
            let parts = scoreParts(m.score)
            if m.stage != .final { later(0.65) { a in a.announce(parts) } }
        } else if m.stage == .scrimmage && old.stage == .scrimmage && old.side == m.side && !m.ot {
            if Int.random(in:0..<4) == 0 { effect("ref."+String(m.downs),0.17) }
        }
    }
    func final(_ match: Match) {
        guard scene == .exhibition, teams.count == 2 else { return }
        enter(.postgame)
        let delta = match.score[0]-match.score[1]
        let win = delta > 0 ? 0:1
        let pair = "rival."+String(teams[win])+"."+String(teams[1-win])
        if longWinner { call("longWinner",rank:3) }
        else if closingMiss { call("closeMiss",rank:3) }
        else if !call(pair,rank:3) {
            if abs(delta) >= 28 { call("boothBlowout") }
            else if match.score[0]+match.score[1] <= 17 { call("boothLow") }
        }
        let parts = scoreParts(match.score)
        later(0.75) { a in a.announce(parts) }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension CollegeAudio {
    func checkBundle() {
        precondition(Bundle.main.bundleIdentifier == "com.openbowl.heisman27")
        precondition(AVAudioSession.sharedInstance().category == .playback)
        let groups = catalog.groups
        precondition(groups["menu"]?.count == 57 && groups["title"]?.count == 1)
        let teams = groups.keys.filter { $0.hasPrefix("band.") }
        precondition(teams.count == 138 && teams.allSatisfy { groups["call.score." + String($0.dropFirst(5))] != nil })
        let ids = Set(groups.values.flatMap { $0 })
        precondition(ids.count == 5322 && catalog.samples.count == 5264)
        precondition(Self.newLeader([14,18],[20,18]) == 0)
        precondition(Self.newLeader([14,18],[14,21]) == nil)
        precondition(Self.newLeader([14,18],[18,18]) == nil)
        precondition(Self.newLeader([0,0],[0,3]) == nil)
        for id in ids {
            autoreleasepool {
                precondition((player(id)?.duration ?? 0) > 0, "Bad bundled audio: "+id)
            }
        }
        let test = CollegeAudio()
        test.setAudible(true)
        test.enter(.other); test.setField(true)
        precondition(!test.live && !test.effect("hands",0))
        test.enter(.exhibition)
        test.configure([141,35],home:1,venue:35,weather:1,light:1,wind:0)
        test.setField(true)
        precondition(test.climate != nil)
        let phrase = test.scoreParts([20,14])
        precondition(phrase == ["pa.winner.141","pa.wins.20","pa.loser.35","pa.loses.14"])
        precondition(phrase.allSatisfy(test.available))
        precondition(test.scoreParts([14,14]) == ["pa.tied.14"])
        test.announce(["pa.winner.141","pa.wins.999"])
        precondition(test.pa == nil)
        test.announce(phrase)
        precondition(test.pa != nil && test.paParts.count == 3)
        var before = Match(minutes:1,receive:0)
        before.stage = .scrimmage; before.side = 0; before.quarter = 4; before.clock = 42
        before.downs = 3; before.ball = 65; before.line = 73; before.score = [14,18]
        var after = before
        after.touchdown()
        test.resolved(before,before)
        precondition(test.last["call.finalLead"] == nil)
        test.resolved(before,after)
        precondition(test.last["call.finalLead"] != nil)
        precondition(test.live && test.hasBed && test.music == nil)
        test.touchdown(141)
        precondition(test.last["call.score.141"] != nil && test.last["band.141"] != nil)
        test.touchdown(-1)
        precondition(test.last["call.score"] != nil && test.band == nil)
        test.snap(PassingDrill(live:true,yard:25,contest:true))
        precondition(test.pa == nil && test.paParts.isEmpty && test.pending.isEmpty)
        test.setField(false)
        precondition(!test.live && !test.hasBed && test.voice == nil && test.climate == nil)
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
