import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/outbox.dart';
import '../state/outbox_drainer.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

/// The pack-and-price order flow, for a catalogue sold in packs at a negotiated rate.
///
/// Deliberately a SEPARATE screen from [CreateOrderFlow] rather than a mode inside it.
/// The two capture different things and the overlap is smaller than it looks:
///
///   * Hero picks a part and a quantity. One number, no packs, no price — a rep there
///     never quotes a rate, the office bills it.
///   * Here a rep orders in several pack sizes AT ONCE (2 cases and 3 boxes of the same
///     product is one line), and then prices every line by choosing a margin — for the
///     whole order, or per line where the dealer has negotiated one.
///
/// Folding both into one widget would mean every quantity control, every total and every
/// footer growing an `if (pricing)` — and Hero's flow, which is the one that runs all day
/// for most users, carrying the risk of changes made for this one. They share the models,
/// the providers and the outbox; nothing else.
class CadilaOrderFlow extends ConsumerStatefulWidget {
  const CadilaOrderFlow({super.key, this.presetDealer});

  /// Set during a dealer check-in, which skips the dealer step.
  final Dealer? presetDealer;

  @override
  ConsumerState<CadilaOrderFlow> createState() => _CadilaOrderFlowState();
}

/// Margins offered as one tap. The custom field covers everything else.
const List<double> _marginPresets = [6, 8, 10, 12];

class _CadilaOrderFlowState extends ConsumerState<CadilaOrderFlow> {
  // 0 = pick dealer, 1 = add products, 2 = cart and pricing, 3 = submitted.
  late int _step = widget.presetDealer == null ? 0 : 1;
  late Dealer? _dealer = widget.presetDealer;

  /// skuCode -> the packs ordered of it. A line exists while any pack has a quantity.
  final Map<String, _PackLine> _cart = {};

  String _dealerQ = '';
  String _productQ = '';

  /// The margin every line uses unless it has been given one of its own.
  double _defaultMargin = 10;
  bool _customMarginActive = false;

  bool _submitting = false;
  bool _delivered = false;

  // ── cart mutation ────────────────────────────────────────────────────────────

  void _bump(Sku sku, OrderUnit unit, int delta) {
    setState(() {
      final line = _cart[sku.skuCode] ?? const _PackLine();
      final next = line.bumped(unit.code, delta);
      if (next.isEmpty) {
        _cart.remove(sku.skuCode);
      } else {
        _cart[sku.skuCode] = next;
      }
    });
  }

  void _setLineMargin(String skuCode, double? margin) {
    setState(() {
      final line = _cart[skuCode];
      if (line != null) _cart[skuCode] = line.withMargin(margin);
    });
  }

  void _remove(String skuCode) => setState(() => _cart.remove(skuCode));

  /// Applying a margin to the whole order clears the per-line overrides — otherwise
  /// "set everything to 8%" would silently leave edited lines behind at their old rate,
  /// which is the opposite of what the control says it does.
  void _setOrderMargin(double margin, {bool custom = false}) {
    setState(() {
      _defaultMargin = margin;
      _customMarginActive = custom;
      for (final e in _cart.entries.toList()) {
        _cart[e.key] = e.value.withMargin(null);
      }
    });
  }

  // ── derived ──────────────────────────────────────────────────────────────────

  List<Sku> get _skus => ref.read(skusProvider).value ?? const <Sku>[];

  /// Every cart line, priced. Built from the catalog each time rather than stored, so a
  /// catalog refresh can never leave the cart quoting a rate the product no longer has.
  List<_PricedLine> _lines(List<Sku> skus) {
    final byCode = {for (final s in skus) s.skuCode: s};
    final out = <_PricedLine>[];
    for (final e in _cart.entries) {
      final sku = byCode[e.key];
      if (sku == null) continue; // dropped out of the catalog since it was added
      out.add(_PricedLine.of(sku, e.value, _defaultMargin));
    }
    out.sort((a, b) => a.sku.name.compareTo(b.sku.name));
    return out;
  }

  // ── submit ───────────────────────────────────────────────────────────────────

  Future<void> _showLocationBlocked(LocationException e) async {
    final canOpenSettings = e.reason == LocationFailure.deniedForever ||
        e.reason == LocationFailure.serviceDisabled;
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Location required'),
        content: Text(e.message),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          if (canOpenSettings)
            TextButton(
              onPressed: () {
                locationService.openSettingsFor(e.reason);
                Navigator.of(ctx).pop(false);
              },
              child: const Text('Open settings'),
            ),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Try again')),
        ],
      ),
    );
    if (retry == true && mounted) await _submit();
  }

  Future<void> _submit() async {
    final lines = _lines(_skus);
    if (_dealer == null || lines.isEmpty) return;
    setState(() => _submitting = true);

    final Fix fix;
    try {
      fix = await locationService.current();
    } on LocationException catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        await _showLocationBlocked(e);
      }
      return;
    }

    // Queue first, send second — the same contract as every other write in the app. A
    // rep prices an order standing in the shop, which is where the link is worst, and
    // the negotiation that produced these rates is not something to ask them to redo.
    try {
      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.orderCreate,
        userId: ref.read(authProvider).user?.userId,
        payload: {
          'dealer_id': _dealer!.dealerId,
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'location_accuracy_m': fix.accuracyM,
          'location_source': fix.source.name,
          'location_age_s': fix.age.inSeconds,
          'location_is_mocked': fix.isMocked,
          'captured_at': DateTime.now().toIso8601String(),
          // The order goes up in the PRICED unit — strips, not boxes — because that is
          // what stock and price are held in. The pack breakdown the rep actually
          // entered travels alongside it so the office can read the order back the way
          // it was placed; the server ignores what it does not yet understand.
          'items': [
            for (final l in lines)
              {
                'sku_code': l.sku.skuCode,
                'quantity_requested': l.pricedQty,
                'packs': l.packs.map((p) => {
                      'uom': p.unit.code,
                      'quantity': p.qty,
                      'qty_in_price_uom': p.unit.qtyInPriceUom,
                    }).toList(),
                // The one priced field the server stores. The margin and the cost
                // it was derived from are working, not record: what the dealer was
                // quoted is the rate, and that is what the order is held to.
                'net_rate': l.rate,
                'price_uom': l.sku.priceUom,
              },
          ],
        },
      );

      final result = await ref.read(outboxDrainerProvider).drain();

      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      ref.invalidate(pendingCountProvider);
      if (mounted) {
        setState(() {
          _submitting = false;
          _delivered = result.sent > 0;
          _step = 3;
        });
      }
    } catch (e) {
      // Reached only if the queue write itself failed — a full or unreadable disk.
      // Unlike a network failure this genuinely means nothing was recorded.
      if (mounted) {
        setState(() => _submitting = false);
        showSnack(context, 'Could not save the order on this device: $e',
            isError: true);
      }
    }
  }

  // ── chrome ───────────────────────────────────────────────────────────────────

  void _back() {
    final floor = widget.presetDealer == null ? 1 : 2;
    if (_step >= floor && _step <= 2) {
      setState(() => _step -= 1);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      0 => 'Select dealer',
      1 => 'Add products',
      2 => 'Cart & price',
      _ => 'Order submitted',
    };

    return PopScope(
      canPop: _step == 0 || _step == 3,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppTheme.canvas,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: _step == 3
              ? null
              : IconButton(icon: const Icon(Icons.arrow_back), onPressed: _back),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              if (_step > 0 && _step < 3 && _dealer != null)
                Text(
                  _dealer!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: Color(0xFF4A4D48)),
                ),
            ],
          ),
        ),
        body: switch (_step) {
          0 => _dealerStep(),
          1 => _catalogStep(),
          2 => _cartStep(),
          _ => _doneStep(),
        },
      ),
    );
  }

  // ── step 0: dealer ───────────────────────────────────────────────────────────

  Widget _dealerStep() {
    return AsyncValueView<List<Dealer>>(
      value: ref.watch(dealersProvider),
      onRetry: () => ref.invalidate(dealersProvider),
      builder: (dealers) {
        final q = _dealerQ.trim().toLowerCase();
        final list = q.isEmpty
            ? dealers
            : dealers
                .where((d) =>
                    d.name.toLowerCase().contains(q) ||
                    (d.town?.toLowerCase().contains(q) ?? false) ||
                    d.displayCode.toLowerCase().contains(q))
                .toList();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _dealerQ = v),
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search dealer by name or area',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: Text('No dealer found',
                            style: TextStyle(color: AppTheme.muted)),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final d = list[i];
                        return Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            title: Text(d.name,
                                style: const TextStyle(
                                    fontSize: 14.5, fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              [d.displayCode, if (d.town != null) d.town!]
                                  .where((s) => s.isNotEmpty)
                                  .join(' · '),
                            ),
                            onTap: () => setState(() {
                              _dealer = d;
                              _step = 1;
                            }),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  // ── step 1: catalogue ────────────────────────────────────────────────────────

  Widget _catalogStep() {
    return AsyncValueView<List<Sku>>(
      value: ref.watch(skusProvider),
      onRetry: () => ref.invalidate(skusProvider),
      builder: (all) {
        final q = _productQ.trim().toLowerCase();
        final list = [
          for (final s in all)
            if (s.isActive &&
                (q.isEmpty ||
                    s.name.toLowerCase().contains(q) ||
                    s.skuCode.toLowerCase().contains(q)))
              s,
        ];
        final lines = _lines(all);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _productQ = v),
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search product or code',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${list.length} products',
                    style: const TextStyle(fontSize: 13, color: AppTheme.muted)),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(40),
                        child: Text(
                          q.isEmpty
                              ? 'No products in the catalogue'
                              : 'No product matches "$_productQ"',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.muted),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final s = list[i];
                        return _ProductPackCard(
                          sku: s,
                          line: _cart[s.skuCode],
                          onBump: (unit, delta) => _bump(s, unit, delta),
                        );
                      },
                    ),
            ),
            _catalogFooter(lines.length),
          ],
        );
      },
    );
  }

  Widget _catalogFooter(int lineCount) {
    return _Footer(
      children: [
        // How many products have been picked, and nothing else.
        //
        // The running total in the selling unit used to sit here too, and it was
        // the wrong number for this screen: a rep adding products is counting
        // products, and a five-figure strip count next to them invited being read
        // as a price. Each card still states its own converted quantity, and the
        // cart states the money.
        Align(
          alignment: Alignment.centerLeft,
          child: Text('$lineCount product${lineCount == 1 ? '' : 's'}',
              style: const TextStyle(fontSize: 13.5, color: AppTheme.muted)),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: lineCount == 0 ? null : () => setState(() => _step = 2),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          child: const Text('Go to cart · price it'),
        ),
      ],
    );
  }

  // ── step 2: cart and pricing ─────────────────────────────────────────────────

  Widget _cartStep() {
    final skus = ref.watch(skusProvider).value ?? const <Sku>[];
    final lines = _lines(skus);

    final amount = lines.fold<double>(0, (a, l) => a + (l.amount ?? 0));
    final mrpValue = lines.fold<double>(0, (a, l) => a + (l.mrpValue ?? 0));
    final effDisc = mrpValue > 0 ? (1 - amount / mrpValue) * 100 : 0.0;
    final unpriced = lines.where((l) => !l.sku.isPriced).length;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            children: [
              _MarginBox(
                value: _defaultMargin,
                custom: _customMarginActive,
                onPick: _setOrderMargin,
              ),
              if (unpliedWarning(unpriced) != null) ...[
                const SizedBox(height: 10),
                _Banner(unpliedWarning(unpriced)!),
              ],
              const SizedBox(height: 10),
              for (final l in lines) ...[
                _CartLineCard(
                  line: l,
                  onMargin: (m) => _setLineMargin(l.sku.skuCode, m),
                  onRemove: () => _remove(l.sku.skuCode),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
        _cartFooter(lines.length, amount, mrpValue, effDisc),
      ],
    );
  }

  /// Says how many lines cannot be valued, or nothing when they all can.
  String? unpliedWarning(int unpriced) => unpriced == 0
      ? null
      : '$unpriced line${unpriced == 1 ? '' : 's'} '
          '${unpriced == 1 ? 'has' : 'have'} no rate on file and cannot be priced '
          'here. The order still goes through; the office will price '
          '${unpriced == 1 ? 'it' : 'them'}.';

  Widget _cartFooter(
      int lineCount, double amount, double mrpValue, double effDisc) {
    return _Footer(
      children: [
        // The line/unit count and the MRP value used to sit above this. Both were
        // restatements: the lines are on the screen already, and MRP value is a
        // figure nobody pays — what the dealer owes is the number below, and the
        // discount beside it already says how it compares to MRP.
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: RichText(
                text: TextSpan(
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600, color: AppTheme.ink),
                  children: [
                    const TextSpan(text: 'Total'),
                    if (mrpValue > 0)
                      TextSpan(
                        text: '  (${effDisc.toStringAsFixed(1)}% off MRP)',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.green),
                      ),
                  ],
                ),
              ),
            ),
            Text(Fmt.rupees(amount),
                style: AppTheme.mono(
                    size: 22, weight: FontWeight.w700, color: AppTheme.ink)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _submitting ? null : () => setState(() => _step = 1),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50)),
                child: const Text('Add more'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: FilledButton(
                onPressed: (_submitting || lineCount == 0) ? null : _submit,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Submit order'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── step 3: done ─────────────────────────────────────────────────────────────

  Widget _doneStep() {
    final skus = ref.read(skusProvider).value ?? const <Sku>[];
    final lines = _lines(skus);
    final amount = lines.fold<double>(0, (a, l) => a + (l.amount ?? 0));

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppTheme.green.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded,
                    color: AppTheme.green, size: 32),
              ),
              const SizedBox(height: 18),
              const Text(
                'Order submitted',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                // Two independent facts, and the rep needs both: whether it has
                // LEFT THE PHONE, and whether it needs a manager. Conflating them
                // is how a queued order gets treated as a delivered one.
                [
                  'Saved at the rates you set.',
                  if (_delivered)
                    'Sent to the office.'
                  else
                    'Waiting for a connection — it will go on its own, you can '
                        'close the app.',
                ].join(' '),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 13.5, height: 1.4, color: AppTheme.muted),
              ),
              const SizedBox(height: 20),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Order value',
                          style: TextStyle(fontSize: 13.5, color: AppTheme.muted)),
                      Text(Fmt.rupees(amount),
                          style: AppTheme.mono(
                              size: 18,
                              weight: FontWeight.w700,
                              color: AppTheme.ink)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(50)),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cart model
// ---------------------------------------------------------------------------

/// What has been ordered of one product, as a quantity per pack size.
///
/// A map rather than a single (unit, qty) pair because the whole point of this flow is
/// that a rep orders two cases AND three boxes of the same product in one line — which
/// is how the order is actually placed at the counter, and how the paper copy reads.
class _PackLine {
  const _PackLine({this.byUnit = const {}, this.margin});

  /// Order-unit code -> how many of that pack. Only positive entries are kept.
  final Map<String, int> byUnit;

  /// This line's own margin, or null to follow the order's default. Kept as an
  /// override rather than a copied number so that changing the order margin moves
  /// every line that has not been deliberately set.
  final double? margin;

  bool get isEmpty => byUnit.values.every((q) => q <= 0);

  _PackLine bumped(String unitCode, int delta) {
    final next = Map<String, int>.from(byUnit);
    final q = (next[unitCode] ?? 0) + delta;
    if (q <= 0) {
      next.remove(unitCode);
    } else {
      next[unitCode] = q;
    }
    return _PackLine(byUnit: next, margin: margin);
  }

  _PackLine withMargin(double? m) => _PackLine(byUnit: byUnit, margin: m);
}

/// One pack size and how many of it were ordered.
typedef _Pack = ({OrderUnit unit, int qty});

/// A cart line with its arithmetic done: packs converted to priced units, and the
/// priced quantity valued at the line's margin.
///
/// All of it derived, never stored. The rate is a function of the catalogue's cost and
/// the rep's margin, so caching it would let the two drift apart — the exact bug that
/// makes an order total disagree with its own line items.
class _PricedLine {
  const _PricedLine({
    required this.sku,
    required this.packs,
    required this.pricedQty,
    required this.margin,
    required this.rate,
    required this.amount,
    required this.mrpValue,
    required this.discountPct,
  });

  final Sku sku;
  final List<_Pack> packs;

  /// Quantity in the product's priced unit — strips, bottles — which is the unit the
  /// order is submitted in and the unit stock is held in.
  final int pricedQty;

  final double margin;

  /// What the dealer pays per priced unit. Null when the product has no cost on file.
  final double? rate;
  final double? amount;
  final double? mrpValue;

  /// How far the rate sits below MRP, which is the number a dealer actually argues
  /// about. Null when there is no MRP to measure against.
  final double? discountPct;

  static _PricedLine of(Sku sku, _PackLine line, double defaultMargin) {
    final packs = <_Pack>[];
    for (final u in sku.orderUnits) {
      final q = line.byUnit[u.code] ?? 0;
      if (q > 0) packs.add((unit: u, qty: q));
    }
    // A product with no ladder is ordered in its one implicit unit; the quantity then
    // IS the priced quantity. Nothing in this flow depends on a ladder existing.
    final priced = sku.orderUnits.isEmpty
        ? (line.byUnit[_implicitUnit] ?? 0)
        : packs
            .fold<double>(0, (a, p) => a + p.qty * p.unit.qtyInPriceUom)
            .round();

    final margin = line.margin ?? defaultMargin;
    final cost = sku.rate;
    final rate = cost == null ? null : cost * (1 + margin / 100);
    final mrp = sku.mrp;

    return _PricedLine(
      sku: sku,
      packs: packs,
      pricedQty: priced,
      margin: margin,
      rate: rate,
      amount: rate == null ? null : rate * priced,
      mrpValue: mrp == null ? null : mrp * priced,
      discountPct:
          (rate == null || mrp == null || mrp <= 0) ? null : (1 - rate / mrp) * 100,
    );
  }
}

/// The pseudo-unit a ladder-less product is counted in, so the cart map has a key for it.
const String _implicitUnit = '_unit';

/// The priced unit as it should read in a sentence.
///
/// The ladder stores uom codes upper case ('STRIP', 'BOTTLE') because they are
/// identifiers; printed as-is they shout, and pluralise into 'STRIPs'.
String _unitWord(String? priceUom, {String fallback = 'unit'}) {
  final u = (priceUom ?? '').trim();
  return u.isEmpty ? fallback : u.toLowerCase();
}

// ---------------------------------------------------------------------------
// Catalogue card
// ---------------------------------------------------------------------------

/// One product, with a stepper for every pack it can be ordered in.
///
/// Every `is_order_unit` rung gets its own stepper, side by side, because they are added
/// together rather than chosen between — this is the control the whole flow exists for.
class _ProductPackCard extends StatelessWidget {
  const _ProductPackCard({
    required this.sku,
    required this.line,
    required this.onBump,
  });

  final Sku sku;
  final _PackLine? line;
  final void Function(OrderUnit unit, int delta) onBump;

  /// What one of a pack actually contains, in the unit the product is sold in:
  /// "1 BOX = 20 strips", "1 CASE = 800 strips".
  ///
  /// The supplier's own pack wording ("20X10T") is not shown. It is a packing code
  /// — twenty strips of ten tablets — which a rep has to decode before it means
  /// anything, and decoding it is exactly what the ladder already did.
  ///
  /// Where a pack holds exactly ONE priced unit the label is the more useful of
  /// the two, because it carries the size: a box of syrup is one bottle, and "1
  /// BOX = 1 bottle" says less than "1 BOX = 200 ML".
  String _contentOf(OrderUnit u) {
    final label = (u.label ?? '').trim();
    if (u.qtyInPriceUom == 1 && label.isNotEmpty) return '1 ${u.code} = $label';

    final unit = _unitWord(sku.priceUom);
    final n = u.qtyInPriceUom;
    final qty = n == n.roundToDouble() ? Fmt.number(n.round()) : n.toString();
    // Naive pluralisation, which is all these units need: strip, bottle, tab, kit.
    final plural = (n == 1 || unit.endsWith('s')) ? unit : '${unit}s';
    return '1 ${u.code} = $qty $plural';
  }

  @override
  Widget build(BuildContext context) {
    final units = sku.orderUnits.isEmpty
        ? [const OrderUnit(code: _implicitUnit, qtyInPriceUom: 1)]
        : sku.orderUnits;
    final priced = _PricedLine.of(sku, line ?? const _PackLine(), 0).pricedQty;
    final selected = priced > 0;

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
            color: selected ? AppTheme.green.withValues(alpha: 0.55) : AppTheme.ruleSoft),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The product string is deliberately not shown. Here it is an internal
            // code a rep neither reads off a shelf nor quotes to a dealer — the
            // name and the pack are what identify the product at the counter. It
            // still matches in search, it just does not take up a line.
            Text(sku.name,
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.2)),
            const SizedBox(height: 7),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final u in sku.orderUnits) _Tag(_contentOf(u)),
                if (sku.stockQty != null && sku.stockQty! <= 0)
                  const _Tag('Out of stock', warn: true),
              ],
            ),
            if (sku.mrp != null) ...[
              const SizedBox(height: 7),
              Text.rich(
                TextSpan(
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.muted),
                  children: [
                    const TextSpan(text: 'MRP '),
                    TextSpan(
                      text: Fmt.money(sku.mrp),
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.ink),
                    ),
                    if (sku.priceUom != null)
                      TextSpan(text: ' / ${_unitWord(sku.priceUom)}'),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 9),
            const Divider(height: 1, color: AppTheme.ruleSoft),
            const SizedBox(height: 9),
            Row(
              children: [
                for (var i = 0; i < units.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _Stepper(
                      label: units[i].code == _implicitUnit
                          ? _unitWord(sku.priceUom, fallback: 'Qty').toUpperCase()
                          : units[i].code,
                      value: line?.byUnit[units[i].code] ?? 0,
                      onBump: (d) => onBump(units[i], d),
                    ),
                  ),
                ],
              ],
            ),
            if (selected) ...[
              const SizedBox(height: 8),
              Text(
                'In order · ${Fmt.number(priced)} ${_unitWord(sku.priceUom, fallback: 'units')}',
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.green),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cart line
// ---------------------------------------------------------------------------

class _CartLineCard extends StatelessWidget {
  const _CartLineCard({
    required this.line,
    required this.onMargin,
    required this.onRemove,
  });

  final _PricedLine line;
  final ValueChanged<double?> onMargin;
  final VoidCallback onRemove;

  /// "2 CASE + 3 BOX = 3,990 strips" — the line read back exactly as it was entered,
  /// with the conversion shown rather than assumed.
  String get _breakdown {
    final parts = [
      for (final p in line.packs) '${p.qty} ${p.unit.code}',
    ];
    final left = parts.isEmpty ? '${line.pricedQty}' : parts.join(' + ');
    return '$left = ${Fmt.number(line.pricedQty)} ${_unitWord(line.sku.priceUom, fallback: 'units')}';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(line.sku.name,
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.2)),
                      const SizedBox(height: 3),
                      Text(_breakdown,
                          style: const TextStyle(
                              fontSize: 11.5, color: AppTheme.ink2)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline,
                      color: AppTheme.red, size: 20),
                  onPressed: onRemove,
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1, color: AppTheme.ruleSoft),
            const SizedBox(height: 8),
            if (!line.sku.isPriced)
              const Text(
                'No rate on file — the office will price this line.',
                style: TextStyle(fontSize: 11.5, color: AppTheme.amber),
              )
            else ...[
              _row('MRP',
                  '${Fmt.money(line.sku.mrp)} / ${_unitWord(line.sku.priceUom)}'),
              _marginRow(),
              _row('Dealer discount',
                  '${line.discountPct!.toStringAsFixed(1)}% off MRP',
                  valueColor: AppTheme.green),
              _row('Net rate',
                  '${Fmt.money(line.rate)} / ${_unitWord(line.sku.priceUom)}'),
              const SizedBox(height: 6),
              const Divider(height: 1, color: AppTheme.ruleSoft),
              const SizedBox(height: 6),
              _row('Total', Fmt.money(line.amount), big: true),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v, {Color? valueColor, bool big = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k,
                style: TextStyle(
                    fontSize: big ? 13 : 11.5,
                    fontWeight: big ? FontWeight.w600 : FontWeight.w400,
                    color: big ? AppTheme.ink : AppTheme.muted)),
            Text(v,
                style: TextStyle(
                    fontSize: big ? 14 : 11.5,
                    fontWeight: big ? FontWeight.w700 : FontWeight.w600,
                    color: valueColor ?? AppTheme.ink)),
          ],
        ),
      );

  Widget _marginRow() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Our margin',
                style: TextStyle(fontSize: 11.5, color: AppTheme.muted)),
            _MarginField(value: line.margin, onChanged: onMargin),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Small building blocks
// ---------------------------------------------------------------------------

/// One line's margin, as an editable percentage.
///
/// Stateful, and owning its controller, for a specific reason. It used to be a
/// TextFormField whose `key` contained the current margin — the only way to make
/// `initialValue` pick up a change made by the order-wide control. But the margin
/// changes on every keystroke, so the key changed on every keystroke, so Flutter
/// tore the field down and built a new one each time. Focus went with it, and the
/// caret jumped back to whatever had it before — the order-wide box.
///
/// A controller decouples the two: the text is only written from outside when the
/// value arrives from somewhere other than this field, which is exactly the
/// "apply to all lines" case and never the typing case.
class _MarginField extends StatefulWidget {
  const _MarginField({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<_MarginField> createState() => _MarginFieldState();
}

class _MarginFieldState extends State<_MarginField> {
  late final TextEditingController _c =
      TextEditingController(text: _fmt(widget.value));

  /// The last value this field itself reported. While the rep types, the incoming
  /// value equals this, which is how an external change is told apart from an echo
  /// of their own keystroke.
  late double? _mine = widget.value;

  @override
  void didUpdateWidget(covariant _MarginField old) {
    super.didUpdateWidget(old);
    if (widget.value == _mine) return; // our own change coming back round
    _mine = widget.value;
    final text = _fmt(widget.value);
    _c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 82,
        height: 32,
        child: TextField(
          controller: _c,
          textAlign: TextAlign.right,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          decoration: const InputDecoration(
            isDense: true,
            suffixText: '%',
            contentPadding: EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          ),
          onChanged: (v) {
            final parsed = double.tryParse(v.trim());
            if (parsed == null) return; // mid-edit ('', '.', '-') — leave it alone
            _mine = parsed;
            widget.onChanged(parsed);
          },
        ),
      );
}

/// The order-wide margin control. Presets as chips because a rep works one-handed and
/// the common cases are a tap; the field is there for everything else.
class _MarginBox extends StatelessWidget {
  const _MarginBox({
    required this.value,
    required this.custom,
    required this.onPick,
  });

  final double value;
  final bool custom;
  final void Function(double margin, {bool custom}) onPick;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('MARGIN FOR ALL LINES', style: AppTheme.eyebrow()),
              ],
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                for (final m in _marginPresets) ...[
                  Expanded(
                    child: _MarginChip(
                      label: '${m.toStringAsFixed(0)}%',
                      selected: !custom && value == m,
                      onTap: () => onPick(m),
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: TextFormField(
                      textAlign: TextAlign.center,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w700),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: 'Set',
                        suffixText: '%',
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      ),
                      onChanged: (v) {
                        final parsed = double.tryParse(v.trim());
                        if (parsed != null) onPick(parsed, custom: true);
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MarginChip extends StatelessWidget {
  const _MarginChip(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AppTheme.ink : Colors.white,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: selected ? AppTheme.ink : AppTheme.ruleSoft),
            ),
            child: Text(label,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppTheme.ink2)),
          ),
        ),
      );
}

/// A −/+ stepper for one pack size.
class _Stepper extends StatelessWidget {
  const _Stepper(
      {required this.label, required this.value, required this.onBump});
  final String label;
  final int value;
  final ValueChanged<int> onBump;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Explicit size rather than the shared default: AppTheme.eyebrow() is used
        // across the app, including Hero's screens, so it must not shrink here.
        Text(label, style: AppTheme.eyebrow(size: 9.5)),
        const SizedBox(height: 5),
        Container(
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.ruleSoft),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _btn(Icons.remove, value == 0 ? null : () => onBump(-1)),
              Text('$value',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              _btn(Icons.add, () => onBump(1)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _btn(IconData icon, VoidCallback? onTap) => SizedBox(
        width: 32,
        height: 34,
        child: IconButton(
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon,
              size: 15, color: onTap == null ? AppTheme.ruleSoft : AppTheme.ink2),
          onPressed: onTap,
        ),
      );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.warn = false});
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: warn
              ? AppTheme.amber.withValues(alpha: 0.12)
              : const Color(0xFFF0EEE8),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: warn ? AppTheme.amber : AppTheme.ink2)),
      );
}

class _Banner extends StatelessWidget {
  const _Banner(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(text,
            style: const TextStyle(
                fontSize: 11,
                height: 1.35,
                fontWeight: FontWeight.w600,
                color: AppTheme.amber)),
      );
}

/// The pinned bottom bar both steps share.
class _Footer extends StatelessWidget {
  const _Footer({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: AppTheme.canvas,
          border: Border(top: BorderSide(color: AppTheme.ruleSoft)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      );
}
