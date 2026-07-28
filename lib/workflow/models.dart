/// Client-side models for the order → fulfilment workflow.
///
/// This lifecycle (pending → confirmed / on_hold / declined, with per-line
/// confirmed quantities and stock committed at confirm) is not yet supported by
/// the backend, so orders + committed stock are held in local state (see
/// workflow/store.dart). Dealers, products and on-hand come from the real API.
library;

enum WfStatus { pending, confirmed, onHold, declined }

extension WfStatusX on WfStatus {
  String get label => switch (this) {
        WfStatus.pending => 'Pending',
        WfStatus.confirmed => 'Confirmed',
        WfStatus.onHold => 'On hold',
        WfStatus.declined => 'Declined',
      };
  // Maps onto the app's StatusBadge colour buckets.
  String get badgeKey => switch (this) {
        WfStatus.pending => 'submitted',
        WfStatus.confirmed => 'approved',
        WfStatus.onHold => 'partially_fulfilled',
        WfStatus.declined => 'rejected',
      };
}

class WfLine {
  final String skuCode;
  final int requested;
  int? confirmed; // set by the approver; null until decided

  WfLine({required this.skuCode, required this.requested, this.confirmed});
}

class WfOrder {
  final String id;
  final int dealerId;
  WfStatus status;
  final DateTime createdAt;
  final List<WfLine> lines;
  String? reason; // reason-to-dealer on cut / hold / decline

  WfOrder({
    required this.id,
    required this.dealerId,
    required this.status,
    required this.createdAt,
    required this.lines,
    this.reason,
  });

  int get requestedUnits => lines.fold(0, (a, l) => a + l.requested);
  int get confirmedUnits => lines.fold(0, (a, l) => a + (l.confirmed ?? 0));
  int get fillPct =>
      requestedUnits == 0 ? 0 : (confirmedUnits / requestedUnits * 100).round();
}
