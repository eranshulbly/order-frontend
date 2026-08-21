import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/location.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/outbox_drainer.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';

/// Full-screen "order-taker" flow, modeled on the mobile wireframe: pick a
/// dealer, add products from the catalog with quantity steppers, review the
/// cart, and submit — creating a real order through the API so every device
/// stays in sync.
class CreateOrderFlow extends ConsumerStatefulWidget {
  const CreateOrderFlow({super.key, this.presetDealer});

  /// When set (e.g. during a dealer check-in), the dealer step is skipped and
  /// the flow opens straight on the catalog for this dealer.
  final Dealer? presetDealer;

  @override
  ConsumerState<CreateOrderFlow> createState() => _CreateOrderFlowState();
}

class _CreateOrderFlowState extends ConsumerState<CreateOrderFlow> {
  // 0 = select dealer, 1 = catalog, 2 = cart, 3 = success.
  late int _step = widget.presetDealer == null ? 0 : 1;
  late Dealer? _dealer = widget.presetDealer;
  final Map<String, int> _cart = {}; // skuCode -> quantity
  String _dealerQ = '';
  String _productQ = '';

  /// Query currently delegated to the server, set only when the local working
  /// set has no match. Empty means "local results are enough".
  String _remoteQ = '';
  Timer? _searchDebounce;
  int? _categoryId; // null = all categories
  bool _submitting = false;

  /// Whether the queued order actually reached the server before this screen
  /// appeared. Drives the wording only — either way the rep is finished.
  bool _delivered = false;

  @override
  void initState() {
    super.initState();
    // The radio starts settling now, while the rep is still picking products, so
    // submit does not spend its first ten seconds waiting for a cold fix.
    locationService.warmUp();
  }

  int get _cartLines => _cart.length;
  int get _cartUnits => _cart.values.fold(0, (a, b) => a + b);

  void _setQty(String sku, int q) {
    setState(() {
      if (q <= 0) {
        _cart.remove(sku);
      } else {
        _cart[sku] = q;
      }
    });
  }

  @override
  void dispose() {
    // Otherwise a pending debounce fires setState after the flow is closed.
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _back() {
    // With a preset dealer there is no dealer step to return to, so leaving the
    // catalog closes the flow.
    final floor = widget.presetDealer == null ? 1 : 2;
    if (_step >= floor && _step <= 2) {
      setState(() => _step -= 1);
    } else {
      Navigator.of(context).pop();
    }
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    return parts.map((p) => p[0]).take(2).join().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      0 => 'Select dealer',
      1 => 'Add products',
      2 => 'Cart',
      _ => 'Request submitted',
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
              if ((_step == 1 || _step == 2) && _dealer != null)
                Text(
                  _dealer!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w400, color: Color(0xFF4A4D48)),
                ),
            ],
          ),
        ),
        body: switch (_step) {
          0 => _dealerStep(),
          1 => _catalogStep(),
          2 => _cartStep(),
          _ => _successStep(),
        },
        bottomNavigationBar: _bottomBar(),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Step 0 — select dealer
  // --------------------------------------------------------------------------
  Widget _dealerStep() {
    final dealersAsync = ref.watch(dealersProvider);
    return AsyncValueView<List<Dealer>>(
      value: dealersAsync,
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
                  ? const _CenterHint(icon: Icons.storefront_outlined, text: 'No dealer found')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final d = list[i];
                        return _TapCard(
                          onTap: () => setState(() {
                            _dealer = d;
                            _step = 1;
                          }),
                          child: Row(
                            children: [
                              _Avatar(_initials(d.name)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(d.name,
                                        style: const TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600)),
                                    const SizedBox(height: 2),
                                    Text(
                                      d.town?.isNotEmpty == true
                                          ? d.town!
                                          : d.displayCode,
                                      style: const TextStyle(
                                          fontSize: 12.5, color: Color(0xFF4A4D48)),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right,
                                  color: Color(0xFF9A9C92)),
                            ],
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

  // --------------------------------------------------------------------------
  // Step 1 — catalog
  // --------------------------------------------------------------------------
  Widget _catalogStep() {
    // Gate on the catalog itself: reading `.value` alone renders "still loading"
    // and "the request failed" identically to "no products", which on a first
    // open (nothing cached yet) looks like an empty catalog. Categories and
    // stock stay best-effort — the list is usable without chips or stock counts.
    return AsyncValueView<List<Sku>>(
      value: ref.watch(skusProvider),
      onRetry: () => ref.invalidate(skusProvider),
      builder: (all) => _catalog(all.where((s) => s.isActive).toList()),
    );
  }

  /// Local filter over the working set — category chip plus name/code substring.
  List<Sku> _filter(List<Sku> skus, String q) => skus.where((s) {
        if (_categoryId != null && s.categoryId != _categoryId) return false;
        if (q.isEmpty) return true;
        return s.name.toLowerCase().contains(q) ||
            s.skuCode.toLowerCase().contains(q);
      }).toList();

  /// After the user stops typing, fall back to the server only when the local
  /// working set has nothing for this query — the whole point of holding 1.8k
  /// parts on the device is that the common case never hits the network.
  void _maybeSearchRemote() {
    final q = _productQ.trim();
    final local = _filter(
        (ref.read(skusProvider).value ?? const <Sku>[])
            .where((s) => s.isActive)
            .toList(),
        q.toLowerCase());
    final next = (q.length >= 2 && local.isEmpty) ? q : '';
    if (next != _remoteQ && mounted) setState(() => _remoteQ = next);
  }

  Widget _catalog(List<Sku> skus) {
    final categories = ref.watch(categoriesProvider).value ?? const <Category>[];
    // How many of the working set sit in each category. A category with none is
    // dropped from the selector — picking it could only empty the list — and
    // the counts tell a rep what they're about to narrow to.
    final counts = <int, int>{};
    for (final s in skus) {
      final id = s.categoryId;
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }
    final catOptions = [
      for (final c in categories)
        if ((counts[c.categoryId] ?? 0) > 0)
          PickerOption(c.categoryId, c.name,
              subtitle: '${Fmt.number(counts[c.categoryId])} products'),
    ];
    final q = _productQ.trim().toLowerCase();
    final local = _filter(skus, q);

    // Only consulted when the local set came up empty (see _maybeSearchRemote).
    final remote = _remoteQ.isEmpty ? null : ref.watch(skuSearchProvider(_remoteQ));
    final list = local.isNotEmpty ? local : (remote?.value ?? const <Sku>[]);
    final searching = local.isEmpty && remote != null && remote.isLoading;
    final fromServer = local.isEmpty && list.isNotEmpty;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            onChanged: (v) {
              setState(() => _productQ = v);
              // Debounced so a burst of keystrokes fires at most one request.
              _searchDebounce?.cancel();
              _searchDebounce =
                  Timer(const Duration(milliseconds: 350), _maybeSearchRemote);
            },
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Search products or code',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        // Category selector — hidden while no product carries a category, since
        // every option would then filter the list down to nothing. It appears on
        // its own once products are assigned categories.
        if (catOptions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: PickerField<int>(
              label: 'Category',
              value: _categoryId,
              options: catOptions,
              placeholder: 'All categories',
              icon: Icons.category_outlined,
              onSelected: (v) => setState(() => _categoryId = v),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              searching
                  ? 'Searching full catalogue…'
                  : '${list.length} product${list.length == 1 ? '' : 's'}'
                      '${q.isEmpty ? '' : ' for "$_productQ"'}'
                      '${fromServer ? ' · from full catalogue' : ''}',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF4A4D48)),
            ),
          ),
        ),
        Expanded(
          child: searching
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? _CenterHint(
                      icon: Icons.search_off,
                      text: _productQ.trim().length < 2
                          ? 'No products match'
                          : 'No product found for "$_productQ"')
                  : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final s = list[i];
                    return _ProductCard(
                      sku: s,
                      qty: _cart[s.skuCode] ?? 0,
                      onSet: (v) => _setQty(s.skuCode, v),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // Step 2 — cart
  // --------------------------------------------------------------------------
  Widget _cartStep() {
    final skus = ref.watch(skusProvider).value ?? const <Sku>[];
    final byCode = {for (final s in skus) s.skuCode: s};
    final stock = ref.watch(stockProvider).value ?? const <Stock>[];
    final onHand = <String, int>{};
    for (final s in stock) {
      onHand[s.skuCode] = (onHand[s.skuCode] ?? 0) + s.quantity;
    }

    final inStock = <String>[];
    final outStock = <String>[];
    for (final code in _cart.keys) {
      ((onHand[code] ?? 0) > 0 ? inStock : outStock).add(code);
    }

    if (_cart.isEmpty) {
      return Column(
        children: [
          const Expanded(
            child: _CenterHint(icon: Icons.shopping_cart_outlined, text: 'Cart is empty'),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton.icon(
              onPressed: () => setState(() => _step = 1),
              icon: const Icon(Icons.add),
              label: const Text('Add products'),
            ),
          ),
        ],
      );
    }

    Widget section(String title, List<String> codes, Color color, IconData icon) {
      if (codes.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 8),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text('$title (${codes.length})',
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700, color: color)),
              ],
            ),
          ),
          for (final code in codes)
            if (byCode[code] != null)
              _CartCard(
                sku: byCode[code]!,
                qty: _cart[code] ?? 0,
                onSet: (v) => _setQty(code, v),
                onRemove: () => _setQty(code, 0),
              ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        section('In stock', inStock, AppTheme.green, Icons.check_circle_outline),
        section('Out of stock', outStock, AppTheme.amber, Icons.schedule),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // Step 3 — success
  // --------------------------------------------------------------------------
  /// Confirms the order was *recorded*, and says plainly whether it has reached
  /// the office yet.
  ///
  /// Both outcomes are a success: the rep's job is done either way and there is
  /// nothing further for them to do. Saying which one it is matters because a rep
  /// standing in front of a dealer needs to know what they can promise.
  Widget _successStep() {
    final delivered = _delivered;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(delivered ? Icons.check : Icons.schedule_send,
                  color: AppTheme.primary, size: 34),
            ),
            const SizedBox(height: 18),
            Text(delivered ? 'Request received' : 'Order saved',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              _dealer?.name ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Color(0xFF4A4D48)),
            ),
            const SizedBox(height: 20),
            Card(
              color: const Color(0xFFF5F3ED),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  delivered
                      ? 'We’ll confirm quantities and dispatch after review — '
                          'usually within a business day. Any cut or held line '
                          'will be shown with a reason.'
                      : 'No signal right now, so this is saved on your phone and '
                          'will send by itself as soon as you have a connection. '
                          'You don’t need to do anything.',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF4A4D48)),
                ),
              ),
            ),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Back to orders'),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Bottom bar (per step)
  // --------------------------------------------------------------------------
  Widget? _bottomBar() {
    if (_step == 1 && _cart.isNotEmpty) {
      return _BottomBar(
        child: FilledButton.icon(
          onPressed: () => setState(() => _step = 2),
          icon: const Icon(Icons.shopping_cart_outlined, size: 18),
          label: Text('View cart · $_cartLines item${_cartLines == 1 ? '' : 's'}'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      );
    }
    if (_step == 2 && _cart.isNotEmpty) {
      return _BottomBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$_cartLines line${_cartLines == 1 ? '' : 's'}',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF4A4D48))),
                Text('$_cartUnits unit${_cartUnits == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _submitting ? null : () => setState(() => _step = 1),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add more'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46)),
                    child: _submitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Submit request'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return null;
  }

  /// Explains why the order can't be placed and offers the one action that
  /// fixes it — Settings for a blocked permission, retry for a missing fix.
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
            child: const Text('Cancel'),
          ),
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
            child: const Text('Try again'),
          ),
        ],
      ),
    );
    if (retry == true && mounted) await _submit();
  }

  Future<void> _submit() async {
    if (_dealer == null || _cart.isEmpty) return;
    setState(() => _submitting = true);

    // Orders are audited against where they were raised, so a fix is mandatory —
    // no location, no order.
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

    // Queue first, send second.
    //
    // The order is recorded on the device before anything touches the network, so
    // the rep is never blocked by a link they cannot control and an order taken in
    // a shop with no signal is not lost when they walk out. The drain below is an
    // optimisation — when there IS signal it lands in a second or two and the rep
    // sees it confirmed before they pocket the phone.
    try {
<<<<<<< Updated upstream
      final store = await ref.read(outboxStoreProvider.future);
      await store.enqueue(
        kind: OutboxKind.orderCreate,
        userId: ref.read(authProvider).user?.userId,
        payload: {
          'dealer_id': _dealer!.dealerId,
          // Carried purely so the pending list can name the dealer without
          // needing the catalog loaded.
          'dealer_name': _dealer!.name,
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          'location_accuracy_m': fix.accuracyM,
          // Provenance travels with the coordinates. Without it a cached fix from
          // another town is indistinguishable from a live one, and a queued order
          // arriving an hour later is indistinguishable from an instant one.
          'location_source': fix.source.name,
          'location_age_s': fix.age.inSeconds,
          'location_is_mocked': fix.isMocked,
          // When the rep actually raised this, as opposed to when it reached the
          // server. This is the order's business date: an order taken at 23:50
          // offline and synced at 00:15 belongs to the day it was taken, or daily
          // target tracking quietly mis-attributes it.
          'captured_at': DateTime.now().toIso8601String(),
          'items': [
            for (final e in _cart.entries)
              {'sku_code': e.key, 'quantity_requested': e.value},
          ],
        },
      );

      // Best-effort: a failure here just means it goes later.
      final result = await ref.read(outboxDrainerProvider).drain();

=======
      final items = [
        // `pricedQty`, not the raw cart quantity: a line is submitted in the
        // product's priced unit, and a cart entry counts whichever pack the rep
        // chose.
        for (final e in _cart.entries)
          (skuCode: e.key, quantity: e.value.pricedQty),
      ];
      await ref.read(ordersRepoProvider).create(
            dealerId: _dealer!.dealerId,
            items: items,
            latitude: fix.latitude,
            longitude: fix.longitude,
            accuracyM: fix.accuracyM,
          );
>>>>>>> Stashed changes
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      ref.invalidate(pendingCountProvider);
      if (mounted) {
        setState(() {
          _submitting = false;
          // The create above returned an order, so it reached the server; the
          // queued path throws instead of returning and is handled below.
          _delivered = true;
          _step = 3;
        });
      }
    } catch (e) {
      // Only reached if the queue itself could not be written — a full or
      // unreadable disk. That is worth telling the rep about, because unlike a
      // network failure it means the order was genuinely not recorded.
      if (mounted) {
        setState(() => _submitting = false);
        showSnack(context, 'Could not save the order on this device: $e',
            isError: true);
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Small building blocks
// ---------------------------------------------------------------------------

class _TapCard extends StatelessWidget {
  const _TapCard({required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFDCD9D0)),
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.all(13),
          child: child,
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppTheme.primary.withValues(alpha: 0.10),
        shape: BoxShape.circle,
      ),
      child: Text(text,
          style: const TextStyle(
              color: AppTheme.primary, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

/// Pieces is the whole catalogue's unit, so saying it adds nothing; anything
/// else is worth a rep's attention before they type a quantity.
bool _uncommonUom(Sku s) {
  final u = s.uom?.trim().toLowerCase();
  return u != null && u.isNotEmpty && u != 'pcs' && u != 'pcs.';
}

bool _hasDetail(Sku s) => s.price != null || _uncommonUom(s);

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.sku,
    required this.qty,
    required this.onSet,
  });
  final Sku sku;
  final int qty;
  final ValueChanged<int> onSet;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Part number leads: it is what a rep reads off a shelf label
                  // or a dealer's list, and it is what they search by. Mono, so a
                  // column of codes is scannable down the page.
                  Text(sku.skuCode,
                      style: AppTheme.mono(
                          size: 14, weight: FontWeight.w600, color: AppTheme.ink)),
                  const SizedBox(height: 3),
                  Text(sku.name,
                      style: const TextStyle(fontSize: 13.5, color: AppTheme.ink2)),
                  // Unit of measure is 'Pcs.' on all 60k products and price is
                  // unset on every one, so the line only ever read "per Pcs." —
                  // the same words on every card. It comes back on its own the
                  // day either field carries something worth reading.
                  if (_hasDetail(sku)) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (sku.price != null) Fmt.money(sku.price),
                        if (_uncommonUom(sku)) 'per ${sku.uom}',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12, color: AppTheme.muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            qty == 0
                ? OutlinedButton(
                    onPressed: () => onSet(1),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20)),
                    ),
                    child: const Text('Add'),
                  )
                : _QtyStepper(qty: qty, onSet: onSet),
          ],
        ),
      ),
    );
  }
}

class _CartCard extends StatelessWidget {
  const _CartCard({
    required this.sku,
    required this.qty,
    required this.onSet,
    required this.onRemove,
  });
  final Sku sku;
  final int qty;
  final ValueChanged<int> onSet;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(13),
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
                      Text(sku.name,
                          style: const TextStyle(
                              fontSize: 14.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(sku.skuCode,
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFF4A4D48))),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline, color: AppTheme.red, size: 20),
                  onPressed: onRemove,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('per ${sku.uom ?? 'unit'}',
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF4A4D48))),
                _QtyStepper(qty: qty, onSet: onSet),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QtyStepper extends StatelessWidget {
  const _QtyStepper({required this.qty, required this.onSet});
  final int qty;
  final ValueChanged<int> onSet;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, VoidCallback onTap) => InkWell(
          onTap: onTap,
          child: SizedBox(width: 36, height: 36, child: Icon(icon, size: 18)),
        );
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDCD9D0)),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(Icons.remove, () => onSet(qty - 1)),
          Container(
            width: 36,
            alignment: Alignment.center,
            child: Text('$qty',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          btn(Icons.add, () => onSet(qty + 1)),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFDCD9D0))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: child,
        ),
      ),
    );
  }
}

class _CenterHint extends StatelessWidget {
  const _CenterHint({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 30, color: const Color(0xFF9A9C92)),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(color: Color(0xFF4A4D48))),
        ],
      ),
    );
  }
}
