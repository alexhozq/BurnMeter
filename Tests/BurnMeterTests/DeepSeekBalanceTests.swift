import Foundation
import Testing
@testable import BurnMeter

@Suite("DeepSeekBalance Tests")
struct DeepSeekBalanceTests {
    private static func makeCSTDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("Parses live CNY + zero USD response and hides zero currency")
    func parsesRealBalancePayload() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            {
              "currency": "CNY",
              "total_balance": "254.14",
              "granted_balance": "0.00",
              "topped_up_balance": "254.14"
            },
            {
              "currency": "USD",
              "total_balance": "0.00",
              "granted_balance": "0.00",
              "topped_up_balance": "0.00"
            }
          ]
        }
        """
        let offPeak = Self.makeCSTDate(2026, 12, 26, 16, 0)
        let snapshot = try #require(DeepSeekBalanceParser.parse(Data(json.utf8), at: offPeak))
        #expect(snapshot.isAvailable == true)
        #expect(snapshot.displayBalances.count == 1)
        #expect(snapshot.hasMultipleDisplayCurrencies == false)
        let primary = try #require(snapshot.primaryBalance)
        #expect(primary.currency == "CNY")
        #expect(primary.formattedTotal == "¥254.14")
        #expect(primary.granted == 0)

        let estFlash = try #require(primary.formattedEstimatedTokens(for: .flash, period: .offPeak, at: offPeak))
        #expect(estFlash == "~210M tokens")
    }

    @Test("Dual non-zero currencies stay separate without FX merging")
    func dualNonZeroCurrencies() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            { "currency": "USD", "total_balance": "10.00", "granted_balance": "0.00", "topped_up_balance": "10.00" },
            { "currency": "CNY", "total_balance": "100.00", "granted_balance": "10.00", "topped_up_balance": "90.00" }
          ]
        }
        """
        let offPeak = Self.makeCSTDate(2026, 12, 26, 16, 0)
        let snapshot = try #require(DeepSeekBalanceParser.parse(Data(json.utf8), at: offPeak))
        #expect(snapshot.hasMultipleDisplayCurrencies == true)
        #expect(snapshot.displayBalances.map(\.currency) == ["CNY", "USD"])

        let cny = snapshot.displayBalances[0]
        let usd = snapshot.displayBalances[1]
        #expect(cny.formattedEstimatedTokens(for: .flash, period: .offPeak, at: offPeak) == "~82.8M tokens")
        #expect(usd.formattedEstimatedTokens(for: .flash, period: .offPeak, at: offPeak) == "~55.2M tokens")
    }

    @Test("Handles zero, negative, and restricted positive balances")
    func zeroNegativeAndRestricted() throws {
        let offPeak = Self.makeCSTDate(2026, 12, 26, 16, 0)

        let zeroJSON = """
        {
          "is_available": false,
          "balance_infos": [
            { "currency": "CNY", "total_balance": "0.00", "granted_balance": "0.00", "topped_up_balance": "0.00" }
          ]
        }
        """
        let zeroSnap = try #require(DeepSeekBalanceParser.parse(Data(zeroJSON.utf8), at: offPeak))
        let zeroBal = try #require(zeroSnap.primaryBalance)
        #expect(zeroBal.isZero == true)
        #expect(zeroBal.isNegative == false)
        #expect(zeroBal.formattedTotal == "¥0.00")
        #expect(zeroBal.formattedEstimatedTokens(for: .flash, period: .offPeak, at: offPeak) == "0 tokens")

        let negJSON = """
        {
          "is_available": false,
          "balance_infos": [
            { "currency": "CNY", "total_balance": "-0.02", "granted_balance": "0.00", "topped_up_balance": "-0.02" }
          ]
        }
        """
        let negSnap = try #require(DeepSeekBalanceParser.parse(Data(negJSON.utf8), at: offPeak))
        let negBal = try #require(negSnap.primaryBalance)
        #expect(negBal.isNegative == true)
        #expect(negBal.formattedTotal == "-¥0.02")
        #expect(negBal.estimatedTokens(for: .flash, period: .offPeak, at: offPeak) == 0)

        let restrictedJSON = """
        {
          "is_available": false,
          "balance_infos": [
            { "currency": "CNY", "total_balance": "50.00", "granted_balance": "0.00", "topped_up_balance": "50.00" }
          ]
        }
        """
        let resSnap = try #require(DeepSeekBalanceParser.parse(Data(restrictedJSON.utf8), at: offPeak))
        #expect(resSnap.isAvailable == false)
        #expect(resSnap.primaryBalance?.total == Decimal(50))
    }

    @Test("Handles unknown currencies without crashing or guessing rates")
    func unknownCurrency() throws {
        let json = """
        {
          "is_available": true,
          "balance_infos": [
            { "currency": "EUR", "total_balance": "25.00", "granted_balance": "0.00", "topped_up_balance": "25.00" }
          ]
        }
        """
        let offPeak = Self.makeCSTDate(2026, 12, 26, 16, 0)
        let snap = try #require(DeepSeekBalanceParser.parse(Data(json.utf8), at: offPeak))
        let bal = try #require(snap.primaryBalance)
        #expect(bal.formattedTotal == "EUR 25.00")
        #expect(bal.estimatedTokens(for: .flash, period: .offPeak, at: offPeak) == nil)
        #expect(bal.formattedEstimatedTokens(for: .flash, period: .offPeak, at: offPeak) == nil)
    }

    @Test("Rejects malformed payloads cleanly")
    func rejectsMalformed() {
        #expect(DeepSeekBalanceParser.parse(Data("{}".utf8)) == nil)
        #expect(DeepSeekBalanceParser.parse(Data("{\"is_available\":true,\"balance_infos\":[]}".utf8)) == nil)
    }

    @Test("Matches M7 spec Table 4.3 benchmarks for 100.00 balance")
    func table43Benchmarks() throws {
        let cases: [(DeepSeekEstimateModel, String, Bool, Double, Double, Double)] = [
            (.flash, "CNY", false, 1.208, 82.78, 25.00),
            (.flash, "CNY", true, 2.416, 41.39, 12.50),
            (.v4Pro, "CNY", false, 4.560, 21.93, 7.41),
            (.v4Pro, "CNY", true, 9.120, 10.96, 3.70),
            (.flash, "USD", false, 0.1812, 551.88, 166.67),
            (.flash, "USD", true, 0.3624, 275.94, 83.33),
            (.v4Pro, "USD", false, 0.6688, 149.52, 50.51),
            (.v4Pro, "USD", true, 1.3376, 74.76, 25.25),
        ]
        let date = Self.makeCSTDate(2026, 12, 26, 16, 0)
        for (model, currency, isPeak, expectedBlended, expectedEstM, expectedFloorM) in cases {
            let rates = try #require(model.officialRates(currency: currency, isPeak: isPeak))
            let blended = NSDecimalNumber(decimal: rates.blendedPerMillion).doubleValue
            #expect(abs(blended - expectedBlended) < 1e-6)

            let bal = DeepSeekCurrencyBalance(
                currency: currency,
                total: Decimal(100),
                granted: 0,
                toppedUp: Decimal(100),
                totalRaw: "100.00",
                grantedRaw: "0.00",
                toppedUpRaw: "100.00"
            )
            let period: DeepSeekEstimatePeriod = isPeak ? .peak : .offPeak
            let estM = try #require(bal.estimatedTokens(for: model, period: period, at: date)) / 1_000_000
            let floorM = try #require(bal.outputFloorTokens(for: model, period: period, at: date)) / 1_000_000
            #expect(abs(estM - expectedEstM) < 0.02)
            #expect(abs(floorM - expectedFloorM) < 0.02)
        }
    }

    @Test("Peak/Off-Peak boundary checks in Asia/Shanghai")
    func peakBoundaries() {
        // 2026-12-28 is Monday
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 8, 59)) == false)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 9, 0)) == true)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 11, 59)) == true)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 12, 0)) == false)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 13, 59)) == false)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 14, 0)) == true)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 17, 59)) == true)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 28, 18, 0)) == false)
        // 2026-12-26 Saturday & 2026-12-27 Sunday
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 26, 10, 0)) == false)
        #expect(DeepSeekEstimateModel.isPeak(at: Self.makeCSTDate(2026, 12, 27, 15, 0)) == false)
    }

    @Test("Token formatter matches M7 spec rules")
    func tokenFormatterRules() {
        #expect(DeepSeekTokenFormatter.format(0) == "0")
        #expect(DeepSeekTokenFormatter.format(500) == "<1K")
        #expect(DeepSeekTokenFormatter.format(420_000) == "~420K")
        #expect(DeepSeekTokenFormatter.format(55_700_000) == "~55.7M")
        #expect(DeepSeekTokenFormatter.format(210_400_000) == "~210M")
        #expect(DeepSeekTokenFormatter.format(1_250_000_000) == "~1.25B")
    }

    @Test("HTTP error matrix via injected loader")
    func httpErrorMatrix() async {
        let now = Self.makeCSTDate(2026, 12, 26, 16, 0)
        @Sendable func response(_ status: Int, headers: [String: String]? = nil) -> HTTPURLResponse {
            HTTPURLResponse(
                url: DeepSeekBalanceClient.endpoint,
                statusCode: status,
                httpVersion: nil,
                headerFields: headers
            )!
        }

        let r401 = await DeepSeekBalanceClient.fetchBalance(apiKey: "bad", now: now) { _ in
            (Data(), response(401))
        }
        #expect(r401 == .failure(.invalidKey))

        let r402 = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            (Data(), response(402))
        }
        #expect(r402 == .failure(.insufficientBalance))

        let r429Header = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            (Data(), response(429, headers: ["Retry-After": "90"]))
        }
        #expect(r429Header == .failure(.rateLimited(retryAfter: 90)))

        let r429NoHeader = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            (Data(), response(429))
        }
        #expect(r429NoHeader == .failure(.rateLimited(retryAfter: nil)))

        let r503 = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            (Data(), response(503))
        }
        #expect(r503 == .failure(.serverUnavailable))

        let rTimeout = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            throw URLError(.timedOut)
        }
        #expect(rTimeout == .failure(.networkFailure))

        let rMalformed = await DeepSeekBalanceClient.fetchBalance(apiKey: "k", now: now) { _ in
            (Data("not-json".utf8), response(200))
        }
        #expect(rMalformed == .failure(.invalidResponse))
    }

    @Test("QuotaStore: zero network requests without key, 401 clears cache, 429 retains cache and backs off")
    @MainActor
    func quotaStoreLifecycle() async throws {
        // 1. No key -> zero network requests
        final class Counter: @unchecked Sendable { var value = 0 }
        let noKeyCalls = Counter()
        let noKeyStore = QuotaStore(
            deepSeekLoader: { _ in
                noKeyCalls.value += 1
                throw URLError(.badServerResponse)
            },
            keyResolver: { (nil, .none) }
        )
        noKeyStore.refreshDeepSeek(force: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(noKeyCalls.value == 0)
        #expect(noKeyStore.deepSeek == nil)
        #expect(noKeyStore.deepSeekError == nil)

        // 2. Successful fetch -> 429 retains cache & respects cooldown -> 401 clears cache
        final class ModeBox: @unchecked Sendable {
            var calls = 0
            var status = 200
            var body = Data("""
            {"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"100.00","granted_balance":"10.00","topped_up_balance":"90.00"}]}
            """.utf8)
        }
        let box = ModeBox()
        let store = QuotaStore(
            deepSeekLoader: { _ in
                box.calls += 1
                let resp = HTTPURLResponse(
                    url: DeepSeekBalanceClient.endpoint,
                    statusCode: box.status,
                    httpVersion: nil,
                    headerFields: box.status == 429 ? ["Retry-After": "120"] : nil
                )!
                return (box.body, resp)
            },
            keyResolver: { ("sk-test-fake", .keychain) }
        )

        let t0 = Self.makeCSTDate(2026, 12, 26, 16, 0)
        store.refreshDeepSeek(force: true, now: t0)
        try await Task.sleep(for: .milliseconds(80))
        #expect(box.calls == 1)
        #expect(store.deepSeek?.primaryBalance?.formattedTotal == "¥100.00")
        #expect(store.deepSeekError == nil)

        // 429 retains previous snapshot
        box.status = 429
        store.refreshDeepSeek(force: true, now: t0.addingTimeInterval(65))
        try await Task.sleep(for: .milliseconds(80))
        #expect(box.calls == 2)
        #expect(store.deepSeek?.primaryBalance?.formattedTotal == "¥100.00")
        #expect(store.deepSeekError == .rateLimited(retryAfter: 120))

        // Auto refresh inside 120s cooldown is skipped
        store.refreshDeepSeek(force: false, now: t0.addingTimeInterval(100))
        try await Task.sleep(for: .milliseconds(50))
        #expect(box.calls == 2)

        // 401 clears cached snapshot
        box.status = 401
        store.refreshDeepSeek(force: true, now: t0.addingTimeInterval(200))
        try await Task.sleep(for: .milliseconds(80))
        #expect(box.calls == 3)
        #expect(store.deepSeek == nil)
        #expect(store.deepSeekError == .invalidKey)

        // Auto refresh after 401 is stopped
        store.refreshDeepSeek(force: false, now: t0.addingTimeInterval(400))
        try await Task.sleep(for: .milliseconds(50))
        #expect(box.calls == 3)
    }
}
