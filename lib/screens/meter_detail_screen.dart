import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../services/stats.dart';
import '../widgets/billing_card.dart';
import 'home_screen.dart' show dateTimeFmt;
import 'meter_edit_screen.dart';
import 'review_screen.dart';

class MeterDetailScreen extends StatelessWidget {
  final int meterId;
  const MeterDetailScreen({super.key, required this.meterId});

  String _n(double? v, {int dec = 2}) =>
      v == null ? '–' : v.toStringAsFixed(dec).replaceAll('.', ',');

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final meter = app.meterById(meterId);
    if (meter == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('Nincs ilyen óra')));
    }
    final stats = MeterStats(app.confirmedFor(meterId));
    final months = stats.months();
    final all = app.readingsFor(meterId);

    return Scaffold(
      appBar: AppBar(
        title: Text(meter.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => MeterEditScreen(meter: meter)),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // --- Elszámolási időszak ---
          BillingCard(
            meter: meter,
            confirmed: app.confirmedFor(meterId),
            onEdit: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => MeterEditScreen(meter: meter)),
            ),
          ),
          const SizedBox(height: 8),

          // --- Statisztika ---
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatTile('Összes fogyasztás', '${_n(stats.total)} ${meter.unit}'),
              _StatTile('Napi átlag', '${_n(stats.avgPerDay, dec: 3)} ${meter.unit}'),
              _StatTile('Napi átlag (30 nap)', '${_n(stats.avgLast30Days, dec: 3)} ${meter.unit}'),
              _StatTile('Éves becslés', '${_n(stats.yearlyEstimate, dec: 1)} ${meter.unit}'),
              if (months.isNotEmpty)
                _StatTile(
                  'Aktuális hónap${months.last.partial ? ' (eddig)' : ''}',
                  '${_n(months.last.consumption)} ${meter.unit}',
                ),
              if (months.length >= 2)
                _StatTile(
                  'Előző hónap${months[months.length - 2].partial ? ' (részleges)' : ''}',
                  '${_n(months[months.length - 2].consumption)} ${meter.unit}',
                ),
            ],
          ),
          const SizedBox(height: 16),

          // --- Mérőállás grafikon ---
          Text('Mérőállás', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            child: stats.hasData
                ? _ReadingsChart(stats: stats)
                : const Center(child: Text('Legalább 2 jóváhagyott mérés kell a grafikonhoz')),
          ),
          const SizedBox(height: 16),

          // --- Havi fogyasztás ---
          Text('Havi fogyasztás (${meter.unit})',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            child: months.isNotEmpty
                ? _MonthlyChart(months: months.length > 12 ? months.sublist(months.length - 12) : months)
                : const Center(child: Text('Még nincs elég adat')),
          ),
          const SizedBox(height: 16),

          // --- Mérések listája ---
          Text('Mérések', style: Theme.of(context).textTheme.titleMedium),
          for (final r in all)
            ListTile(
              dense: true,
              leading: Icon(r.confirmed ? Icons.check_circle : Icons.pending_outlined,
                  color: r.confirmed ? Colors.green : null),
              title: Text(r.value != null
                  ? '${meter.format(r.value!)} ${meter.unit}'
                  : 'nincs jóváhagyva'),
              subtitle: Text(dateTimeFmt.format(r.takenAt)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ReviewScreen(readingId: r.id!))),
            ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  const _StatTile(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: (MediaQuery.of(context).size.width - 32) / 2,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
              Text(value, style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReadingsChart extends StatelessWidget {
  final MeterStats stats;
  const _ReadingsChart({required this.stats});

  @override
  Widget build(BuildContext context) {
    final first = stats.first!.takenAt;
    final spots = [
      for (final r in stats.pts)
        FlSpot(r.takenAt.difference(first).inHours / 24.0, r.value!),
    ];
    final maxX = max(1.0, spots.last.x);
    final minY = spots.map((s) => s.y).reduce(min);
    final maxY = spots.map((s) => s.y).reduce(max);
    final pad = max((maxY - minY) * 0.1, 0.5);
    final color = Theme.of(context).colorScheme.primary;

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: maxX,
        minY: minY - pad,
        maxY: maxY + pad,
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            color: color,
            barWidth: 3,
            dotData: const FlDotData(show: true),
          ),
        ],
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 56,
              getTitlesWidget: (v, meta) => Text(
                v.toStringAsFixed(1).replaceAll('.', ','),
                style: const TextStyle(fontSize: 10),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              interval: max(1.0, (maxX / 4).roundToDouble()),
              getTitlesWidget: (v, meta) => Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  DateFormat('MM.dd').format(first.add(Duration(days: v.round()))),
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
        ),
        gridData: const FlGridData(show: true),
        borderData: FlBorderData(show: false),
      ),
    );
  }
}

class _MonthlyChart extends StatelessWidget {
  final List<MonthStat> months;
  const _MonthlyChart({required this.months});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final maxY = months.map((m) => m.consumption).reduce(max);
    return BarChart(
      BarChartData(
        maxY: maxY <= 0 ? 1 : maxY * 1.15,
        barGroups: [
          for (var i = 0; i < months.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: max(0.0, months[i].consumption),
                  width: 16,
                  color: months[i].partial ? color.withOpacity(0.5) : color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
            ),
        ],
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              getTitlesWidget: (v, meta) =>
                  Text(v.toStringAsFixed(0), style: const TextStyle(fontSize: 10)),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (v, meta) {
                final i = v.toInt();
                if (i < 0 || i >= months.length) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(DateFormat('yy.MM').format(months[i].month),
                      style: const TextStyle(fontSize: 10)),
                );
              },
            ),
          ),
        ),
        gridData: const FlGridData(show: true),
        borderData: FlBorderData(show: false),
      ),
    );
  }
}
