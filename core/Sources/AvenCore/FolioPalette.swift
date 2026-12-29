/// Recently accepted RGB values belong to the local picker, never to a drawing.
package struct FolioPalette {
    package private(set) var colors: [Int] = []

    package init(_ values: [Int]) {
        for rgb in values where (0...0xFFFFFF).contains(rgb) && !colors.contains(rgb) {
            colors.append(rgb)
            if colors.count == 8 { break }
        }
    }

    package func recording(_ rgb: Int) -> Self {
        Self([rgb] + colors)
    }
}
