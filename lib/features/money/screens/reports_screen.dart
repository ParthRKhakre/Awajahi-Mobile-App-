import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../print/print_kit.dart';
import '../../print/report_pdf.dart';
import '../models/report.dart';
import '../models/report_insights.dart';
import '../money_controller.dart';
import '../widgets/report_insights_view.dart';

/// F6-04 — the catalogue.
///
/// Read from `GET /reports` rather than hardcoded, so a report registered on
/// the server appears here without an app release.
class ReportsListScreen extends ConsumerWidget {
  const ReportsListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    // Before the provider is watched, so the request is never made.
    //
    // `GET /reports` is filtered server-side, so a role without the resource
    // would otherwise get an empty catalogue and read it as "this company has
    // no reports" — a different and wrong claim.
    if (!ref.watch(accessProvider).canRead(Res.reports)) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
          title: const Text('Reports'),
        ),
        body: const DeniedState(what: 'reports'),
      );
    }

    final reports = ref.watch(reportsListProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Reports'),
      ),
      body: reports.when(
        loading: () => ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: const [
            SkeletonBox(width: double.infinity, height: 64, radius: 12),
            SizedBox(height: Space.s3),
            SkeletonBox(width: double.infinity, height: 64, radius: 12),
            SizedBox(height: Space.s3),
            SkeletonBox(width: double.infinity, height: 64, radius: 12),
          ],
        ),
        error: (_, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.s6),
            child: ErrorState(
              message: "Couldn't load reports",
              onRetry: () => ref.invalidate(reportsListProvider),
            ),
          ),
        ),
        data: (rows) {
          if (rows.isEmpty) {
            return Center(
              child: Text(
                'No reports available.',
                style: t.body.copyWith(color: c.textMuted),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s8,
            ),
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
            itemBuilder: (context, i) {
              final r = rows[i];
              return InkWell(
                onTap: () => context.push(
                  '/money/reports/${Uri.encodeComponent(r.key)}',
                ),
                borderRadius: Radii.cardBorder,
                child: Container(
                  padding: const EdgeInsets.all(Space.s4),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: Radii.cardBorder,
                    border: Border.all(color: c.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: c.tint(c.primary),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.bar_chart,
                          size: 18,
                          color: c.primary,
                        ),
                      ),
                      const SizedBox(width: Space.s3),
                      Expanded(
                        child: Text(
                          r.label,
                          style: t.body.copyWith(color: c.text),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: c.textDim),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// F6-05, F6-06 — one renderer for every report.
///
/// The screen knows nothing about any particular report. It reads the columns
/// the server declares, formats each cell by its declared type, and lays the
/// rows out as cards rather than a table: a five-column table on a 360dp
/// phone is a horizontal scroll nobody reads.
class ReportScreen extends ConsumerStatefulWidget {
  const ReportScreen({super.key, required this.reportKey});

  final String reportKey;

  @override
  ConsumerState<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends ConsumerState<ReportScreen> {
  String? _view;

  /// Null is the report's own default period.
  String? _period;
  int _page = 1;
  bool _exporting = false;

  /// F-152. Excel and CSV are built by the server (all rows, in the
  /// background for a big report); the PDF is drawn here from the rows.
  Future<void> _chooseExport(ReportResult r) async {
    final format = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (f, label, icon, sub) in const [
              ('xlsx', 'Excel', Icons.table_chart_outlined, 'Every row'),
              ('csv', 'CSV', Icons.description_outlined, 'Every row'),
              ('pdf', 'PDF', Icons.picture_as_pdf_outlined, 'Up to 2,000 rows'),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                subtitle: Text(sub),
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (format == null || !mounted) return;
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(moneyRepositoryProvider);
    try {
      if (format == 'pdf') {
        final all = await repo.allRows(r.key, view: _view, period: _period);
        final bytes = await buildReportPdf(
          report: all.first,
          rows: all.rows,
          companyName: ref.read(sessionProvider)?.activeMembership?.companyName,
        );
        await PrintKit.share(bytes, reportFileName(r.key, 'pdf'));
      } else {
        final bytes = await repo.exportReport(
          r.key,
          format: format,
          view: _view,
          period: _period,
        );
        await PrintKit.share(
          Uint8List.fromList(bytes),
          reportFileName(r.key, format),
          mimeType: format == 'csv'
              ? 'text/csv'
              : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        );
      }
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was downloaded.' : e.message,
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make the file. Try again.")),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  ({String key, String? view, String? period, int page}) get _arg =>
      (key: widget.reportKey, view: _view, period: _period, page: _page);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    if (!ref.watch(accessProvider).canRead(Res.reports)) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
          title: const Text('Report'),
        ),
        body: const DeniedState(what: 'reports'),
      );
    }

    final async = ref.watch(reportProvider(_arg));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(async.valueOrNull?.label ?? 'Report'),
        actions: [
          if (ref.watch(accessProvider).can(Res.reports, Act.export) &&
              async.hasValue)
            _exporting
                ? const Padding(
                    padding: EdgeInsets.all(Space.s4),
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Download',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () => _chooseExport(async.requireValue),
                  ),
        ],
      ),
      body: async.when(
        loading: () => ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: const [
            SkeletonBox(width: double.infinity, height: 96, radius: 12),
            SizedBox(height: Space.s3),
            SkeletonBox(width: double.infinity, height: 96, radius: 12),
          ],
        ),
        error: (_, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.s6),
            child: ErrorState(
              message: "Couldn't run this report",
              onRetry: () => ref.invalidate(reportProvider(_arg)),
            ),
          ),
        ),
        data: (r) => _body(r),
      ),
    );
  }

  Widget _body(ReportResult r) {
    final c = context.colors;
    final t = context.text;
    final columns = r.visibleColumns;

    if (r.isEmpty) {
      return Column(
        children: [
          if (r.views.length > 1) _views(r),
          if (r.period != null) _periods(r),
          Expanded(
            child: EmptyState(
              icon: Icons.bar_chart,
              title: 'Nothing in this report',
              body: 'There is no data for this period yet.',
            ),
          ),
        ],
      );
    }

    final insights = reportInsights(r);
    final lead = insights.isEmpty ? 0 : 1;

    return Column(
      children: [
        if (r.views.length > 1) _views(r),
        if (r.period != null) _periods(r),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s8,
            ),
            itemCount: lead + r.rows.length + (r.totals != null ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
            itemBuilder: (context, i) {
              if (i < lead) return ReportInsightsView(insights: insights);
              final at = i - lead;
              if (at >= r.rows.length) return _totals(r, columns);
              return _card(r.rows[at], columns);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s3,
          ),
          child: Row(
            children: [
              Text(
                '${r.rows.length} of ${r.totalRows}',
                style: t.caption.copyWith(color: c.textDim).tnum,
              ),
              const Spacer(),
              if (r.totalPages > 1) ...[
                IconButton(
                  tooltip: 'Previous page',
                  visualDensity: VisualDensity.compact,
                  onPressed: r.page > 1
                      ? () => setState(() => _page = r.page - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  'Page ${r.page} of ${r.totalPages}',
                  style: t.caption.copyWith(color: c.textDim).tnum,
                ),
                IconButton(
                  tooltip: 'Next page',
                  visualDensity: VisualDensity.compact,
                  onPressed: r.hasMore
                      ? () => setState(() => _page = r.page + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _views(ReportResult r) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        0,
      ),
      child: SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final v in r.views)
              Padding(
                padding: const EdgeInsets.only(right: Space.s2),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() {
                    _view = v;
                    _page = 1;
                  }),
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: v == r.view
                          ? c.tint(c.primary)
                          : Colors.transparent,
                      borderRadius: Radii.pillBorder,
                      border: Border.all(
                        color: v == r.view
                            ? c.primary.withValues(alpha: 0.45)
                            : c.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          // The server's view keys are machine words.
                          v.isEmpty ? v : v[0].toUpperCase() + v.substring(1),
                          style: t.label.copyWith(
                            color: v == r.view ? c.primary : c.textMuted,
                            fontWeight: v == r.view
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The web's period presets. The server echoes the one it applied, so the
  /// selected chip is always the truth, default included.
  Widget _periods(ReportResult r) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        0,
      ),
      child: SizedBox(
        height: 36,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final (id, label) in reportPeriods)
              Padding(
                padding: const EdgeInsets.only(right: Space.s2),
                child: ChoiceChip(
                  label: Text(label),
                  selected: id == r.period,
                  onSelected: (_) => setState(() {
                    _period = id;
                    _page = 1;
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// One row as a card.
  ///
  /// The first text column becomes the heading, the numeric columns are laid
  /// out as label/value pairs beneath it. That reads on a phone; a table does
  /// not.
  Widget _card(Map<String, Object?> row, List<ReportColumn> columns) {
    final c = context.colors;
    final t = context.text;

    final heading = columns.firstWhere(
      (col) => !col.isNumeric,
      orElse: () => columns.first,
    );
    final rest = columns.where((col) => col.key != heading.key).toList();

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading.format(row[heading.key]),
            style: t.bodyStrong.copyWith(color: c.text),
          ),
          const SizedBox(height: Space.s3 - 2),
          for (var i = 0; i < rest.length; i++) ...[
            if (i != 0) const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rest[i].label,
                  style: t.caption.copyWith(color: c.textMuted),
                ),
                const SizedBox(width: Space.s4),
                Expanded(
                  child: Text(
                    rest[i].format(row[rest[i].key]),
                    textAlign: TextAlign.right,
                    style: t.label.copyWith(color: c.text).tnum,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _totals(ReportResult r, List<ReportColumn> columns) {
    final c = context.colors;
    final t = context.text;
    final totals = r.totals!;
    final shown = columns.where(
      (col) => col.isNumeric && totals[col.key] != null,
    );

    if (shown.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.tint(c.primary),
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.primary.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Total', style: t.bodyStrong.copyWith(color: c.primary)),
          const SizedBox(height: Space.s3 - 2),
          for (final col in shown) ...[
            Row(
              children: [
                Text(col.label, style: t.caption.copyWith(color: c.textMuted)),
                const Spacer(),
                Text(
                  col.format(totals[col.key]),
                  style: t.label.copyWith(color: c.text).tnum,
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}
