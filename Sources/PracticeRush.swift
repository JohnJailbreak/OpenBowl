import Foundation

// The five Florida crowd studies are an independent Practice Field timeline.
// Coordinates are in half-scale field pixels, with the origin at the top left.
enum PracticeRush: Int, CaseIterable, Sendable {
    case midfield = 1, goalposts, tunnel, spiral, twentySeven
    var title: String {
        switch self {
        case .midfield: return "MIDFIELD TOSS"
        case .goalposts: return "GOALPOST PARADE"
        case .tunnel: return "VICTORY TUNNEL"
        case .spiral: return "VICTORY SPIRAL"
        case .twentySeven: return "LIVING 27"
        }
    }

    var duration: Double {
        switch self {
        case .midfield: return 8.5
        case .goalposts: return 10
        case .tunnel: return 9.5
        case .spiral: return 9
        case .twentySeven: return 9.5
        }
    }
    var highlightTime: Double {
        switch self {
        case .midfield: return 5.38
        case .goalposts: return 5.20
        case .tunnel: return 6.55
        case .spiral: return 5.95
        case .twentySeven: return 6.50
        }
    }
}

struct RushSprite: Equatable {
    let tile: Int
    let x, y, depth, scaleX, scaleY, radians: Double
}

private struct Seeded {
    var seed: UInt64
    mutating func number() -> Double {
        seed &+= 0x9e3779b97f4a7c15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return Double((z ^ (z >> 31)) >> 11) / 9007199254740992.0
    }
    mutating func roll(_ n: Int) -> Int { Int(number() * Double(n)) }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b-a)*number() }
}
private func unit(_ x: Double) -> Double { min(1, max(0, x)) }
private func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double {
    let q = unit((x-a)/(b-a))
    return q*q*(3-2*q)
}
private func arc(_ t: Double) -> Double {
    let q = unit(t)
    return 4*q*(1-q)
}
private let tau = 2 * Double.pi

private struct Finish {
    var x, y: Double
    var band = 0
    var angle = 0.0
    var side = -1
    var flag = false
}

private struct Supporter {
    let x, y, phase: Double
    let look: Int
    var alt: Int
    var finish: Finish?
    var start = 0.0, duration = 0.0, curve = 0.0
    func cell(_ pose: Int, _ step: Int) -> Int {
        Art.fans + (alt*12 + pose*3 + step)*63 + look
    }
}

private struct Burst {
    let start, x, y, vx, vy, drag, spin, phase: Double
    let tint: Int
}

final class RushTimeline {
    let style: PracticeRush
    static let tileCount = Art.outlined + 24
    var duration: Double { style.duration }
    private var rng: Seeded
    private var crowd = [Supporter]()
    private var confetti = [Burst]()
    private var commands = [RushSprite]()
    private var t = 0.0, cameraX = 650.0, cameraY = 135.0, zoom = 1.0

    private var halfWidth = 240.0

    init(_ style: PracticeRush) {
        self.style = style
        rng = Seeded(seed: 270141 + UInt64(style.rawValue)*7)
        commands.reserveCapacity(2000)
        assignSeats()
        launchPaper()
    }

    // A dropped frame or a retry cannot alter the choreography. Wider phones see
    // more of the same field on both sides of the original 480 × 270 composition.
    func frame(at seconds: Double, width: Double = 480) -> [RushSprite] {
        halfWidth = width/2
        t = min(duration, max(0, seconds.isFinite ? seconds : 0))
        commands.removeAll(keepingCapacity: true)
        positionCamera()
        draw(Art.turf, 0, 0, -500)
        spectators()
        team()
        if style == .goalposts { uprights() }
        festivities()
        commands.sort { $0.depth < $1.depth }
        return commands
    }
}

private extension RushTimeline {
    func draw(_ tile: Int, _ x: Double, _ y: Double, _ z: Double,
              _ w: Double = 1, _ h: Double = 1, turn: Double = 0, screen: Bool = false) {
        let s = screen ? 1 : zoom
        let u = (screen ? x-240 : (x-cameraX)*s) + halfWidth
        let v = screen ? y : (y-cameraY)*s+135
        if tile != Art.turf && (u < -85 || u > halfWidth*2+85 || v < -90 || v > 360) { return }
        commands.append(RushSprite(tile: tile, x: u, y: v, depth: z, scaleX: s*w, scaleY: s*h, radians: turn))
    }
    func shade(_ x: Double, _ y: Double, _ w: Double = 1, _ h: Double = 1) {
        draw(Art.shadow, x+0.8, y, 36, w, h)
    }
    var march: Double {
        let q = unit((t-5.06)/4.94)
        return 224 * (q - 0.85*sin(tau*q)/tau)
    }
    var leadX: Double {
        let q = unit((t-1.12)/5.76)
        return 407 + 444*(q - 0.42*sin(tau*q)/tau)
    }
    func positionCamera() {
        switch style {
        case .midfield:
            cameraX = 650
            zoom = 1 + 0.37*ramp(t,2.3,6.45)
        case .goalposts:
            zoom = 1 + 0.55*ramp(t,0.55,4.35) - 0.21*ramp(t,6.15,9.35)
            cameraX = min(1299-halfWidth/zoom,1048 + 95*ramp(t,0.25,4.28) - march*0.655)
        case .tunnel:
            zoom = 1.04 + 0.28*ramp(t,0.4,4.5) - 0.18*ramp(t,5.8,8.4)
            cameraX = leadX + 85*(1-ramp(t,4.42,7.15)) - 47*ramp(t,6,8.2)
        case .spiral:
            zoom = 1 + 0.14*ramp(t,2.0,6.7)
            cameraX = 650
        case .twentySeven:
            zoom = 1.32 - 0.32*ramp(t,0,4.6)
            cameraX = 617 + 33*ramp(t,0,4.4)
        }
        cameraY = 135 + 20*(zoom-1)
    }
}

// Indices into the bundled nearest-neighbor sprite sheet.
private enum Art {
    static let turf = 0
    static let uf_run = 1
    static let uf_run_ball = 7
    static let uf_stand = 13
    static let uf_stand_ball = 14
    static let uf_celebrate = 15
    static let uf_jump_catch_ball = 20
    static let fsu_run = 29
    static let fsu_stand = 35
    static let cheer0 = 36
    static let goal = 66
    static let post = 67
    static let fans = 68
    static let shadow = 1580
    static let flash = 1581
    static let paper = 1582
    static let blueCard = 1586
    static let orangeCard = 1587
    static let flag = 1588
    static let flagL = 1596
    static let liveScore = 1604
    static let finalScore = 1605
    static let bar = 1606
    static let arrow = 1607
    static let winner = 1608
    static let captain = 1609
    static let outlined = 1633
}

// MARK: - Assign seats and routes once when a rush starts.

private extension RushTimeline {
    func destinations() -> [Finish] {
        var result = [Finish]()
        switch style {
        case .midfield:
            // Loose, staggered rows keep feet apart. A small pocket surrounds the captain.
            for row in -12...12 {
                for col in -18...18 {
                    let x = Double(col)*7.35 + Double(row & 1)*3.65 + rng.range(-1.3,1.3)
                    let y = Double(row)*5.1 + rng.range(-1.3,1.3)
                    let r = hypot(x/107,y/53)
                    if r > 0.42 && r < rng.range(0.84,1.18) && rng.number() > 0.07 {
                        result.append(Finish(x:650+x, y:151+y))
                    }
                }
            }
            for p in [(-89, -29),(80,-24),(-64,23),(68,31)] {
                result.append(Finish(x:650+Double(p.0),y:151+Double(p.1),flag:true))
            }
        case .goalposts:
            for row in -10...10 {
                for col in -16...8 {
                    let x = Double(col)*7.7 + Double(row & 1)*3.85 + rng.range(-1.2,1.2)
                    let y = Double(row)*5.8 + rng.range(-1.3,1.3)
                    if hypot((x+29)/91,y/52) < rng.range(0.91,1.19) && x<43 {
                        result.append(Finish(x:1246+x,y:149+y))
                    }
                }
            }
            for p in [(-95,-20),(-66,42),(18,-21)] {
                result.append(Finish(x:1246+Double(p.0),y:149+Double(p.1),flag:true))
            }
        case .tunnel:
            for i in 0..<59 {
                for sign in [-1.0,1.0] {
                    let x = 414 + 8.2*Double(i)
                    let lane = 149 + 7*sin((x-477)/83)
                    let space = 28 + 12*ramp(x,794,896)
                    for j in 0..<(3 + rng.roll(3)) {
                        let u = x + 4*Double(j&1) + rng.range(-0.85,0.85)
                        let v = lane + sign*(space+6*Double(j)) + rng.range(-1.3,1.3)
                        result.append(Finish(x:u, y:v, band:j, side:sign < 0 ? 0:1,
                                             flag:j==(sign>0 ? 2:0) && (i + (sign>0 ? 6:0))%15 == 4 && (i<48 || i>55)))
                    }
                }
            }
        case .spiral:
            // Elliptical tracks have different radii and alternate rotations.
            for band in 0..<5 {
                let n = [48,65,80,92,104][band]
                for j in 0..<n {
                    let a = tau * (Double(j)+0.3*Double(band))/Double(n)
                    let x = 650 + (76+Double(band)*17)*cos(a)
                    let y = 151 + (36+Double(band)*9)*sin(a)
                    result.append(Finish(x:x, y:y, band:band, angle:a, side:band%2, flag:band==4 && j%26==0))
                }
            }
        case .twentySeven:
            // Each digit is a point cloud of fans. Cards are held only after arrival.
            let digits = [
                ["0111110","1111111","1100011","0000011","0000111","0001110","0011100","0111000","1110000","1111111","1111111"],
                ["1111111","1111111","0000011","0000111","0000110","0001110","0001100","0011100","0011000","0111000","0110000"]
            ]
            for s in 0...1 {
                for (y,line) in digits[s].enumerated() {
                    for (x,ch) in line.enumerated() where ch=="1" {
                        for i in 0..<2 {
                            for j in 0..<2 {
                                let u = 650 + (s==0 ? -61.0:61.0) + (Double(2*x+i)-6.5)*7.6
                                let v = 157 + (Double(2*y+j)-10.5)*5.8
                                result.append(Finish(x:u, y:v, band:1, side:s))
                            }
                        }
                    }
                }
            }
            for sign in [-1.0,1.0] {
                for j in 0..<18 {
                    for i in 0..<3 {
                        let x = 650 + sign*(145+Double(i)*8+6*sin(Double(j)*0.35)) + rng.range(-1.3,1.3)
                        let y = 153 + (Double(j)-8)*7.3 + rng.range(-1.2,1.2)
                        result.append(Finish(x:x,y:y,flag:i==0 && j==4))
                    }
                }
            }
        }
        return result
    }

    func fan(_ x: Double, _ y: Double) -> Supporter {
        let male = rng.roll(100) < 65
        let shirt = rng.roll(100)
        let outfit = male ? (shirt<20 ? 1:0) : (shirt<35 ? 0:(shirt<85 ? 1:2))
        let variation = male ? 3 + outfit + (rng.roll(100)<30 ? 2:0) : outfit
        return Supporter(x:x,y:y,phase:rng.number(),look:variation*9+rng.roll(9),alt:rng.roll(100)<32 ? 1:0)
    }

    func assignSeats() {
        // Same seat pitch and aisles as StadiumArt.drawCrowd.
        let sections = [1...161,171...355,365...549,559...743,753...937,947...1131,1141...1300]
        for y in [5,11,17,23,29] {
            for span in sections {
                for x in stride(from:span.lowerBound+1,through:span.upperBound-6,by:8) {
                    crowd.append(fan(Double(x)+3.5,Double(y)))
                }
            }
        }
        let targets = destinations()
        // Match nearby front rows first. The remaining fans arrive from the near-side stands.
        // Process in a seeded order so an entire column cannot emerge at the same instant.
        var order = Array(targets.indices)
        for i in (1..<order.count).reversed() { order.swapAt(i,rng.roll(i+1)) }
        for index in order {
            let goal = targets[index]
            var pick: Int?
            let top = goal.y + rng.range(-17,17) < 149
            if top {
                let wish = goal.x + rng.range(-58,58)
                var best = 10000.0
                for i in crowd.indices where crowd[i].finish == nil && crowd[i].y >= 17 {
                    let d = abs(crowd[i].x-wish) + (29-crowd[i].y)*0.77
                    if d < best && abs(crowd[i].x-goal.x)<162 { pick=i; best=d }
                }
            }
            if pick == nil {
                let sx = min(1291,max(8,goal.x+rng.range(-115,115)))
                crowd.append(fan(sx,rng.range(286,336)))
                pick = crowd.count-1
            }
            guard let i = pick else { continue }
            let x = crowd[i].x, y = crowd[i].y
            let distance = hypot(x-goal.x,y-goal.y)
            var start = 0.42 + rng.range(0.0,1.36) + max(0,29-y)*0.027
            var transit = distance/rng.range(55,93)
            switch style {
            case .midfield:
                start += 0.0045*abs(goal.x-650)
                transit = min(transit,4.1)
            case .goalposts:
                start = 0.38 + rng.range(0,0.88)
                transit = min(3.23, distance/rng.range(68,94))
            case .tunnel:
                start = 0.47 + rng.range(0.0,0.65) + (goal.x-412)*0.006
                transit = min(2.66,distance/rng.range(71,102))
            case .spiral:
                start = 0.44 + rng.range(0,0.77) + 0.08*Double(4-goal.band)
                transit = min(3.8,distance/rng.range(70,103))
            case .twentySeven:
                start = 0.45 + rng.range(0,1.45)
                transit = min(3.78,distance/rng.range(60,94))
            }
            crowd[i].start = start
            crowd[i].duration = max(0.84,transit)
            crowd[i].curve = rng.range(-27,27)
            crowd[i].finish = goal
            if goal.side >= 0 { crowd[i].alt = goal.side }
        }
    }
}

// MARK: - Spectators, flags and synchronized card lifts.

private extension RushTimeline {
    func spectators() {
        let limit = halfWidth/zoom + 38
        for s in crowd {
            let phase = s.phase
            let phaseAngle = phase*tau
            guard let goal = s.finish, t >= s.start else {
                if abs(s.x-cameraX)>limit || s.y>38 { continue }
                let beat = (t*1.17+phase*4).truncatingRemainder(dividingBy:2.7)
                let wave = ramp(t,0.28,0.75)
                let cheer = beat<0.06+0.82*wave
                let turn = (t*0.7+phase*10).truncatingRemainder(dividingBy:3.5)
                let pose = cheer ? 3:(turn<0.58 ? 1:(turn<1.16 ? 2:0))
                draw(s.cell(pose,0),s.x,s.y-wave*arc(beat/0.51)*2.7,s.y)
                if wave>0.6 && (t+phase*7).truncatingRemainder(dividingBy:9) < 0.042 {
                    draw(Art.flash,s.x,s.y-8,33)
                }
                continue
            }
            let elapsed = t-s.start
            let u = unit(elapsed/s.duration)
            // Small launch acceleration, long stride and a controlled last step.
            let p = u - 0.46*sin(tau*u)/tau
            let settled = ramp(u,0.74,1)
            var x = s.x + (goal.x-s.x)*p + s.curve*sin(p*Double.pi)
            var y = s.y + (goal.y-s.y)*p
            var vx = goal.x-s.x + s.curve*Double.pi*cos(p*Double.pi)
            var runners = u<0.99
            var groupJump = 0.0
            var raising = false
            var cards = false
            var scale = 1.0
            switch style {
            case .midfield:
                // A ripple from the captain through the huddle on each toss.
                let delay = hypot(goal.x-650,(goal.y-151)*1.6)*0.0043
                let q = t-5.13-delay
                if q>0 {
                    let beat = q.truncatingRemainder(dividingBy:1.6)
                    groupJump = arc(beat/0.49)*6
                    raising = beat < 0.83
                }
            case .goalposts:
                x -= march + sin(phaseAngle+t*3.76)*2.85*ramp(t,5,6.5)
                if t>=5.2 {
                    runners = t<9.54
                    vx = -65
                    y += sin(t*2.25+phaseAngle)*1.85*ramp(t,5,6)
                }
                if t>4.15 && goal.x>1150 && abs(goal.y-149)<31 { raising = true }
                groupJump = arc((t-4.17-phase*0.41)/0.55)*4.5
            case .tunnel:
                let distance = goal.x - leadX
                let f = unit((t-6.25-phase*0.34)/1.45)
                let close = ramp(f,0,1) * ramp(goal.x,730,842)
                y += (goal.y<149 ? 1:-1)*close*10
                x += (849-goal.x)*close*0.15
                let q = (46-distance)/94
                if q>0 && q<1.8 {
                    groupJump = 7*arc(q)
                    raising = true
                }
                if f>0 && f<1 && goal.x>752 {
                    vx = 848-goal.x
                    runners = true
                }
            case .spiral:
                let b = Double(goal.band)
                let k = max(0,t-3.18)
                let dt = k*ramp(t,3.18,5.1)
                let sign = goal.band%2==0 ? 1.0 : -1.0
                let a = goal.angle + sign*dt*(0.55-b*0.055)
                let opening = 1+0.045*sin(4*k-b*0.9)*ramp(k,0,1)
                x += (650 + (76+b*17)*cos(a)*opening-goal.x)*settled
                y += (151 + (36+b*9)*sin(a)*opening-goal.y)*settled
                if t>3.3 && settled>0.8 {
                    runners = true; vx = -sin(a)*sign*50
                    let wave = (tau*5+a-t*3.35).truncatingRemainder(dividingBy:tau)
                    groupJump = 6*arc(wave/1.4)
                    raising = wave<2.23 || wave>5.72
                }
            case .twentySeven:
                if goal.band==1 {
                    let when = 5.27+(goal.x-529)*0.005
                    cards = t>=when && t<8.22+(goal.x-529)*0.005
                    raising = cards || (t>when-0.26 && t<when && u>=0.97)
                    groupJump = arc((t-when+0.05)/0.43)*5
                }
            }
            if abs(x-cameraX)>limit || y>307 { continue }
            let stride = (elapsed*(3.12+phase*0.72)+phase).truncatingRemainder(dividingBy:1)
            let step = runners ? (stride<0.39 ? 1:(stride>0.49 && stride<0.88 ? 2:0)):0
            var lift = runners ? abs(sin(stride*tau))*1.43:0
            // A fan's first jump clears the stands. The shadow stays on the ground.
            if s.y<31 { lift += arc((y-25)/27)*7.7 }
            var pose = runners ? (vx>9 ? 2:(vx < -9 ? 1:0)):0
            if !runners && !cards {
                let rhythm = (elapsed*(0.86+phase*0.48)+5*phase).truncatingRemainder(dividingBy:1.75)
                if rhythm < 0.72 || (rhythm<1.19 && phase>0.41) { pose=3 }
                else { pose = goal.x>650 ? 1:2 }
                lift += arc(rhythm/0.46)*(1.8+phase*3.5)
                x += sin(phaseAngle+t*3.3)*0.42
            }
            if raising || (runners && phase<0.18 && step>0) { pose=3 }
            lift += groupJump
            // No jump cut in sprite size on leaving a seat.
            scale += ramp(y,33,138)*0.065
            if y>40 { shade(x,y,0.78-0.02*lift,0.69) }
            let height = y-lift
            draw(s.cell(pose,step),x,height,y,scale,scale)
            if cards { draw(s.alt==1 ? Art.orangeCard:Art.blueCard,x,height-2,301+y*0.01,0.94,1) }
            if goal.flag {
                let direction = style == .goalposts ? 1.0:(goal.x > 650 ? 1.0:-1.0)
                draw((direction<0 ? Art.flagL:Art.flag)+(Int(t*9+phase*7)%8),x+2*direction,height,310,direction,1)
            }
        }
    }
}

// MARK: - The winning team, departing visitors and moving goalposts.

private extension RushTimeline {
    func team() {
        // Away players peel off toward their tunnel. The action remains centered on the winners.
        let formationX: Double = style == .goalposts ? 1052 : (style == .tunnel ? 472:650)
        for i in 0..<10 {
            let j = Double(i)
            let q = max(0,t-0.44-0.055*j)
            let x = formationX + 42 + 16*sin(j*4.4) + (style == .goalposts ? -1.0:1.0)*q*38
            let y = 104 + j*9.7 + (i%2==0 ? -1:1)*q*(52+j)
            if y<48 || y>279 { continue }
            shade(x,y)
            let tile = q>0 ? Art.fsu_run + Int(q*12 + j)%6:Art.fsu_stand
            draw(tile,x,y,y,style == .goalposts || q==0 ? -1:1,1)
        }
        for i in (0..<13).reversed() {
            let j = Double(i), a = (j-1)*tau/12
            let startX = formationX - 55 + 34*cos(a) + 11*sin(j*6)
            let startY = 148 + 42*sin(a)
            var x = startX, y = startY, lift = 0.0, flip = 1.0
            var isMoving = false, cheering = false
            var frame = Int(t*12.5+j)%6
            var animation = i==0 ? Art.uf_stand_ball:Art.uf_stand
            let stride = (0.56 + 0.046*j)
            let active = t > stride
            switch style {
            case .midfield, .spiral:
                let endX = 650 + (style == .midfield ? 30.0:44.0)*cos(a)
                let endY = 150 + (style == .midfield ? 17.0:19.0)*sin(a)
                let q = ramp(t,stride,2.15+0.084*j)
                x += (endX-startX)*q
                y += (endY-startY)*q
                if i==0 {
                    x = 640 + 10*q
                    y = 151
                    if t>=5.03 && style == .midfield {
                        let flight = (t-5.03).truncatingRemainder(dividingBy:1.6)
                        lift = arc(flight/1.17)*42
                        x += 3*sin(flight*5.37)*unit(lift/7)
                    }
                }
                isMoving = active && q<0.97
                cheering = q>=0.97
                flip = q>0.88 && endX>650 && i>0 ? -1:1
                if i>0 && style == .spiral && t>3 {
                    let theta = a-(t-3)*0.78*ramp(t,3,4.2)
                    x = 650+44*cos(theta)
                    y = 150+19*sin(theta)
                    isMoving=true; cheering=false; flip=sin(theta)>0 ? 1:-1
                }
            case .goalposts:
                let q = unit((t-stride)/2.22)
                let endX = 1138+14*cos(a)
                let endY = 150+39*sin(a)
                x += (endX-x)*q - march
                y += (endY-y)*q
                flip = t>=4.7 ? -1:1
                isMoving = (active && q<1) || (t>5.37 && t<9.55)
                cheering = q>=1 && !isMoving
            case .tunnel:
                let last = unit((t-6.38-0.05*j)/1.83)
                let targetX = 851 + 17*cos(a)
                let targetY = 144 + 14*sin(a)
                x = leadX - j*9 - (i>0 ? 13:0)
                y = 149 + 7*sin((x-477)/83) + (i==0 ? 0:(i%2==0 ? -10:10))
                if i>0 {
                    x += (targetX-x)*ramp(last,0,1)
                    y += (targetY-y)*ramp(last,0,1)
                }
                isMoving = t>1.12 && (i==0 ? t<6.75:last<0.97)
                cheering = t>5 && !isMoving
                if i==0 { lift = arc((t-5.91)/0.86)*19 }
            case .twentySeven:
                let q = ramp(t,stride,2.41+0.105*j)
                let endX = 650+(i==0 ? 0:((i<7 ? j-7:j-6)*13))
                x += (endX-startX)*q
                y += (85-abs(j-6)*0.6-y)*q
                if i==0 { y += q*0.7 }
                flip = x>650 && q>0.9 ? -1:1
                isMoving = active && q<0.99
                cheering = q>=0.99
            }
            if isMoving {
                animation = (i==0 ? Art.uf_run_ball:Art.uf_run) + frame
            } else if cheering {
                let beat = (t*1.3+j*0.67).truncatingRemainder(dividingBy:1.64)
                frame = beat<0.93 ? 0:1
                animation = Art.uf_celebrate + frame
                lift += arc(beat/0.57)*4.4
            }
            if i==0 && lift>6 {
                animation = Art.uf_jump_catch_ball + (lift>12 ? 2:1)
            }
            let scale = i==0 ? 1.28:1.02
            shade(x,y,1.13-min(lift/75,0.45),0.92)
            let z = i==0 ? 335.0:y+0.12
            let tile = (i==0 ? Art.captain:Art.outlined) + animation - Art.uf_run
            if i==0 && style == .midfield && lift>6 {
                let pitch = 1.24*sin((t-5.03).truncatingRemainder(dividingBy:1.6)*2.69)
                draw(tile,x+11*sin(pitch),y-lift-8*(1-cos(pitch)),z,scale,scale,turn:-pitch)
            } else {
                draw(tile,x,y-lift,z,scale*flip,scale)
            }
            if i==0 && (t<1.5 || (style == .tunnel && t<6.2)) {
                draw(Art.arrow,x,y-lift-24+sin(t*7)*1.2,338)
            }
        }
    }
    func uprights() {
        for g in 0...1 {
            for i in 0..<5 {
                let x = Double(1160+g*15+i*15)
                let y = g==0 ? 50+Double(i%2)*5:264-Double(i%2)*5
                let phase = Int(t*6+Double(i)*2.5)%10
                draw(Art.cheer0+((g+i)%3)*10+phase,x,y,y)
            }
        }
        // The padded base stays in place. The two uprights turn on a shared crossbar.
        let pivot = ramp(t,3.86,5.12)
        let turn = -Double.pi*0.5*pivot + 0.04*sin(8*t)*ramp(t,5.12,5.45)
        let x = 1246 - march - 16*pivot
        let y = 121 + pivot*(5 + 2.4*sin(t*6.3))
        draw(Art.post,1253,136,154)
        draw(Art.bar,x,y,320)
        draw(Art.goal,x,y-16.5,321,1,1,turn:turn)
        draw(Art.goal,x,y+16.5,322,1,1,turn:turn)
    }
}

// MARK: - Confetti, final score and winner banner in screen coordinates.

private extension RushTimeline {
    func launchPaper() {
        for moment in [0.92, style.highlightTime, duration-1.55] {
            for side in [-1.0,1.0] {
                let count = moment<1 ? 35 : (moment==style.highlightTime ? 108:49)
                for _ in 0..<count {
                    let fan = rng.range(0.42,1.44)
                    let speed = rng.range(134,337)
                    let start = moment + rng.range(0,0.29)
                    let tint = [0,0,1,1,2,3][rng.roll(6)]
                    confetti.append(Burst(start:start,x:240 + side*rng.range(196,230),
                                           y:217+rng.range(0,30),vx:-side*speed*cos(fan),vy:-speed*sin(fan),
                                           drag:rng.range(0.60,1.25),spin:rng.range(4.9,11),
                                           phase:rng.number()*tau,tint:tint))
                }
            }
        }
    }
    func festivities() {
        for p in confetti {
            let age = t-p.start
            if age<0 || age>5.8 { continue }
            let slow = (1-exp(-age*p.drag))/p.drag
            let x = p.x + p.vx*slow + 7*sin(age*3+p.phase)*unit(age)
            // Soft terminal velocity. Heavy confetti descends sooner.
            let y = p.y + (p.vy-69)*slow + age*69 + 4*sin(p.phase+age*2.74)
            if abs(x-240)>halfWidth+3 || y>273 || y < -3 { continue }
            let f = abs(sin(p.spin*age+p.phase))
            draw(Art.paper+p.tint,x,y,390,0.35+0.93*f,0.72+0.42*(1-f),
                 turn:sin(age*4+p.phase)*1.46,screen:true)
        }
        draw(t<0.39 ? Art.liveScore:Art.finalScore,240,240,401,screen:true)
        let time = style.highlightTime + (style == .goalposts ? 1.75:0.47)
        if t>=time {
            let rise = ramp(t,time,time+0.35)
            draw(Art.winner,240,-26+33*rise,402,screen:true)
        }
    }
}
