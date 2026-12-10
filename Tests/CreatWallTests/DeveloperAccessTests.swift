import Foundation
import Testing
@testable import CreatWall

@MainActor
struct DeveloperAccessTests {
  @Test func freeFullVersionHasNoSubscriptionOrTrialExpiry() {
    let grant = WindowManagementFeature.unlimitedGrant
    #expect(grant.isValid())
    #expect(grant.isValid(at: Date().addingTimeInterval(100 * 365.25 * 24 * 3600)))
  }
}
