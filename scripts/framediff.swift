// Compares consecutive PNG frames (sorted by name) and counts the pairs where any pixel differs.
//   framediff [-v] frame01.png frame02.png …      prints "changed <k> of <n>"; -v adds one line per pair
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ path: String) -> (width: Int, bytes: [UInt8]) {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("can't read \(path)") }
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (w, buf)
}

var args = Array(CommandLine.arguments.dropFirst())
let verbose = args.first == "-v"
if verbose { args.removeFirst() }
let files = args.sorted()
guard files.count > 1 else { print("changed 0 of 0"); exit(0) }

var prev = pixels(files[0])
var changed = 0
for file in files.dropFirst() {
    let cur = pixels(file)
    var n = 0, lo = Int.max, hi = 0
    for i in stride(from: 0, to: cur.bytes.count, by: 4)
    where cur.bytes[i] != prev.bytes[i] || cur.bytes[i + 1] != prev.bytes[i + 1] || cur.bytes[i + 2] != prev.bytes[i + 2] {
        n += 1
        let x = (i / 4) % cur.width
        lo = min(lo, x); hi = max(hi, x)
    }
    if n > 0 { changed += 1 }
    if verbose { print("\((file as NSString).lastPathComponent): \(n) px changed\(n > 0 ? ", x \(lo)-\(hi)" : "")") }
    prev = cur
}
print("changed \(changed) of \(files.count - 1)")
