import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../state/auth.dart';
import '../state/repositories.dart';

/// A rounded status pill, colored per [AppTheme.statusColors].
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key, this.label});
  final String status; // drives the colour bucket
  final String? label; // display text; defaults to the humanised status

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = AppTheme.statusColors(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        label ?? Fmt.label(status),
        style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12),
      ),
    );
  }
}

/// A single dashboard KPI tile.
class KpiCard extends StatelessWidget {
  const KpiCard({super.key, required this.label, required this.value, this.accent});
  final String label;
  final String value;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label.toUpperCase(), style: AppTheme.eyebrow()),
            const SizedBox(height: 8),
            Text(
              value,
              style: AppTheme.mono(
                  size: 24, weight: FontWeight.w600, color: accent ?? AppTheme.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders an [AsyncValue]: spinner while loading, a retry panel on error, and
/// [builder] on data.
class AsyncValueView<T> extends StatelessWidget {
  const AsyncValueView({super.key, required this.value, required this.builder, this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    // Stale data beats an error card. Once anything has loaded, a later refresh
    // failing is a reason to say "this may be out of date", not to take the
    // screen away — a rep standing in a shop can work from yesterday's numbers
    // and can do nothing at all with a red icon.
    if (value.hasError && value.hasValue) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StaleBanner(onRetry: onRetry),
          Expanded(child: builder(value.requireValue)),
        ],
      );
    }

    return value.when(
      // Same rule while a refresh is in flight: keep showing what we have.
      skipLoadingOnRefresh: true,
      loading: () => const Center(
        child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()),
      ),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: AppTheme.red, size: 32),
              const SizedBox(height: 12),
              Text('$err', textAlign: TextAlign.center),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ],
          ),
        ),
      ),
      data: builder,
    );
  }
}

/// Says the data on screen could not be refreshed, without hiding it.
class _StaleBanner extends StatelessWidget {
  const _StaleBanner({this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFFDF6E3),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 16, color: Color(0xFF8A6D1F)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Showing saved data — could not reach the server.',
              style: TextStyle(fontSize: 12, color: Color(0xFF8A6D1F)),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: const Color(0xFF8A6D1F),
              ),
              child: const Text('Retry', style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}

/// Empty-state placeholder for a card body.
class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(40),
        child: Center(
          child: Text(message, style: const TextStyle(color: Color(0xFF76796F))),
        ),
      );
}

/// Standard page header: title + subtitle on the left, optional action on right.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.action});
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: const TextStyle(color: Color(0xFF76796F))),
                  ),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// A dropdown you can also type into to filter — a text field backed by a
/// filtered menu (Material 3 [DropdownMenu]). Matching is case-insensitive on
/// the entry label, so callers can fold searchable text (e.g. name + code) into
/// the label. Fills its parent's width.
class SearchableDropdown<T> extends StatelessWidget {
  const SearchableDropdown({
    super.key,
    this.label,
    required this.value,
    required this.entries,
    required this.onSelected,
    this.hintText,
  });

  /// Floating field label. Omit it (null) when the field sits under a shared
  /// column header (table layout).
  final String? label;
  final T? value;
  final List<DropdownMenuEntry<T>> entries;
  final ValueChanged<T?> onSelected;
  final String? hintText;

  @override
  Widget build(BuildContext context) {
    return DropdownMenu<T>(
      // Re-key on the current value so external resets/selection are reflected
      // in the field text; typing doesn't change value, so it won't rebuild
      // mid-search.
      key: ValueKey(value),
      initialSelection: value,
      label: label == null ? null : Text(label!),
      hintText: hintText,
      enableFilter: true,
      requestFocusOnTap: true,
      expandedInsets: EdgeInsets.zero,
      menuHeight: 320,
      // Match the app's filled-white text-field styling AND pin the label to the
      // top with the same padding as the date box, so every field is the same
      // height with the label consistently on top.
      inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
            floatingLabelBehavior: FloatingLabelBehavior.always,
            contentPadding: AppTheme.fieldPadding,
          ),
      textStyle: const TextStyle(fontSize: 14),
      onSelected: onSelected,
      dropdownMenuEntries: entries,
    );
  }
}

/// One selectable option in a [PickerField]'s bottom sheet.
class PickerOption<T> {
  const PickerOption(this.value, this.label, {this.subtitle});
  final T value;
  final String label;
  final String? subtitle;
}

/// A touch-friendly alternative to [SearchableDropdown]: a tappable field that
/// opens a full-height bottom sheet of large, tappable rows. Long lists get an
/// optional search box at the top, but nothing forces the user to type. Built
/// for phones, where an inline type-to-filter menu is awkward.
class PickerField<T> extends StatelessWidget {
  const PickerField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
    this.placeholder = 'All',
    this.searchable = false,
    this.icon,
  });

  final String label;
  final T? value;
  final List<PickerOption<T>> options;
  final ValueChanged<T?> onSelected;
  final String placeholder;
  final bool searchable;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    PickerOption<T>? selected;
    for (final o in options) {
      if (o.value == value) {
        selected = o;
        break;
      }
    }
    final hasValue = selected != null;

    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: () async {
        final res = await showModalBottomSheet<_PickResult<T>>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          backgroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          builder: (_) => _PickerSheet<T>(
            title: label,
            value: value,
            options: options,
            searchable: searchable,
            placeholder: placeholder,
          ),
        );
        if (res != null) onSelected(res.cleared ? null : res.value);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: AppTheme.fieldPadding,
          prefixIcon:
              icon == null ? null : Icon(icon, size: 20, color: const Color(0xFF76796F)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                hasValue ? selected.label : placeholder,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  color: hasValue ? null : const Color(0xFF9A9C92),
                ),
              ),
            ),
            const Icon(Icons.expand_more, size: 22, color: Color(0xFF76796F)),
          ],
        ),
      ),
    );
  }
}

class _PickResult<T> {
  const _PickResult({this.value, this.cleared = false});
  final T? value;
  final bool cleared;
}

class _PickerSheet<T> extends StatefulWidget {
  const _PickerSheet({
    required this.title,
    required this.value,
    required this.options,
    required this.searchable,
    required this.placeholder,
  });
  final String title;
  final T? value;
  final List<PickerOption<T>> options;
  final bool searchable;
  final String placeholder;

  @override
  State<_PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<_PickerSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final q = _q.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.options
        : widget.options
            .where((o) =>
                o.label.toLowerCase().contains(q) ||
                (o.subtitle?.toLowerCase().contains(q) ?? false))
            .toList();

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.78),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(widget.title,
                    style:
                        const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ),
            if (widget.searchable)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  onChanged: (v) => setState(() => _q = v),
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Search…',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                ),
              ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  _PickerRow(
                    label: widget.placeholder,
                    selected: widget.value == null,
                    muted: true,
                    onTap: () =>
                        Navigator.pop(context, _PickResult<T>(cleared: true)),
                  ),
                  const Divider(height: 1),
                  if (filtered.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(28),
                      child: Center(
                        child: Text('No matches',
                            style: TextStyle(color: Color(0xFF76796F))),
                      ),
                    )
                  else
                    for (final o in filtered)
                      _PickerRow(
                        label: o.label,
                        subtitle: o.subtitle,
                        selected: o.value == widget.value,
                        onTap: () =>
                            Navigator.pop(context, _PickResult<T>(value: o.value)),
                      ),
                ],
              ),
            ),
            SizedBox(height: media.padding.bottom + 6),
          ],
        ),
      ),
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.muted = false,
  });
  final String label;
  final String? subtitle;
  final bool selected;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      minVerticalPadding: 14,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 15.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: muted && !selected ? const Color(0xFF76796F) : null,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: const TextStyle(fontSize: 12.5)),
      trailing:
          selected ? const Icon(Icons.check, color: AppTheme.primary) : null,
    );
  }
}

/// Small uppercase section heading (the ITEMS/DETAILS labels on forms). Shares
/// the label style with [SectionHead], which is its list-header counterpart.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: AppTheme.eyebrow());
}

void showSnack(BuildContext context, String message, {bool isError = false}) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.red : const Color(0xFF191B1A),
        behavior: SnackBarBehavior.floating,
      ),
    );
}

bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 800;

/// Names the companies this session is scoped to. Users with `company:all` see
/// everything, so the banner says so rather than listing every row.
class CompanyScopeBanner extends ConsumerWidget {
  const CompanyScopeBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final companies = ref.watch(companiesProvider).value;
    if (user == null || companies == null) return const SizedBox.shrink();

    final label = user.hasAllCompanies
        ? 'All companies'
        : (companies.isEmpty
            ? 'No company assigned — ask an admin for access'
            : companies.map((c) => c.name).join(' · '));
    final muted = !user.hasAllCompanies && companies.isEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.business_outlined,
                  size: 18, color: muted ? AppTheme.amber : AppTheme.primary),
              const SizedBox(width: 10),
              const Text(
                'SHOWING',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                  color: Color(0xFF76796F),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: muted ? AppTheme.amber : const Color(0xFF191B1A),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
