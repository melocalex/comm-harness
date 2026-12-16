import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = CGFloat(size * scale)
        let image = NSImage(size: NSSize(width: n, height: n))
        image.lockFocus()
        let tile = NSBezierPath(roundedRect: CGRect(x: n*0.08, y: n*0.08, width: n*0.84, height: n*0.84), xRadius: n*0.19, yRadius: n*0.19)
        NSGradient(starting: .systemIndigo, ending: .systemTeal)!.draw(in: tile, angle: 55)
        let symbol = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(paletteColors: [.white]))!
        symbol.draw(in: CGRect(x: n*0.22, y: n*0.23, width: n*0.56, height: n*0.54))
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
