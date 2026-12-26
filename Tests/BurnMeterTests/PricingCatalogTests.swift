import Foundation
import Testing
@testable import BurnMeter

@Suite("PricingCatalog Tests")
struct PricingCatalogTests {
    @Test("Normalizes all 13 observed model IDs accurately")
    func normalizesObservedModels() {
        let catalog = PricingCatalog.defaultCatalog
        let cases: [(raw: String, expectedDisplay: String, expectedFamily: String)] = [
            ("gemini-4-carbon-high", "Gemini Carbon · High", "Gemini Carbon"),
            ("gemini-helium-medium", "Gemini Helium · Medium", "Gemini Helium"),
            ("gemini-4-hydrogen-xhigh", "Gemini Hydrogen · XHigh", "Gemini Hydrogen"),
            ("gemini-4-hydrogen-tiered-high", "Gemini Hydrogen · Tiered High", "Gemini Hydrogen"),
            ("gemini-4-hydrogen-high", "Gemini Hydrogen · High", "Gemini Hydrogen"),
            ("gemini-4-hydrogen-medium", "Gemini Hydrogen · Medium", "Gemini Hydrogen"),
            ("gemini-4-neon-xhigh", "Gemini Neon · XHigh", "Gemini Neon"),
            ("gemini-4-neon-high", "Gemini Neon · High", "Gemini Neon"),
            ("gemini-4-neon-medium", "Gemini Neon · Medium", "Gemini Neon"),
            ("gemini-pro-orchestrator-neon", "Orchestrator (Neon)", "Orchestrator"),
            ("gemini-flash-worker-agy", "Gemini Flash · Worker", "Gemini Flash"),
            ("claude-sonnet-5-5-medium", "Claude Sonnet 5.5 · Medium", "Claude Sonnet 5.5"),
            ("claude-opus-5-5-high", "Claude Opus 5.5 · High", "Claude Opus 5.5"),
        ]

        for item in cases {
            let info = catalog.normalize(item.raw)
            #expect(info.displayName == item.expectedDisplay)
            #expect(info.family == item.expectedFamily)
            #expect(info.colorHex.hasPrefix("#"))
            #expect(info.darkColorHex.hasPrefix("#"))
        }
    }

    @Test("Normalizes unseen variants and falls back safely for unknown models")
    func normalizesVariantsAndUnknowns() {
        let catalog = PricingCatalog.defaultCatalog

        let variant = catalog.normalize("gemini-4-argon-low")
        #expect(variant.displayName == "Gemini Argon · Low")
        let variantPrice = catalog.pricing(for: "gemini-4-argon-low")
        #expect(variantPrice.isEstimatedFallback == true)

        let claudeVariant = catalog.normalize("claude-haiku-5-5-low")
        #expect(claudeVariant.displayName == "Claude Haiku 5.5 · Low")

        let unknown = catalog.normalize("mystery_local_llm")
        #expect(unknown.displayName == "Mystery Local LLM")
        let fallbackPrice = catalog.pricing(for: "mystery_local_llm")
        #expect(fallbackPrice.isEstimatedFallback == true)
        #expect(fallbackPrice == PricingCatalog.fallbackPricing)
    }

    @Test("Loads wrapped and flat pricing.json overrides and handles malformed JSON")
    func loadsUserOverrides() throws {
        let wrappedJSON = """
        {
          "models": {
            "gemini-4-neon-xhigh": { "input": 10.0, "cacheRead": 1.0, "output": 40.0 },
            "custom-model": { "input": 4.0, "cache_read": 0.4, "output": 12.0 }
          }
        }
        """
        let wrapped = PricingCatalog.parseOverrideData(Data(wrappedJSON.utf8))
        let neonRate = wrapped.pricing(for: "gemini-4-neon-xhigh")
        #expect(neonRate.input == 10.0)
        #expect(neonRate.cacheRead == 1.0)
        #expect(neonRate.output == 40.0)
        #expect(neonRate.isEstimatedFallback == false)

        let customRate = wrapped.pricing(for: "custom-model")
        #expect(customRate.input == 4.0)
        #expect(customRate.cacheRead == 0.4)
        #expect(customRate.output == 12.0)
        #expect(customRate.isEstimatedFallback == false)

        let flatJSON = """
        {
          "gemini-4-carbon-high": { "input": 7.5, "cacheRead": 0.75, "output": 30.0 }
        }
        """
        let flat = PricingCatalog.parseOverrideData(Data(flatJSON.utf8))
        #expect(flat.pricing(for: "gemini-4-carbon-high").input == 7.5)

        // Malformed JSON should safely degrade to built-in defaults.
        let malformed = PricingCatalog.parseOverrideData(Data("{not valid json".utf8))
        let defaultCarbon = PricingCatalog.defaultCatalog.pricing(for: "gemini-4-carbon-high")
        #expect(malformed.pricing(for: "gemini-4-carbon-high") == defaultCarbon)
        #expect(!malformed.validationWarnings.isEmpty)
    }

    @Test("Rejects negative, NaN, missing-field, and boolean entries per-item without dropping siblings")
    func invalidEntriesFallbackToBuiltInDefaults() {
        let json = """
        {
          "_comment": "ignore me",
          "models": {
            "gemini-4-carbon-high": { "input": -2.0, "cacheRead": 0.25, "output": 12.0 },
            "gemini-4-neon-xhigh": { "input": 1.5, "output": 8.0 },
            "gemini-helium-medium": { "input": true, "cacheRead": 0.05, "output": 2.5 },
            "claude-opus-5-5-high": { "input": 9.0, "cacheRead": 0.9, "output": 45.0 }
          }
        }
        """
        let parsed = PricingCatalog.parseOverrideData(Data(json.utf8))

        // Invalid entries fall back to built-in default (NOT clamped to 0.0!).
        #expect(parsed.pricing(for: "gemini-4-carbon-high") == PricingCatalog.defaultCatalog.builtInPricing(for: "gemini-4-carbon-high"))
        #expect(parsed.pricing(for: "gemini-4-neon-xhigh") == PricingCatalog.defaultCatalog.builtInPricing(for: "gemini-4-neon-xhigh"))
        #expect(parsed.pricing(for: "gemini-helium-medium") == PricingCatalog.defaultCatalog.builtInPricing(for: "gemini-helium-medium"))
        #expect(parsed.validationWarnings.count == 3)

        // Sibling valid entry survives.
        let opus = parsed.pricing(for: "claude-opus-5-5-high")
        #expect(opus.input == 9.0)
        #expect(opus.cacheRead == 0.9)
        #expect(opus.output == 45.0)

        // Direct init also rejects NaN/negative/Inf instead of clamping to zero.
        let direct = PricingCatalog(userOverrides: [
            "gemini-4-carbon-high": ModelPricing(input: .nan, cacheRead: 0.2, output: 12.0),
            "gemini-4-neon-xhigh": ModelPricing(input: -1.0, cacheRead: 0.1, output: 5.0),
            "gemini-helium-medium": ModelPricing(input: 1.0, cacheRead: .infinity, output: 2.0),
        ])
        #expect(direct.userOverrides.isEmpty)
        #expect(direct.validationWarnings.count == 3)
        #expect(direct.pricing(for: "gemini-4-carbon-high") == PricingCatalog.defaultCatalog.builtInPricing(for: "gemini-4-carbon-high"))
    }

    @Test("Saves overrides atomically and round-trips cleanly while rejecting invalid inputs")
    func atomicSaveRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("burnmeter-pricing-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("pricing.json")

        let overrides: [String: ModelPricing] = [
            "gemini-4-carbon-high": ModelPricing(input: 3.25, cacheRead: 0.32, output: 14.5),
            "my-custom-prefix": ModelPricing(input: 1.1, cacheRead: 0.11, output: 4.4),
        ]
        try PricingCatalog.saveOverrides(overrides, to: fileURL)
        #expect(PricingCatalog.overrideFileModificationDate(at: fileURL) != nil)

        let reloaded = PricingCatalog.load(overrideURL: fileURL)
        #expect(reloaded.validationWarnings.isEmpty)
        #expect(reloaded.pricing(for: "gemini-4-carbon-high").input == 3.25)
        #expect(reloaded.pricing(for: "my-custom-prefix-v2").output == 4.4)

        #expect(throws: (any Error).self) {
            try PricingCatalog.saveOverrides(
                ["bad-model": ModelPricing(input: -0.5, cacheRead: 0.1, output: 1.0)],
                to: fileURL
            )
        }
        #expect(throws: (any Error).self) {
            try PricingCatalog.saveOverrides(
                ["   ": ModelPricing(input: 1.0, cacheRead: 0.1, output: 1.0)],
                to: fileURL
            )
        }
    }

    @Test("Calculates estimatedCost and cacheSavedCost with uncached input_tokens")
    func calculatesCostAndCacheSavings() {
        let catalog = PricingCatalog(userOverrides: [
            "test-model": ModelPricing(input: 4.0, cacheRead: 0.4, output: 20.0)
        ])

        let breakdown = catalog.costBreakdown(
            inputTokens: 500_000,
            cacheReadTokens: 1_500_000,
            outputTokens: 100_000,
            rawModel: "test-model"
        )
        #expect(abs(breakdown.estimatedCost - 4.6) < 1e-9)
        #expect(abs(breakdown.cacheSavedCost - 5.4) < 1e-9)
        #expect(breakdown.isFallback == false)
    }
}
