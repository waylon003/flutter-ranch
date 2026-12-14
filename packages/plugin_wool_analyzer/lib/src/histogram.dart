class DistributionHistogram {
  DistributionHistogram({required this.binWidthUm, required this.bins}) {
    if (bins.length != 256 || !_isPowerOfTwo(binWidthUm)) {
      throw ArgumentError('Expected 256 bins and a 2^k step in μm.');
    }
  }

  final double binWidthUm;
  final List<int> bins;

  String get stepLabel => '${_formatNumber(binWidthUm)} μm · 2^k';
}

class MergedDistributionHistogram extends DistributionHistogram {
  MergedDistributionHistogram({required super.binWidthUm, required super.bins});

  bool get estimated => true;
}

class HistogramComparison {
  const HistogramComparison({required this.sameWidth, required this.bins});
  final bool sameWidth;
  final List<int>? bins;
}

HistogramComparison compareDistributions(
  DistributionHistogram first,
  DistributionHistogram second,
) {
  if (first.binWidthUm != second.binWidthUm) {
    return const HistogramComparison(sameWidth: false, bins: null);
  }
  return HistogramComparison(
    sameWidth: true,
    bins: [
      for (var index = 0; index < 256; index++)
        second.bins[index] - first.bins[index],
    ],
  );
}

MergedDistributionHistogram? mergeDistributionHistograms(
  List<DistributionHistogram> histograms,
) {
  if (histograms.isEmpty) return null;
  final width = histograms.first.binWidthUm;
  if (histograms.any((histogram) => histogram.binWidthUm != width)) return null;
  final bins = List<int>.filled(256, 0);
  for (final histogram in histograms) {
    for (var index = 0; index < bins.length; index++) {
      bins[index] += histogram.bins[index];
    }
  }
  return MergedDistributionHistogram(binWidthUm: width, bins: bins);
}

String distributionBinLabel(int index, num binWidthUm) {
  if (index < 0 || index >= 256 || !_isPowerOfTwo(binWidthUm)) {
    throw ArgumentError('Bin index or step is outside the report contract.');
  }
  final start = index * binWidthUm;
  return '${_formatNumber(start)}–${_formatNumber(start + binWidthUm)} μm';
}

bool _isPowerOfTwo(num value) {
  if (!value.isFinite || value < 1 || value != value.roundToDouble()) {
    return false;
  }
  var integer = value.toInt();
  while (integer.isEven) {
    integer ~/= 2;
  }
  return integer == 1;
}

String _formatNumber(num value) =>
    value == value.roundToDouble() ? value.toInt().toString() : '$value';
