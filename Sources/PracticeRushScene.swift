import AVFoundation
import SpriteKit
import UIKit

private extension PracticeRush {
    static func asset(_ name: String, _ type: String) -> URL? {
        Bundle.main.url(forResource:name,withExtension:type,subdirectory:"PracticeRush")
    }
}

// A separate scene borrows the practice SKView. It never constructs a Match,
// runs a play or updates the regular FieldScene.
@MainActor
final class PracticeRushScene: SKScene {
    private struct Frame {
        let texture: SKTexture
        let size: CGSize
        let anchor: CGPoint
    }
    private var frames: [Frame] = []
    private var pool: [SKSpriteNode] = []
    private var tiles: [Int] = []
    private var timeline: RushTimeline
    private var remaining: ArraySlice<PracticeRush>
    private var audio: AVAudioPlayer?
    private var previousTime: TimeInterval?
    private var active = UIApplication.shared.applicationState == .active
    private var finished = false
    private(set) var elapsed = 0.0
    var style: PracticeRush { timeline.style }
    var onFinish: (() -> Void)?

    init?(selection: PracticeRush?, bounds: CGSize) {
        let queue = selection.map { [$0] } ?? PracticeRush.allCases
        guard let first = queue.first,
              let sheetURL = PracticeRush.asset("Stadium","png"),
              let indexURL = PracticeRush.asset("Frames","json"),
              let data = try? Data(contentsOf:indexURL),
              let rects = try? JSONDecoder().decode([[Double]].self,from:data),
              let image = UIImage(contentsOfFile:sheetURL.path)?.cgImage,
              image.width == 1536, image.height == 684,
              rects.count == RushTimeline.tileCount else { return nil }
        timeline = RushTimeline(first)
        remaining = queue.dropFirst()
        super.init(size:Self.canvas(bounds))
        scaleMode = .aspectFit
        backgroundColor = rgba(0x07192b)
        let sheet = SKTexture(cgImage:image)
        sheet.filteringMode = .nearest
        let w = Double(image.width), h = Double(image.height)
        frames.reserveCapacity(rects.count)
        for r in rects {
            guard r.count == 6, r[0] >= 0, r[1] >= 0, r[2] > 0, r[3] > 0,
                  r[0]+r[2] <= w, r[1]+r[3] <= h else { return nil }
            // Atlas entries use top-left coordinates. SpriteKit uses bottom-left.
            let uv = CGRect(x:r[0]/w,y:1-(r[1]+r[3])/h,width:r[2]/w,height:r[3]/h)
            let sprite = SKTexture(rect:uv,in:sheet)
            sprite.filteringMode = .nearest
            frames.append(Frame(texture:sprite,size:CGSize(width:r[2],height:r[3]),
                                anchor:CGPoint(x:r[4]/r[2],y:1-r[5]/r[3])))
        }
        restart()
    }
    required init?(coder: NSCoder) { return nil }

    private static func canvas(_ bounds: CGSize) -> CGSize {
        let width = (270*bounds.width/max(1,bounds.height)).rounded()
        return CGSize(width:max(480,min(720,width)),height:270)
    }

    func fit(_ bounds: CGSize) {
        let canvas = Self.canvas(bounds)
        guard size != canvas else { return }
        size = canvas
        drawFrame()
    }

    func restart() {
        previousTime = nil
        finished = false
        elapsed = 0
        audio?.stop()
        audio = nil
        if Audio.shared.enabled, let url = PracticeRush.asset(String(style.rawValue),"m4a") {
            do {
                let player = try AVAudioPlayer(contentsOf:url)
                player.volume = 0.65
                player.prepareToPlay()
                audio = player
            } catch { GameDiagnostics.shared.failure("practice.rush.audio",error) }
        }
        GameDiagnostics.shared.event("PRACTICE",style.title)
        drawFrame()
    }

    func setActive(_ on: Bool) {
        active = on
        previousTime = nil
        if !on { audio?.pause() }
    }

    override func willMove(from view: SKView) {
        onFinish = nil
        audio?.stop()
        audio = nil
        super.willMove(from:view)
    }

    override func update(_ currentTime: TimeInterval) {
        guard active, !finished else { return }
        guard let previousTime else {
            // Start together on the first display tick, including after an interruption.
            self.previousTime = currentTime
            if let audio, Audio.shared.enabled {
                audio.currentTime = elapsed
                audio.play()
            }
            return
        }
        elapsed += max(0,currentTime-previousTime)
        self.previousTime = currentTime
        if elapsed < timeline.duration {
            drawFrame()
        } else if let next = remaining.popFirst() {
            timeline = RushTimeline(next)
            restart()
        } else {
            finished = true
            audio?.stop()
            // Leave SpriteKit's update pass before the controller changes scenes.
            // A tap on Retry or Rushes in the same frame cancels the pending exit.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.finished else { return }
                self.onFinish?()
            }
        }
    }

    private func drawFrame() {
        let commands = timeline.frame(at:elapsed,width:Double(size.width))
        // Reuse the nodes, subtextures and draw order across the whole playlist.
        // All siblings are appended in depth order and share a single atlas.
        while pool.count < commands.count {
            let node = SKSpriteNode()
            addChild(node)
            pool.append(node)
            tiles.append(-1)
        }
        for (i,cmd) in commands.enumerated() {
            let node = pool[i]
            if tiles[i] != cmd.tile {
                let frame = frames[cmd.tile]
                node.texture = frame.texture
                node.size = frame.size
                node.anchorPoint = frame.anchor
                tiles[i] = cmd.tile
            }
            if node.isHidden { node.isHidden = false }
            node.position = CGPoint(x:cmd.x,y:270-cmd.y)
            if node.xScale != cmd.scaleX { node.xScale = cmd.scaleX }
            if node.yScale != cmd.scaleY { node.yScale = cmd.scaleY }
            if node.zRotation != -cmd.radians { node.zRotation = -cmd.radians }
        }
        for i in commands.count..<pool.count where !pool[i].isHidden { pool[i].isHidden = true }
    }
}

extension Desk {
    var practiceRush: PracticeRushScene? { pitch.scene as? PracticeRushScene }

    // The only entry point is the build picker in Extras → Practice Field.
    func practiceRushMenu() {
        guard practiceSession == nil else { return }
        let c = menuPage("FIELD RUSHES",topBack:true) { self.openFieldTests() }
        c.label("FLORIDA 27  ·  FLORIDA STATE 24",240,31,8,0xafc5dd)
        let options: [PracticeRush?] = PracticeRush.allCases + [nil]
        for (i,style) in options.enumerated() {
            let rect = box(15+152*CGFloat(i%3),49+107*CGFloat(i/3),146,98)
            let title = style?.title ?? "PLAY ALL"
            let picture = PracticeRush.asset("preview-\(style?.rawValue ?? 0)","png")
                .flatMap { UIImage(contentsOfFile:$0.path) }
            let button = c.tile(title,rect,art:{ p in
                let inset = box(4,4,138,69)
                p.cg.saveGState()
                p.cg.interpolationQuality = .none
                picture?.draw(in:inset)
                p.cg.restoreGState()
                if style == nil {
                    p.rect(inset,0x041730,alpha:0.58)
                    p.polygon([(64,22),(89,38),(64,54)],MenuCanvas.yellow)
                }
                p.label(title,73,81,8,style == nil ? MenuCanvas.yellow:white,limit:136)
            }) { self.playPracticeRush(style) }
            button.accessibilityValue = style.map { "\($0.duration) seconds" } ?? "All five animations"
        }
    }

    private func playPracticeRush(_ style: PracticeRush?) {
        guard practiceSession == nil, let rush = PracticeRushScene(selection:style,bounds:view.bounds.size) else {
            notify("FIELD RUSHES","Could not load the practice artwork.")
            return
        }
        screen(field:true)
        pitch.presentScene(rush)
        rush.onFinish = { [weak self] in self?.practiceRushMenu() }
        key("RUSHES",box(8,3,70,24),0x101e32,8) { self.practiceRushMenu() }
        key("RETRY",box(402,3,70,24),0x101e32,8) { [weak rush] in rush?.restart() }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension Desk {
    // Start and finish at build selection so the next test can run a normal drill.
    func checkPracticeRushes(_ tap: @escaping (String)->Void, _ grab: @escaping (String)->Void,
                             done: @escaping ()->Void) {
        let savedTeams = teams, savedKits = kits, savedMatch = match.diagnosticState
        tap("FIELD RUSHES")
        grab("154-field-rushes")
        let styles = PracticeRush.allCases
        func playlist() {
            let enabled = Audio.shared.enabled
            Audio.shared.enabled = false
            tap("PLAY ALL")
            let rush = self.practiceRush!
            rush.setActive(true)
            // Advance through real end-of-clip transitions without spending
            // another 46.5 seconds waiting for the playlist on the CI runner.
            for style in styles {
                precondition(rush.style == style && rush.elapsed == 0)
                rush.checkAudio(false)
                rush.update(10)
                rush.update(10+style.duration)
            }
            Audio.shared.enabled = enabled
            DispatchQueue.main.async {
                precondition(self.practiceRush == nil && self.pitch.scene === self.scene)
                precondition(self.teams == savedTeams && self.kits == savedKits)
                precondition(self.match.diagnosticState == savedMatch && self.practiceSession == nil)
                tap("arrow.left")
                done()
            }
        }
        func select(_ i: Int) {
            guard i < styles.count else { playlist(); return }
            let style = styles[i]
            tap(style.title)
            let rush = self.practiceRush!
            precondition(rush.style == style && !self.playing && self.timer == nil)
            rush.checkAudio(Audio.shared.enabled)
            func highlight() {
                tap("RETRY")
                precondition(rush.elapsed == 0)
                rush.setActive(false)
                rush.update(100)
                rush.update(200)
                precondition(rush.elapsed == 0)
                rush.setActive(true)
                rush.update(201)
                rush.update(201+style.highlightTime+0.19)
                rush.setActive(false)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
                    grab("\(155+i)-rush-\(style.rawValue)")
                    tap("RUSHES")
                    precondition(self.pitch.scene === self.scene && self.pitch.isPaused)
                    rush.checkAudio(false)
                    select(i+1)
                }
            }
            if i == 0 {
                // Also require actual display callbacks from the foreground SKView.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.85) {
                    precondition(rush.elapsed > 0)
                    highlight()
                }
            } else { highlight() }
        }
        select(0)
    }
}

private extension PracticeRushScene {
    func checkAudio(_ expected: Bool) {
        if expected {
            guard let audio else { fatalError("Missing rush audio") }
            precondition(abs(audio.duration-style.duration) < 0.05)
        } else { precondition(audio == nil) }
    }
}
#endif
