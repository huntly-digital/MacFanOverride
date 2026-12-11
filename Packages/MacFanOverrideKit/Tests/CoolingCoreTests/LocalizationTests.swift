import Foundation
import Testing
@testable import CoolingCore

@Test func russianComesFromThePackageCatalog() {
    #expect(localizedString("Quiet", bundle: coreBundle, russian: true) == "Тихо")
    #expect(localizedString("Quiet", bundle: coreBundle, russian: false) == "Quiet")
}

@Test func interpolationTranslatesAndFallsBack() {
    let n = 3
    #expect(localizedString("Fan \(n)", bundle: coreBundle, russian: true) == "Вентилятор 3")
    #expect(localizedString("Fan \(n)", bundle: coreBundle, russian: false) == "Fan 3")
}
