import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/auth.dart';
import '../state/repositories.dart';
import '../widgets/common.dart';
import 'edit_order_sheet.dart';
import 'edit_photo_order_sheet.dart';
import 'photo_order_flow.dart';
import 'pick_products_flow.dart';

class OrdersScreen extends ConsumerWidget {
  const OrdersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(ordersFilteredProvider);
    final dealerMap = ref.watch(dealerMapProvider);
    final whMap = ref.watch(warehouseMapProvider);

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(ordersFilteredProvider);
        ref.invalidate(dealersProvider);
        ref.invalidate(warehousesProvider);
      },
      child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(20),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Orders',
                  subtitle: 'Dealer orders and their approval status',
                  action: FilledButton.icon(
                    onPressed: () => _openNewOrder(context, ref),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New order'),
                  ),
                ),
                const CompanyScopeBanner(),
                _FilterBar(),
                const SizedBox(height: 16),
                AsyncValueView<List<OrderListItem>>(
                  value: ordersAsync,
                  onRetry: () => ref.invalidate(ordersFilteredProvider),
                  builder: (orders) {
                    if (orders.isEmpty) {
                      return const Card(
                          child: EmptyState('No orders match these filters.'));
                    }
                    return Column(
                      children: [
                        for (final o in orders)
                          OrderCard(
                            order: o,
                            dealer: dealerMap[o.dealerId]?.name ??
                                'Dealer #${o.dealerId}',
                            warehouse: o.warehouseId == null
                                ? null
                                : (whMap[o.warehouseId]?.name ??
                                    'WH #${o.warehouseId}'),
                            onTap: () => _openOrderDetail(context, ref, o.orderId),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
      ),
    );
  }
}

/// Server-side filters for the orders list: status, dealer, warehouse, product,
/// and a created-date range. Collapsed by default so the orders list is the
/// focus; expand to reveal the filter fields.
class _FilterBar extends ConsumerStatefulWidget {
  @override
  ConsumerState<_FilterBar> createState() => _FilterBarState();
}

class _FilterBarState extends ConsumerState<_FilterBar> {
  bool _expanded = false;

  /// Number of active filter selections in this panel (status lives in the
  /// chips above, so it isn't counted here). The date range counts as one.
  int _activeCount(OrderFilters f) =>
      (f.dealerId != null ? 1 : 0) +
      (f.warehouseId != null ? 1 : 0) +
      (f.skuCode != null ? 1 : 0) +
      (f.from != null && f.to != null ? 1 : 0) +
      (f.companyId != null ? 1 : 0) +
      (f.createdBy != null ? 1 : 0);

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(orderFiltersProvider);
    final n = ref.read(orderFiltersProvider.notifier);
    final dealers = ref.watch(dealersProvider).value ?? const [];
    final warehouses = ref.watch(warehousesProvider).value ?? const [];
    final skus =
        (ref.watch(skusProvider).value ?? const <Sku>[]).where((s) => s.isActive).toList();

    // Company and salesperson filters are for admins who see across the org.
    // Company shows only when more than one is visible; salesperson only for
    // users allowed to see others' orders.
    final user = ref.watch(authProvider).user;
    final companies = ref.watch(companiesProvider).value ?? const <Company>[];
    final showCompany = companies.length > 1;
    final canReadAll = user?.can('order:read_all') ?? false;
    final salespeople =
        canReadAll ? (ref.watch(usersProvider).value ?? const <AppUser>[]) : const <AppUser>[];
    final showSalesperson = canReadAll && salespeople.isNotEmpty;

    Widget box(Widget child) => SizedBox(width: 220, child: child);
    final count = _activeCount(f);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const SectionLabel('FILTERS'),
                    if (count > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count active',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primary),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (!f.isEmpty)
                      TextButton.icon(
                        onPressed: n.clear,
                        icon: const Icon(Icons.clear, size: 16),
                        label: const Text('Clear'),
                      ),
                    Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                        color: const Color(0xFF76796F)),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              const SizedBox(height: 12),
              if (isWide(context))
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    box(SearchableDropdown<int?>(
                      label: 'Dealer',
                      value: f.dealerId,
                      onSelected: n.setDealer,
                      entries: [
                        const DropdownMenuEntry<int?>(
                            value: null, label: 'All dealers'),
                        for (final d in dealers)
                          DropdownMenuEntry<int?>(
                            value: d.dealerId,
                            label: (d.town != null && d.town!.isNotEmpty)
                                ? '${d.name} - ${d.town}'
                                : d.name,
                          ),
                      ],
                    )),
                    box(SearchableDropdown<int?>(
                      label: 'Warehouse',
                      value: f.warehouseId,
                      onSelected: n.setWarehouse,
                      entries: [
                        const DropdownMenuEntry<int?>(
                            value: null, label: 'All warehouses'),
                        for (final w in warehouses)
                          DropdownMenuEntry<int?>(value: w.warehouseId, label: w.name),
                      ],
                    )),
                    box(SearchableDropdown<String?>(
                      label: 'Product',
                      value: f.skuCode,
                      onSelected: n.setSku,
                      entries: [
                        const DropdownMenuEntry<String?>(
                            value: null, label: 'All products'),
                        for (final s in skus)
                          DropdownMenuEntry<String?>(
                              value: s.skuCode, label: '${s.name}  ·  ${s.skuCode}'),
                      ],
                    )),
                    if (showCompany)
                      box(SearchableDropdown<int?>(
                        label: 'Company',
                        value: f.companyId,
                        onSelected: n.setCompany,
                        entries: [
                          const DropdownMenuEntry<int?>(
                              value: null, label: 'All companies'),
                          for (final c in companies)
                            DropdownMenuEntry<int?>(value: c.companyId, label: c.name),
                        ],
                      )),
                    if (showSalesperson)
                      box(SearchableDropdown<int?>(
                        label: 'Salesperson',
                        value: f.createdBy,
                        onSelected: n.setCreatedBy,
                        entries: [
                          const DropdownMenuEntry<int?>(
                              value: null, label: 'All salespeople'),
                          for (final u in salespeople)
                            DropdownMenuEntry<int?>(value: u.userId, label: u.username),
                        ],
                      )),
                    SizedBox(
                      width: 300,
                      child:
                          _DateRangeField(from: f.from, to: f.to, onPick: n.setDateRange),
                    ),
                  ],
                )
              else
                // Phones: tap-to-open bottom-sheet pickers, full width, big
                // tap targets — no forced typing.
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PickerField<int>(
                      label: 'Dealer',
                      icon: Icons.storefront_outlined,
                      placeholder: 'All dealers',
                      searchable: true,
                      value: f.dealerId,
                      onSelected: n.setDealer,
                      options: [
                        for (final d in dealers)
                          PickerOption(
                            d.dealerId,
                            d.name,
                            subtitle: (d.town != null && d.town!.isNotEmpty)
                                ? d.town
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    PickerField<int>(
                      label: 'Warehouse',
                      icon: Icons.warehouse_outlined,
                      placeholder: 'All warehouses',
                      value: f.warehouseId,
                      onSelected: n.setWarehouse,
                      options: [
                        for (final w in warehouses) PickerOption(w.warehouseId, w.name),
                      ],
                    ),
                    const SizedBox(height: 12),
                    PickerField<String>(
                      label: 'Product',
                      icon: Icons.sell_outlined,
                      placeholder: 'All products',
                      searchable: true,
                      value: f.skuCode,
                      onSelected: n.setSku,
                      options: [
                        for (final s in skus)
                          PickerOption(s.skuCode, s.name, subtitle: s.skuCode),
                      ],
                    ),
                    if (showCompany) ...[
                      const SizedBox(height: 12),
                      PickerField<int>(
                        label: 'Company',
                        icon: Icons.business_outlined,
                        placeholder: 'All companies',
                        value: f.companyId,
                        onSelected: n.setCompany,
                        options: [
                          for (final c in companies) PickerOption(c.companyId, c.name),
                        ],
                      ),
                    ],
                    if (showSalesperson) ...[
                      const SizedBox(height: 12),
                      PickerField<int>(
                        label: 'Salesperson',
                        icon: Icons.person_outline,
                        placeholder: 'All salespeople',
                        searchable: true,
                        value: f.createdBy,
                        onSelected: n.setCreatedBy,
                        options: [
                          for (final u in salespeople) PickerOption(u.userId, u.username),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    _DateRangeField(from: f.from, to: f.to, onPick: n.setDateRange),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A single field for a start–end "placed between" date range, backed by
/// [showDateRangePicker]. Setting or clearing updates both ends together.
class _DateRangeField extends StatelessWidget {
  const _DateRangeField({required this.from, required this.to, required this.onPick});
  final DateTime? from;
  final DateTime? to;
  final void Function(DateTime? from, DateTime? to) onPick;

  @override
  Widget build(BuildContext context) {
    final hasRange = from != null && to != null;
    final text = hasRange ? '${Fmt.date(from)} – ${Fmt.date(to)}' : 'Any dates';
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: () async {
        final now = DateTime.now();
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(now.year - 3),
          lastDate: DateTime(now.year + 2),
          initialDateRange:
              hasRange ? DateTimeRange(start: from!, end: to!) : null,
        );
        if (picked != null) onPick(picked.start, picked.end);
      },
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Placed between',
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: AppTheme.fieldPadding,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: hasRange ? null : const Color(0xFF9A9C92)),
              ),
            ),
            if (hasRange)
              InkWell(
                onTap: () => onPick(null, null),
                child: const Icon(Icons.clear, size: 18, color: Color(0xFF76796F)),
              )
            else
              const Icon(Icons.date_range, size: 18, color: Color(0xFF76796F)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// New order
// ---------------------------------------------------------------------------

void _openNewOrder(BuildContext context, WidgetRef ref) =>
    openNewOrder(context, ref);

/// Asks how to capture the order — photograph a paper order, or pick products —
/// then launches that flow. Every user gets both options. [presetDealer] fixes
/// the dealer, used during a dealer check-in.
void openNewOrder(BuildContext context, WidgetRef ref, {Dealer? presetDealer}) {
  // Block only when the list has actually loaded and is empty. `.value` is also
  // null while the request is in flight, so testing it alone turns "not loaded
  // yet" into "none exist" — which on a first tap wrongly refuses to open.
  final dealersAsync = ref.read(dealersProvider);
  if (presetDealer == null &&
      dealersAsync.hasValue &&
      (dealersAsync.value ?? const []).isEmpty) {
    showSnack(context, 'Add a dealer first', isError: true);
    return;
  }

  void go(Widget flow) {
    Navigator.of(context).pop(); // close the chooser
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => flow, fullscreenDialog: true));
  }

  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('New order',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: AppTheme.primary),
            title: const Text('Photo of paper order'),
            subtitle: const Text('Take or upload a picture of the order sheet'),
            onTap: () => go(PhotoOrderFlow(presetDealer: presetDealer)),
          ),
          ListTile(
            leading: const Icon(Icons.list_alt_outlined, color: AppTheme.primary),
            title: const Text('Pick products'),
            subtitle: const Text('Build the order from the product list'),
            onTap: () {
              // Same "loaded and empty" test as for dealers above: while the
              // catalog is still loading we open the flow anyway, because
              // CreateOrderFlow shows a spinner and a retry on failure. Only a
              // catalog we know to be empty is worth refusing on.
              final skusAsync = ref.read(skusProvider);
              final loadedEmpty = skusAsync.hasValue &&
                  !(skusAsync.value ?? const <Sku>[]).any((s) => s.isActive);
              if (loadedEmpty) {
                Navigator.of(sheetCtx).pop();
                showSnack(context, 'Add a product first', isError: true);
                return;
              }
              // Which flow this becomes is decided inside PickProductsFlow, which
              // can WAIT for the company grant to load. Deciding here with a
              // `read` handed a Cadila rep the standard flow whenever the
              // companies call had not finished — which, on the check-in path,
              // was always.
              go(PickProductsFlow(presetDealer: presetDealer));
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Order detail + actions
// ---------------------------------------------------------------------------

void _openOrderDetail(BuildContext context, WidgetRef ref, int orderId) =>
    openOrderDetail(context, ref, orderId);

/// Opens the order detail dialog. Public so the dealer-session screen can reuse it.
void openOrderDetail(BuildContext context, WidgetRef ref, int orderId) {
  showDialog(context: context, builder: (_) => _OrderDetailDialog(orderId: orderId));
}

class _OrderDetailDialog extends ConsumerWidget {
  const _OrderDetailDialog({required this.orderId});
  final int orderId;

  Future<void> _act(BuildContext context, WidgetRef ref, Future<void> Function() action,
      String okMessage) async {
    try {
      await action();
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      ref.invalidate(orderProvider(orderId));
      if (context.mounted) {
        Navigator.of(context).pop();
        showSnack(context, okMessage);
      }
    } catch (e) {
      if (context.mounted) showSnack(context, '$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(orderProvider(orderId));
    final dealerMap = ref.watch(dealerMapProvider);
    final whMap = ref.watch(warehouseMapProvider);
    // Stock/fulfilment only makes sense once an order has line items. A captured
    // photo order has none yet, and the backend's preview reports "all in stock"
    // for an empty order — so skip it entirely there.
    final order = async.value;
    final hasItems = (order?.items.isNotEmpty) ?? false;
    final fulfillment =
        hasItems ? ref.watch(orderFulfillmentProvider(orderId)).value : null;
    final bySku = fulfillment?.bySku ?? const <String, FulfillmentItem>{};
    final repo = ref.read(ordersRepoProvider);
    // The API enforces this too (order:approve); hiding the buttons just keeps
    // the UI honest for roles that can't act on an order.
    final canApprove = ref.watch(authProvider).user?.can('order:approve') ?? false;
    final canWrite = ref.watch(authProvider).user?.can('order:write') ?? false;

    return AlertDialog(
      title: async.maybeWhen(
        data: (o) => Text('Order ${o.displayNumber}'),
        orElse: () => const Text('Order'),
      ),
      content: SizedBox(
        width: 460,
        child: AsyncValueView<Order>(
          value: async,
          onRetry: () => ref.invalidate(orderProvider(orderId)),
          builder: (o) {
            final showFulfilled =
                o.status == 'fulfilled' || o.status == 'partially_fulfilled';
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _kv('Dealer', dealerMap[o.dealerId]?.name ?? 'Dealer #${o.dealerId}'),
                  _kv(
                      'Warehouse',
                      o.warehouseId == null
                          ? '—'
                          : (whMap[o.warehouseId]?.name ?? 'WH #${o.warehouseId}')),
                  // How far the rep was from the dealer's shop when raising it.
                  // Falls back to raw coordinates only when the dealer has no pin.
                  if (o.distanceFromDealerLabel != null)
                    _kv('Distance from dealer', o.distanceFromDealerLabel!)
                  else if (o.hasLocation)
                    _kv(
                      'Raised at',
                      '${o.latitude!.toStringAsFixed(5)}, ${o.longitude!.toStringAsFixed(5)}',
                    ),
                  for (final a in o.attachments) _OrderPhoto(attachment: a),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Status', style: TextStyle(color: Color(0xFF76796F))),
                        StatusBadge(o.status),
                      ],
                    ),
                  ),
                  if (o.notes != null) _kv('Notes', o.notes!),
                  if (o.rejectionReason != null) _kv('Rejection', o.rejectionReason!),
                  const SizedBox(height: 12),
                  // A photographed paper order still has no line items; the
                  // fulfilment/stock section only applies once items exist.
                  if (!o.needsLineEntry) ...[
                    if (fulfillment != null && !showFulfilled)
                      _fulfillmentBanner(fulfillment),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        showFulfilled ? 'LINE ITEMS (picked / ordered)' : 'LINE ITEMS',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF76796F),
                            letterSpacing: 0.4),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  for (final it in o.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(it.productName ?? it.skuCode),
                                Text(it.skuCode,
                                    style: const TextStyle(
                                        color: Color(0xFF76796F), fontSize: 12)),
                              ],
                            ),
                          ),
                          if (showFulfilled)
                            Text(
                              '${Fmt.number(it.quantityFulfilled ?? 0)} / ${Fmt.number(it.quantityRequested)} ${it.uom ?? ''}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            )
                          else
                            _itemQtyStock(it, bySku[it.skuCode]),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: async.maybeWhen(
        data: (o) => [
          // Editable while still submitted (before approval). An un-transcribed
          // photo order edits photo/dealer/notes; any other order edits its line
          // items. The API enforces the same window and returns 409 after approval.
          if (o.status == 'submitted' && canWrite)
            TextButton(
              onPressed: () async {
                final saved = await showDialog<bool>(
                  context: context,
                  builder: (_) => o.needsLineEntry
                      ? EditPhotoOrderSheet(order: o)
                      : EditOrderSheet(order: o),
                );
                if (saved == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Order updated')),
                  );
                }
              },
              child: const Text('Edit'),
            ),
          if (o.status == 'submitted' && canApprove) ...[
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppTheme.red),
              onPressed: () async {
                final reason = await _promptReason(context, 'Reason for rejection');
                if (reason == null || !context.mounted) return;
                await _act(context, ref, () => repo.reject(o.orderId, reason),
                    'Order rejected');
              },
              child: const Text('Reject'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
              onPressed: () =>
                  _act(context, ref, () => repo.approve(o.orderId), 'Order approved'),
              child: const Text('Approve'),
            ),
          ],
          if (o.status == 'approved')
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
              onPressed: () {
                Navigator.of(context).pop();
                showDialog(context: context, builder: (_) => _FulfilDialog(order: o));
              },
              child: const Text('Fulfil order'),
            ),
          TextButton(
              onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
        orElse: () => [
          TextButton(
              onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  // Overall stock verdict shown above the line items on the approval screen.
  Widget _fulfillmentBanner(FulfillmentPreview f) {
    final Color bg, fg;
    final IconData icon;
    final String text;
    if (f.warehouseId == null) {
      (bg, fg) = AppTheme.statusColors('cancelled');
      icon = Icons.help_outline;
      text = 'No warehouse set — stock can’t be checked.';
    } else if (f.canFulfillAll) {
      (bg, fg) = AppTheme.statusColors('approved');
      icon = Icons.check_circle;
      text = 'All items are in stock at the warehouse.';
    } else {
      (bg, fg) = AppTheme.statusColors('rejected');
      icon = Icons.warning_amber_rounded;
      text = 'Some items are short on stock.';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
      child: Row(
        children: [
          Icon(icon, color: fg, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  // Requested qty plus the in-stock quantity and a fulfillable check/cross.
  Widget _itemQtyStock(OrderItem it, FulfillmentItem? fi) {
    final uom = it.uom ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text('${Fmt.number(it.quantityRequested)} $uom',
            style: const TextStyle(fontWeight: FontWeight.w600)),
        if (fi != null && fi.available != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(fi.fulfillable == true ? Icons.check_circle : Icons.cancel,
                    size: 13,
                    color: fi.fulfillable == true ? AppTheme.green : AppTheme.red),
                const SizedBox(width: 3),
                Text('${Fmt.number(fi.available)} in stock',
                    style: TextStyle(
                        fontSize: 12,
                        color: fi.fulfillable == true ? AppTheme.green : AppTheme.red)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: const TextStyle(color: Color(0xFF76796F))),
            const SizedBox(width: 16),
            Flexible(child: Text(v, textAlign: TextAlign.right)),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Fulfil (picklist) flow
// ---------------------------------------------------------------------------

class _FulfilDialog extends ConsumerStatefulWidget {
  const _FulfilDialog({required this.order});
  final Order order;
  @override
  ConsumerState<_FulfilDialog> createState() => _FulfilDialogState();
}

class _FulfilDialogState extends ConsumerState<_FulfilDialog> {
  Picklist? _picklist;
  final Map<int, TextEditingController> _picks = {};
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(inventoryRepoProvider);
    try {
      var pl = await repo.picklistForOrder(widget.order.orderId);
      pl ??= await repo.generatePicklist(widget.order.orderId);
      for (final it in pl.items) {
        _picks[it.picklistItemId] =
            TextEditingController(text: '${it.quantityToPick}');
      }
      setState(() {
        _picklist = pl;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    for (final c in _picks.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _confirmPick() async {
    final pl = _picklist!;
    final picks = <({int picklistItemId, int quantityPicked})>[
      for (final it in pl.items)
        (
          picklistItemId: it.picklistItemId,
          quantityPicked: int.tryParse(_picks[it.picklistItemId]!.text) ?? 0,
        ),
    ];
    setState(() => _busy = true);
    try {
      await ref.read(inventoryRepoProvider).completePicklist(pl.picklistId, picks);
      ref.invalidate(ordersProvider);
      ref.invalidate(ordersFilteredProvider);
      ref.invalidate(orderProvider(widget.order.orderId));
      ref.invalidate(stockProvider);
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, 'Order fulfilled');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, '$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Fulfil ${widget.order.displayNumber}'),
      content: SizedBox(
        width: 460,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()))
            : _error != null
                ? Text(_error!, style: const TextStyle(color: AppTheme.red))
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Enter how many units were actually picked. Picking draws '
                          'these down from stock. Short picks mark the order '
                          'partially fulfilled.',
                          style: TextStyle(color: Color(0xFF76796F)),
                        ),
                        const SizedBox(height: 12),
                        for (final it in _picklist!.items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(it.productName ?? it.skuCode),
                                      Text(
                                        '${it.skuCode} · need ${Fmt.number(it.quantityToPick)}',
                                        style: const TextStyle(
                                            color: Color(0xFF76796F), fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextField(
                                    controller: _picks[it.picklistItemId],
                                    keyboardType: TextInputType.number,
                                    decoration:
                                        const InputDecoration(labelText: 'Picked'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppTheme.green),
          onPressed: (_loading || _error != null || _busy) ? null : _confirmPick,
          child: _busy
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Confirm pick & fulfil'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Small prompt helpers
// ---------------------------------------------------------------------------

Future<String?> _promptReason(BuildContext context, String title) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'Reason'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text.trim()),
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  controller.dispose();
  return (result == null || result.isEmpty) ? (result == null ? null : 'No reason given') : result;
}

// ---------------------------------------------------------------------------
// Status chips + order card
// ---------------------------------------------------------------------------

/// A dealer order shown as a tappable card (order number + status on top,
/// dealer name, then warehouse and date).
class OrderCard extends StatelessWidget {
  const OrderCard({
    super.key,
    required this.order,
    required this.dealer,
    required this.warehouse,
    required this.onTap,
  });
  final OrderListItem order;
  final String dealer;
  final String? warehouse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      order.companyName == null
                          ? order.displayNumber
                          : '${order.displayNumber} · ${order.companyName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: Color(0xFF4A4D48)),
                    ),
                  ),
                  StatusBadge(order.status),
                ],
              ),
              const SizedBox(height: 6),
              Text(dealer,
                  style:
                      const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Row(
                children: [
                  const Icon(Icons.warehouse_outlined,
                      size: 14, color: Color(0xFF9A9C92)),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      warehouse ?? 'No warehouse',
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 12.5, color: Color(0xFF4A4D48)),
                    ),
                  ),
                  const Icon(Icons.schedule, size: 13, color: Color(0xFF9A9C92)),
                  const SizedBox(width: 4),
                  Text(Fmt.date(order.createdAt),
                      style:
                          const TextStyle(fontSize: 12.5, color: Color(0xFF4A4D48))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders an order's attached photo. The endpoint is authenticated, so the
/// bearer token has to travel with the image request — a bare Image.network
/// would 401.
class _OrderPhoto extends ConsumerWidget {
  const _OrderPhoto({required this.attachment});
  final OrderAttachment attachment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final token = ref.watch(authProvider).token;
    if (token == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Paper order',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF76796F))),
          const SizedBox(height: 6),
          GestureDetector(
            // Tap to view full-size — the point of the photo is to read it.
            onTap: () => showDialog(
              context: context,
              builder: (_) => Dialog(
                insetPadding: const EdgeInsets.all(12),
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.network(
                    '${AppConfig.apiRoot}${attachment.url}',
                    headers: {'Authorization': 'Bearer $token'},
                  ),
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.network(
                // Thumbnail in the list. At full size this is ~1MB per order and
                // the row is 160px tall — nobody can read an order sheet at that
                // size anyway, so the bytes bought nothing. Tapping through still
                // fetches the original, which is where reading actually happens.
                '${AppConfig.apiRoot}${attachment.url}?size=thumb',
                headers: {'Authorization': 'Bearer $token'},
                height: 160,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  height: 160,
                  color: const Color(0xFFEBE8E1),
                  alignment: Alignment.center,
                  child: const Text('Photo unavailable',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF76796F))),
                ),
                loadingBuilder: (_, child, progress) => progress == null
                    ? child
                    : const SizedBox(
                        height: 160,
                        child: Center(child: CircularProgressIndicator()),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
