import DGCharts
import SwiftUI
import UIKit

/// DGCharts candlesticks with volume bars (ADR-001).
///
/// Updates are incremental: a change to the forming candle replaces the last entry and a new
/// candle appends one, so live ticks never rebuild the whole chart. The view follows the newest
/// candle until the user pans away; `isFollowingLatest` then turns `false` so the screen can
/// offer "Jump to now". Tapping a candle selects it for the OHLC tooltip.
struct CandleChartView: UIViewRepresentable {
    let series: CandleSeries
    @Binding var isFollowingLatest: Bool
    @Binding var selectedCandle: Candle?

    func makeCoordinator() -> Coordinator {
        Coordinator(isFollowingLatest: $isFollowingLatest, selectedCandle: $selectedCandle)
    }

    func makeUIView(context: Context) -> PriceChartView {
        let chart = PriceChartView()
        chart.delegate = context.coordinator
        chart.onLayout = { [weak coordinator = context.coordinator, weak chart] in
            guard let coordinator, let chart else { return }
            coordinator.fitPriceAxis(chart, to: coordinator.currentCandles)
        }
        chart.drawOrder = [CombinedChartView.DrawOrder.bar.rawValue, CombinedChartView.DrawOrder.candle.rawValue]
        chart.legend.enabled = false
        chart.chartDescription.enabled = false
        chart.noDataText = ""
        chart.backgroundColor = .clear
        chart.dragEnabled = true
        chart.pinchZoomEnabled = true
        chart.scaleYEnabled = false
        chart.doubleTapToZoomEnabled = false
        chart.highlightPerTapEnabled = true
        chart.highlightPerDragEnabled = false
        // The price axis is fitted to the visible candles by the coordinator (`fitPriceAxis`).
        chart.autoScaleMinMaxEnabled = false
        chart.minOffset = 4

        let xAxis = chart.xAxis
        xAxis.labelPosition = .bottom
        xAxis.drawGridLinesEnabled = false
        xAxis.labelTextColor = .secondaryLabel
        xAxis.labelCount = 4
        xAxis.granularity = 1
        xAxis.avoidFirstLastClippingEnabled = true

        chart.leftAxis.enabled = false
        let priceAxis = chart.rightAxis
        priceAxis.labelTextColor = .secondaryLabel
        priceAxis.gridColor = UIColor.separator.withAlphaComponent(0.3)
        priceAxis.labelCount = 5
        return chart
    }

    func updateUIView(_ chart: PriceChartView, context: Context) {
        context.coordinator.isFollowingLatest = $isFollowingLatest
        context.coordinator.selectedCandle = $selectedCandle
        context.coordinator.render(series.candles, in: chart, follow: isFollowingLatest)
    }

    @MainActor
    final class Coordinator: NSObject {
        var isFollowingLatest: Binding<Bool>
        var selectedCandle: Binding<Candle?>
        private var candles: [Candle] = []
        private let axisFormatter = DateAxisFormatter()

        init(isFollowingLatest: Binding<Bool>, selectedCandle: Binding<Candle?>) {
            self.isFollowingLatest = isFollowingLatest
            self.selectedCandle = selectedCandle
        }

        func render(_ newCandles: [Candle], in chart: CombinedChartView, follow: Bool) {
            defer { candles = newCandles }
            guard !newCandles.isEmpty else {
                chart.data = nil
                return
            }
            if let data = chart.data as? CombinedChartData,
               let candleSet = data.candleData?.dataSets.first as? CandleChartDataSet,
               let barSet = data.barData?.dataSets.first as? BarChartDataSet, canUpdateIncrementally(to: newCandles) {
                let last = newCandles.count - 1
                if newCandles.count == candles.count {
                    _ = candleSet.removeEntry(index: candleSet.count - 1)
                    _ = barSet.removeEntry(index: barSet.count - 1)
                }
                candleSet.append(Self.candleEntry(newCandles[last], index: last))
                barSet.append(Self.volumeEntry(newCandles[last], index: last))
                axisFormatter.candles = newCandles
                data.notifyDataChanged()
                chart.notifyDataSetChanged()
            } else {
                rebuild(newCandles, in: chart)
            }
            if follow {
                // `moveViewToX` places the viewport's *left* edge, so step back one visible width
                // to keep the newest candle at the right. (Passing the last index left the
                // y-axis auto-scaling to just the newest candle.)
                let leftEdge = Double(newCandles.count) - chart.visibleXRange
                chart.moveViewToX(max(leftEdge, -0.5))
            }
            fitPriceAxis(chart, to: newCandles)
        }

        /// Fits the price axis to the candles in view, with a little headroom. Runs after every
        /// render, pan, zoom and layout: before its first layout the chart has no size and defers
        /// `moveViewToX`, so a fit made then would cover the wrong candles and clip the real ones.
        func fitPriceAxis(_ chart: BarLineChartViewBase, to candles: [Candle]) {
            guard !candles.isEmpty else { return }
            let from = max(0, Int(chart.lowestVisibleX.rounded(.down)))
            let to = min(candles.count - 1, Int(chart.highestVisibleX.rounded(.up)))
            guard from <= to else { return }
            let visible = candles[from...to]
            guard let low = visible.map(\.low).min(), let high = visible.map(\.high).max() else { return }
            let lowValue = Self.double(low.value)
            let highValue = Self.double(high.value)
            let padding = max((highValue - lowValue) * 0.08, highValue * 0.0005)
            let minimum = lowValue - padding
            let maximum = highValue + padding
            guard chart.rightAxis.axisMinimum != minimum || chart.rightAxis.axisMaximum != maximum else { return }
            chart.rightAxis.axisMinimum = minimum
            chart.rightAxis.axisMaximum = maximum
            chart.notifyDataSetChanged()
        }

        /// Same history with the last candle updated, or exactly one candle appended.
        private func canUpdateIncrementally(to newCandles: [Candle]) -> Bool {
            guard let firstOld = candles.first, let firstNew = newCandles.first, firstOld.openTime == firstNew.openTime else {
                return false
            }
            if newCandles.count == candles.count {
                return candles.last?.openTime == newCandles.last?.openTime
            }
            return newCandles.count == candles.count + 1 && candles.last?.openTime == newCandles[candles.count - 1].openTime
        }

        private func rebuild(_ newCandles: [Candle], in chart: CombinedChartView) {
            axisFormatter.candles = newCandles
            chart.xAxis.valueFormatter = axisFormatter

            let candleSet = CandleChartDataSet(
                entries: newCandles.enumerated().map { Self.candleEntry($1, index: $0) },
                label: "BTC/USD"
            )
            candleSet.axisDependency = .right
            candleSet.increasingColor = .systemGreen
            candleSet.increasingFilled = true
            candleSet.decreasingColor = .systemRed
            candleSet.decreasingFilled = true
            candleSet.neutralColor = .secondaryLabel
            candleSet.shadowColorSameAsCandle = true
            candleSet.shadowWidth = 1
            candleSet.drawValuesEnabled = false
            candleSet.highlightColor = .label
            candleSet.highlightLineWidth = 0.5
            candleSet.highlightLineDashLengths = [4, 3]
            candleSet.drawHorizontalHighlightIndicatorEnabled = true

            let volumeSet = BarChartDataSet(
                entries: newCandles.enumerated().map { Self.volumeEntry($1, index: $0) },
                label: "Volume"
            )
            volumeSet.axisDependency = .left
            volumeSet.colors = [UIColor.secondaryLabel.withAlphaComponent(0.25)]
            volumeSet.drawValuesEnabled = false
            volumeSet.highlightEnabled = false

            let data = CombinedChartData()
            data.candleData = CandleChartData(dataSet: candleSet)
            let barData = BarChartData(dataSet: volumeSet)
            barData.barWidth = 0.7
            data.barData = barData

            // Volume bars use the hidden left axis, scaled so they fill the bottom quarter.
            let maxVolume = newCandles.map { NSDecimalNumber(decimal: $0.volume.value).doubleValue }.max() ?? 1
            chart.leftAxis.axisMinimum = 0
            chart.leftAxis.axisMaximum = max(maxVolume, 1) * 4

            chart.data = data
            chart.setVisibleXRange(minXRange: 10, maxXRange: 120)
            chart.highlightValue(nil)
            selectedCandle.wrappedValue = nil
        }

        private static func candleEntry(_ candle: Candle, index: Int) -> CandleChartDataEntry {
            CandleChartDataEntry(
                x: Double(index),
                shadowH: double(candle.high.value),
                shadowL: double(candle.low.value),
                open: double(candle.open.value),
                close: double(candle.close.value)
            )
        }

        private static func volumeEntry(_ candle: Candle, index: Int) -> BarChartDataEntry {
            BarChartDataEntry(x: Double(index), y: double(candle.volume.value))
        }

        /// Chart coordinates only. Prices shown as text always come from `Decimal`.
        private static func double(_ value: Decimal) -> Double {
            NSDecimalNumber(decimal: value).doubleValue
        }

        fileprivate func candle(atX x: Double) -> Candle? {
            let index = Int(x.rounded())
            return candles.indices.contains(index) ? candles[index] : nil
        }

        fileprivate var lastIndex: Int { candles.count - 1 }
        var currentCandles: [Candle] { candles }
    }
}

extension CandleChartView.Coordinator: @preconcurrency ChartViewDelegate {
    func chartValueSelected(_: ChartViewBase, entry: ChartDataEntry, highlight _: Highlight) {
        selectedCandle.wrappedValue = candle(atX: entry.x)
    }

    func chartValueNothingSelected(_: ChartViewBase) {
        selectedCandle.wrappedValue = nil
    }

    func chartTranslated(_ chartView: ChartViewBase, dX _: CGFloat, dY _: CGFloat) {
        updateFollowing(chartView)
    }

    func chartScaled(_ chartView: ChartViewBase, scaleX _: CGFloat, scaleY _: CGFloat) {
        updateFollowing(chartView)
    }

    private func updateFollowing(_ chartView: ChartViewBase) {
        guard let chart = chartView as? BarLineChartViewBase else { return }
        fitPriceAxis(chart, to: currentCandles)
        let following = chart.highestVisibleX >= Double(lastIndex) - 0.5
        if isFollowingLatest.wrappedValue != following { isFollowingLatest.wrappedValue = following }
    }
}

/// A combined chart that reports layout, so the price axis can be refitted once it has a size.
final class PriceChartView: CombinedChartView {
    var onLayout: (@MainActor () -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// Formats candle indices as times (intraday) or dates (daily).
final class DateAxisFormatter: AxisValueFormatter {
    var candles: [Candle] = []

    func stringForValue(_ value: Double, axis _: AxisBase?) -> String {
        let index = Int(value.rounded())
        guard candles.indices.contains(index) else { return "" }
        let candle = candles[index]
        return candle.interval == .oneDay
            ? candle.openTime.formatted(.dateTime.month(.abbreviated).day())
            : candle.openTime.formatted(.dateTime.hour().minute())
    }
}

/// VoiceOver summary and Audio Graph data for the chart.
struct CandleChartDescriptor: AXChartDescriptorRepresentable {
    let series: CandleSeries

    func makeChartDescriptor() -> AXChartDescriptor {
        let candles = Array(series.candles.suffix(200))
        let closes = candles.map { NSDecimalNumber(decimal: $0.close.value).doubleValue }
        let xAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Time"),
            range: 0...Double(max(candles.count - 1, 1)),
            gridlinePositions: []
        ) { index in
            let position = Int(index)
            guard candles.indices.contains(position) else { return "" }
            return candles[position].openTime.formatted(date: .abbreviated, time: .shortened)
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Price in US dollars"),
            range: (closes.min() ?? 0)...(closes.max() ?? 1),
            gridlinePositions: []
        ) { value in
            Formatters.usd(Decimal(value))
        }
        let points = closes.enumerated().map { AXDataPoint(x: Double($0), y: $1) }
        return AXChartDescriptor(
            title: String(localized: "Bitcoin price chart"),
            summary: Self.summary(candles),
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: String(localized: "Close"), isContinuous: true, dataPoints: points)]
        )
    }

    static func summary(_ candles: [Candle]) -> String {
        guard let first = candles.first, let last = candles.last else { return String(localized: "No price data") }
        let change = (last.close.value - first.open.value) / first.open.value * 100
        let direction = PriceDirection(change)
        let high = candles.map(\.high).max() ?? last.high
        let low = candles.map(\.low).min() ?? last.low
        return String(localized: """
            \(candles.count) candles. Last close \(Formatters.usd(last.close)), \(direction.spokenWord) \
            \(Formatters.percent(abs(change))) over the period. High \(Formatters.usd(high)), low \(Formatters.usd(low)).
            """)
    }
}
