import Foundation

// Run from the repository root. No SpriteKit or Xcode is required.
// swiftc -O Sources/PracticeRush.swift Tests/Rushes.swift -o /tmp/rushes && /tmp/rushes
@main
enum PracticeRushChecks {
    static func main() throws {
        let root = URL(fileURLWithPath:"Sources/PracticeRush",isDirectory:true)
        let index = try Data(contentsOf:root.appendingPathComponent("Frames.json"))
        let tiles = try JSONDecoder().decode([[Double]].self,from:index)
        precondition(tiles.count == RushTimeline.tileCount)
        for r in tiles {
            precondition(r.count == 6 && r[0] >= 0 && r[1] >= 0 && r[2] > 0 && r[3] > 0)
            precondition(r[0]+r[2] <= 1536 && r[1]+r[3] <= 684)
        }
        for id in 0...5 {
            let art = try Data(contentsOf:root.appendingPathComponent("preview-\(id).png"))
            precondition(art.starts(with:[137,80,78,71]))
        }
        let styles = PracticeRush.allCases
        precondition(styles.count == 5 && Set(styles.map(\.title)).count == 5)
        precondition(styles.map(\.duration) == [8.5,10,9.5,9,9.5])
        for style in styles {
            let clip = try Data(contentsOf:root.appendingPathComponent("\(style.rawValue).m4a"))
            precondition(clip.dropFirst(4).starts(with:"ftyp".utf8))
            let rush = RushTimeline(style)
            let highlight = rush.frame(at:style.highlightTime)
            var peak = 0
            for width in [480.0,585,720] {
                for tick in 0...Int(style.duration*60) {
                    let time = Double(tick)/60
                    let frame = rush.frame(at:time,width:width)
                    peak = max(peak,frame.count)
                    var last = -Double.infinity
                    for item in frame {
                        precondition(tiles.indices.contains(item.tile))
                        precondition(item.depth >= last && item.x.isFinite && item.y.isFinite)
                        precondition(item.scaleX.isFinite && item.scaleY.isFinite && item.radians.isFinite)
                        last = item.depth
                    }
                    let turf = frame[0]
                    precondition(turf.tile == 0 && turf.x <= 0.001 && turf.y <= 0.001)
                    precondition(turf.x+tiles[0][2]*turf.scaleX >= width-0.001)
                    precondition(turf.y+tiles[0][3]*turf.scaleY >= 269.999)
                    // The last two layers are the preview score and winner banner.
                    let score = frame.first { $0.depth == 401 }!
                    precondition(score.x == width/2 && score.tile == (time < 0.39 ? 1604:1605))
                }
                let last = rush.frame(at:style.duration,width:width)
                precondition(last.last?.tile == 1608 && last.last?.x == width/2)
            }
            // Seeking back to the same instant must replay exactly the same poses.
            precondition(highlight == rush.frame(at:style.highlightTime))
            precondition(highlight == RushTimeline(style).frame(at:style.highlightTime))
            let captain = highlight.first { $0.depth == 335 }!
            switch style {
            case .midfield:
                precondition(captain.radians < -0.5)
            case .goalposts:
                precondition(highlight.filter { $0.tile == 66 && $0.radians < -1.4 }.count == 2)
            case .tunnel:
                precondition(captain.x > rush.frame(at:1).first { $0.depth == 335 }!.x)
            case .spiral:
                precondition(highlight.filter { $0.tile == 1580 }.count > 380)
            case .twentySeven:
                precondition(highlight.filter { $0.tile == 1586 }.count > 100)
                precondition(highlight.filter { $0.tile == 1587 }.count > 100)
            }
            print("\(style.title) passed at 3 widths, peak \(peak) sprites")
        }
    }
}
