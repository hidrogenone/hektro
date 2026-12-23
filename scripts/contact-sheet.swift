// Lays PNGs out in a 2-column grid with their file names under them.
// Usage: swift scripts/contact-sheet.swift OUT.png IN1.png IN2.png ...
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { print("usage: contact-sheet.swift OUT.png IN.png..."); exit(2) }
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("contact-sheet: \(message)\n".utf8))
    exit(1)
}
var images: [(String, NSImage)] = []
for path in args.dropFirst() {
    guard let image = NSImage(contentsOfFile: path) else { fail("cannot load input \(path)") }
    images.append((path, image))
}
let cellWidth: CGFloat = 900, labelHeight: CGFloat = 28, columns = 2
let cellHeight = images.map { cellWidth * $0.1.size.height / max($0.1.size.width, 1) }.max() ?? 500
let rows = (images.count + columns - 1) / columns
let size = NSSize(width: cellWidth * CGFloat(columns), height: (cellHeight + labelHeight) * CGFloat(rows))
let sheet = NSImage(size: size)
sheet.lockFocus()
NSColor(white: 0.12, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()
for (index, (path, image)) in images.enumerated() {
    let column = index % columns, row = index / columns
    let x = CGFloat(column) * cellWidth
    let top = size.height - CGFloat(row) * (cellHeight + labelHeight)
    let height = cellWidth * image.size.height / max(image.size.width, 1)
    image.draw(in: NSRect(x: x, y: top - height, width: cellWidth, height: height))
    let label = (path as NSString).lastPathComponent as NSString
    label.draw(at: NSPoint(x: x + 8, y: top - cellHeight - labelHeight + 6),
               withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .medium)])
}
sheet.unlockFocus()
guard let tiff = sheet.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { fail("cannot encode PNG for \(args[0])") }
do { try png.write(to: URL(fileURLWithPath: args[0])) } catch { fail("cannot write \(args[0]): \(error.localizedDescription)") }
print("wrote \(args[0])")
