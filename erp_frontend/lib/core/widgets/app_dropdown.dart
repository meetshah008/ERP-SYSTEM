import 'package:flutter/material.dart';

/// Item model for [AppDropdown].
class AppDropdownItem<T> {
  final T value;
  final String label;
  final String? searchText;

  const AppDropdownItem({
    required this.value,
    required this.label,
    this.searchText,
  });
}

/// Reusable searchable overlay dropdown matching the APEX ERP design:
/// - Label above field (optional)
/// - Rounded box with thin border, green border when open
/// - Left icon, selected value, right up/down arrow
/// - Overlay panel with search box, optional "Unassigned / None" row,
///   light-green selected pill with check icon, and upward auto-flip.
class AppDropdown<T> extends StatefulWidget {
  final String? label;
  final String hint;
  final String searchHint;
  final IconData icon;
  final T? value;
  final List<AppDropdownItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final bool allowNone;
  final String noneLabel;
  final FormFieldValidator<T>? validator;
  final bool enabled;
  final bool isLoading;
  final bool isDark;
  final double height;
  final double? minPanelWidth;
  final bool showSearch;

  const AppDropdown({
    super.key,
    this.label,
    this.hint = 'Select...',
    this.searchHint = 'Search by name or ID...',
    this.icon = Icons.list_alt_rounded,
    required this.value,
    required this.items,
    required this.onChanged,
    this.allowNone = false,
    this.noneLabel = 'Unassigned / None',
    this.validator,
    this.enabled = true,
    this.isLoading = false,
    this.isDark = false,
    this.height = 46,
    this.minPanelWidth,
    this.showSearch = true,
  });

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>> {
  final LayerLink _layerLink = LayerLink();
  final TextEditingController _searchCtrl = TextEditingController();
  OverlayEntry? _overlayEntry;
  bool _isOpen = false;

  static const Color _emerald = Color(0xFF059669);
  static const Color _emeraldSoft = Color(0xFFECFDF5);

  @override
  void dispose() {
    _removeOverlay(notify: false);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggle(FormFieldState<T>? fieldState) {
    if (!widget.enabled || widget.isLoading || widget.onChanged == null) return;
    if (_isOpen) {
      _removeOverlay();
    } else {
      _showOverlay(fieldState);
    }
  }

  void _removeOverlay({bool notify = true}) {
    _overlayEntry?.remove();
    _overlayEntry = null;
    _searchCtrl.clear();
    if (notify && mounted) {
      setState(() => _isOpen = false);
    } else {
      _isOpen = false;
    }
  }

  void _showOverlay(FormFieldState<T>? fieldState) {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final size = renderBox.size;
    final offset = renderBox.localToGlobal(Offset.zero);
    final mediaSize = MediaQuery.sizeOf(context);
    final spaceBelow = mediaSize.height - (offset.dy + size.height);
    final spaceAbove = offset.dy;
    const double estimatedPanelMaxH = 310;
    final bool openUpward =
        spaceBelow < estimatedPanelMaxH && spaceAbove > spaceBelow;

    final double panelWidth = (widget.minPanelWidth != null &&
            widget.minPanelWidth! > size.width)
        ? widget.minPanelWidth!.clamp(0.0, mediaSize.width - 24)
        : size.width;

    final overlay = Overlay.of(context, rootOverlay: true);
    _searchCtrl.clear();

    _overlayEntry = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _removeOverlay,
            ),
          ),
          CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: openUpward ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor:
                openUpward ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(0, openUpward ? -6 : 6),
            child: Material(
              color: Colors.transparent,
              child: StatefulBuilder(
                builder: (ctx, setOverlayState) {
                  final query = _searchCtrl.text.trim().toLowerCase();
                  final filtered = query.isEmpty
                      ? widget.items
                      : widget.items.where((item) {
                          final hay =
                              '${item.label} ${item.searchText ?? ''}'
                                  .toLowerCase();
                          return hay.contains(query);
                        }).toList();

                  final panelBg = widget.isDark
                      ? const Color(0xFF0F172A)
                      : Colors.white;
                  final borderCol = widget.isDark
                      ? Colors.white12
                      : const Color(0xFFCBD5E1);
                  final titleCol = widget.isDark
                      ? Colors.white
                      : const Color(0xFF0F172A);
                  final subCol = widget.isDark
                      ? Colors.white60
                      : const Color(0xFF64748B);

                  return Container(
                    width: panelWidth,
                    constraints: const BoxConstraints(maxHeight: 320),
                    decoration: BoxDecoration(
                      color: panelBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: borderCol),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.showSearch) ...[
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: TextField(
                              controller: _searchCtrl,
                              autofocus: true,
                              onChanged: (_) => setOverlayState(() {}),
                              style: TextStyle(fontSize: 13, color: titleCol),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: widget.searchHint,
                                hintStyle:
                                    TextStyle(fontSize: 12.5, color: subCol),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: subCol,
                                ),
                                suffixIcon: _searchCtrl.text.isNotEmpty
                                    ? IconButton(
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                          color: subCol,
                                        ),
                                        onPressed: () {
                                          _searchCtrl.clear();
                                          setOverlayState(() {});
                                        },
                                      )
                                    : null,
                                filled: true,
                                fillColor: widget.isDark
                                    ? Colors.white.withValues(alpha: 0.04)
                                    : const Color(0xFFF8FAFC),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: borderCol),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: borderCol),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: _emerald,
                                    width: 1.3,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Divider(height: 1, color: borderCol),
                        ],
                        Flexible(
                          child: ListView(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            shrinkWrap: true,
                            children: [
                              if (widget.allowNone && query.isEmpty)
                                InkWell(
                                  onTap: () {
                                    _removeOverlay();
                                    fieldState?.didChange(null);
                                    widget.onChanged?.call(null);
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 11,
                                    ),
                                    color: widget.value == null
                                        ? _emeraldSoft.withValues(
                                            alpha: widget.isDark ? 0.15 : 1.0)
                                        : null,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            widget.noneLabel,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: widget.value == null
                                                  ? _emerald
                                                  : subCol,
                                              fontWeight: widget.value == null
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        if (widget.value == null)
                                          const Icon(
                                            Icons.check_rounded,
                                            size: 18,
                                            color: _emerald,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (filtered.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Center(
                                    child: Text(
                                      'No results found',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: subCol,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                ...filtered.map((item) {
                                  final isSelected = item.value == widget.value;
                                  return InkWell(
                                    onTap: () {
                                      _removeOverlay();
                                      fieldState?.didChange(item.value);
                                      widget.onChanged?.call(item.value);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 11,
                                      ),
                                      color: isSelected
                                          ? _emeraldSoft.withValues(
                                              alpha: widget.isDark ? 0.18 : 1.0)
                                          : null,
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.label,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                color: isSelected
                                                    ? _emerald
                                                    : titleCol,
                                                fontWeight: isSelected
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                          if (isSelected)
                                            const Icon(
                                              Icons.check_rounded,
                                              size: 18,
                                              color: _emerald,
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );

    overlay.insert(_overlayEntry!);
    setState(() => _isOpen = true);
  }

  Widget _buildField(BuildContext context, FormFieldState<T>? fieldState) {
    final hasError = fieldState?.hasError ?? false;
    final selectedItem = widget.items.cast<AppDropdownItem<T>?>().firstWhere(
          (i) => i?.value == widget.value,
          orElse: () => null,
        );
    final displayText = selectedItem?.label ??
        (widget.allowNone && widget.value == null
            ? widget.noneLabel
            : widget.hint);
    final hasValue = selectedItem != null ||
        (widget.allowNone && widget.value == null);

    final titleCol = widget.isDark ? Colors.white : const Color(0xFF0F172A);
    final subCol =
        widget.isDark ? Colors.white60 : const Color(0xFF64748B);
    final bgCol = !widget.enabled
        ? (widget.isDark
            ? Colors.white.withValues(alpha: 0.02)
            : const Color(0xFFF1F5F9))
        : (widget.isDark ? Colors.white.withValues(alpha: 0.04) : Colors.white);
    final borderCol = hasError
        ? Colors.redAccent
        : (_isOpen
            ? _emerald
            : (widget.isDark ? Colors.white12 : const Color(0xFFCBD5E1)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null && widget.label!.isNotEmpty) ...[
          Text(
            widget.label!,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: widget.isDark ? Colors.white70 : const Color(0xFF334155),
            ),
          ),
          const SizedBox(height: 6),
        ],
        CompositedTransformTarget(
          link: _layerLink,
          child: InkWell(
            onTap: () => _toggle(fieldState),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: widget.height,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: bgCol,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: borderCol,
                  width: _isOpen || hasError ? 1.5 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.icon,
                    size: 18,
                    color: widget.enabled ? _emerald : subCol,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      displayText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: hasValue && widget.enabled ? titleCol : subCol,
                        fontWeight:
                            selectedItem != null ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                  if (widget.isLoading)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _emerald,
                      ),
                    )
                  else
                    Icon(
                      _isOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: subCol,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (hasError && fieldState?.errorText != null) ...[
          const SizedBox(height: 5),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              fieldState!.errorText!,
              style: const TextStyle(fontSize: 11.5, color: Colors.redAccent),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.validator == null) {
      return _buildField(context, null);
    }
    return FormField<T>(
      initialValue: widget.value,
      validator: widget.validator,
      builder: (fieldState) => _buildField(context, fieldState),
    );
  }
}
