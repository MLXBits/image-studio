import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct ModelManagerRouterTests {
    @Test func aCustomModelShowsTheCustomEntry() {
        #expect(ModelManagerRouter.item(for: .custom) == .custom)
        #expect(ModelManagerRouter.item(for: .krea2) == .model(.krea2))
    }

    @Test func aUseRequestIsIgnoredWhileAJobRuns() {
        let request = ModelManagerRouter.UseRequest(model: .krea2, quantize: 4)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .flux3Klein, busy: true) == .ignore)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .krea2, busy: true) == .ignore)
    }

    @Test func aUseRequestForThePickedModelOnlySetsThePrecision() {
        let request = ModelManagerRouter.UseRequest(model: .krea2, quantize: 8)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .krea2, busy: false) == .setQuantize)
    }

    @Test func aUseRequestForAnotherModelSwitchesThePicker() {
        let request = ModelManagerRouter.UseRequest(model: .krea2, quantize: 4)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .flux3Klein, busy: false) == .switchModel)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .custom, busy: false) == .switchModel)
    }

    @Test func aCustomUseRequestSwitchesToCustomOrUpdatesIt() {
        let request = ModelManagerRouter.UseRequest(custom: .init(repo: "org/tune", loadsAs: .krea2))
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .krea2, busy: false) == .switchModel)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .custom, busy: false) == .setCustom)
        #expect(ModelManagerRouter.outcome(of: request, currentModel: .custom, busy: true) == .ignore)
    }

    @Test func everyEntryRoundTrips() {
        let items = FluxModelVariant.allCases.map { ModelManagerRouter.item(for: $0) }
            + [ModelManagerRouter.Item.custom, .seedVR2, .kandinsky, .gemma]
        for item in items {
            #expect(ModelManagerRouter.Item(storageValue: item.storageValue) == item)
        }
    }

    @Test func aStoredCustomModelReadsAsTheCustomEntry() {
        #expect(ModelManagerRouter.Item(storageValue: "model:custom") == .custom)
    }

    @Test func anUnknownEntryReadsAsNothing() {
        #expect(ModelManagerRouter.Item(storageValue: "model:retired-model") == nil)
        #expect(ModelManagerRouter.Item(storageValue: "") == nil)
    }

    @Test func theSelectionIsKeptAcrossLaunches() throws {
        let suite = "ModelManagerRouterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ModelManagerRouter(defaults: defaults).selection == .model(.flux3Klein))
        ModelManagerRouter(defaults: defaults).selection = .gemma
        #expect(ModelManagerRouter(defaults: defaults).selection == .gemma)
    }
}
