#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension VNCFramebuffer {
	struct ColorMap {
		let colors: [LocalPixel]
        let colorsCount: Int

		init(entries: VNCProtocol.SetColourMapEntries) {
			var colors = [LocalPixel]()
            
			// Wieldesk patch: the entries start at firstColour. Upstream crashes
			// when that is more than their number.
			let blank = LocalPixel(red: 0, green: 0, blue: 0)
			colors += Array(repeating: blank, count: Int(entries.firstColour))

			for entry in entries.colors {
				let localPixel = LocalPixel(red: entry.redUInt8,
											green: entry.greenUInt8,
											blue: entry.blueUInt8)

				colors.append(localPixel)
			}

			self.colors = colors
            self.colorsCount = colors.count
		}
	}
}

extension VNCFramebuffer.ColorMap {
	func colorAt(_ index: Int) -> VNCFramebuffer.LocalPixel? {
		guard index >= 0,
			  index < colorsCount else {
			return nil
		}

		let color = colors[index]

		return color
	}
}
